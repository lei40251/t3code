import { CenteredLoading } from './Loading';
import { activityTitle, Item, Prompt, QueueEntry, Work } from '../Activity';
import { Action, Command, ModelPatch } from '../ThreadStream';
import { SlashCommand, usableProviders } from '../ChatOptions';
import { QuestionCard } from './QuestionCard';
import { WorkPanel } from './WorkPanel';
import { preferences } from '@kit.ArkData';
import { Model, retryDelay, T3Client } from '../T3Client';
import { Approval, Attachment, CatalogModel, effortFor, effortName, Provider } from '../ChatOptions';
import { pickPhotos, readPhotos } from '../Photos';
import { ApprovalCard, ChatImage, ModelSheet } from './ChatControls';
import { ChatState, Conversation, Message, ThreadStream } from '../ThreadStream';
import { Markdown, quoteMenu } from '../Markdown';
import { Workspace } from './Workspace';
import { Icon } from './Icon';
import { track, accent, accentSoft, bg, bubble, danger, muted, surface, surfaceAlt, text as ink, menuOptions } from '../Theme';
import { t } from '../Appearance';
import { extractHtml, Reader } from '../Media';
import { webview } from '@kit.ArkWeb';
import { ShellStream } from '../ShellStream';
import { Notice } from '../Notice';
import { GitSheet } from './GitSheet';
import { VoiceInput } from '../VoiceInput';
import { promptAction } from '@kit.ArkUI';
import { pasteboard } from '@kit.BasicServicesKit';
import { common } from '@kit.AbilityKit';

interface RecentMessages {
  id: string;
  messages: Message[];
}

const recent = new WeakMap<ShellStream, RecentMessages>();

class MessageSource implements IDataSource {
  private items: Message[] = [];
  private listeners: DataChangeListener[] = [];

  totalCount(): number {
    return this.items.length;
  }

  getData(index: number): Message {
    return this.items[index];
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    if (this.listeners.indexOf(listener) < 0) {
      this.listeners.push(listener);
    }
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    const index = this.listeners.indexOf(listener);
    if (index >= 0) {
      this.listeners.splice(index, 1);
    }
  }

  set(items: Message[]): void {
    this.items = items;
    this.listeners.forEach((listener: DataChangeListener) => listener.onDataReloaded());
  }
}

@Component
export struct Chat {
  @Prop recovery: string = '';
  @Prop blocked: boolean = false;
  @Prop restored: boolean = false;
  @Require retry: () => void;
  @State private queued: boolean = false;
  @State private attempts: number = 0;
  private outgoing?: Command;
  private saving = false;
  @Prop @Watch('streamChanged') streamGeneration: number;
  @Require connection: () => ShellStream | undefined;
  @Require client: T3Client;
  @Require chat: Conversation;
  @StorageProp('lang') lang: string = 'zh';
  @Require openChild: (id: string, title: string) => void;
  @State private work: Work = { items: [], agents: [], tasks: [], prompts: [], approvals: [] };
  @State private queue: QueueEntry[] = [];
  @State private runtimeMode: string = '';
  @State private plan: boolean = false;
  @State private workOpen: boolean = false;
  @State private planId: string = '';
  @State private fresh: boolean = false;
  @Require back: () => void;
  @State private messageCount: number = 0;
  @State private draft: string = '';
  @State private activeRun: string = '';
  @State private status: string = '';
  @State private model: Model = { instanceId: '', model: '' };
  @State private providers: Provider[] = [];
  @State private approvals: Approval[] = [];
  @State private photos: string[] = [];
  @State private sheet: boolean = false;
  @State private workspaceOpen: boolean = false;
  @State private loadingModels: boolean = false;
  @State private error: string = '';
  @State private connected: boolean = false;
  @State private failed: boolean = false;
  @State private pending: boolean = false;
  @State private uploadPercent: number = -1;
  @State private follow: boolean = true;
  @State private speaking: string = '';
  @State private htmlOpen: boolean = false;
  @State private htmlSource: string = '';
  @State private gitOpen: boolean = false;
  @State private listening: boolean = false;
  @StorageProp('shareSeq') @Watch('takeShare') shareSeq: number = 0;
  private reader: Reader = new Reader();
  private web: webview.WebviewController = new webview.WebviewController();
  private scroller: Scroller = new Scroller();
  private stream?: ThreadStream;
  private reconnectTimer = -1;
  private failures = 0;
  @State private uncertain: boolean = false;
  @State private threadRetry: string = '';
  private scrollTimer: number = -1;
  private updateTimer: number = -1;
  private latest?: ChatState;
  private shared?: ShellStream;
  private source: MessageSource = new MessageSource();

  private voice?: VoiceInput;
  private voiceBase: string = '';
  private drafts?: preferences.Preferences;
  private draftTimer = -1;

  private saveDraft(): void {
    clearTimeout(this.draftTimer);
    if (!this.drafts) {
      return;
    }
    try {
      const key = this.client.draftKey(this.chat.id);
      if (this.draft) {
        this.drafts.putSync(key, this.draft);
      } else {
        this.drafts.deleteSync(key);
      }
      this.drafts.flush().catch(() => { this.error = '草稿保存失败'; });
    } catch {
      this.error = '草稿保存失败';
    }
  }

  aboutToAppear(): void {
    this.providers = this.cachedModels();
    const shared = this.connection();
    const preview = shared?.isReady() ? recent.get(shared) : undefined;
    if (preview && preview.id === this.chat.id && !this.chat.projectId) {
      this.source.set(preview.messages);
      this.messageCount = preview.messages.length;
      this.scrollDown();
    }
    this.reader.onEnd = () => {
      this.speaking = '';
    };
    this.reader.onError = (message: string) => {
      this.speaking = '';
      this.error = t('朗读不可用', 'Read aloud unavailable') + (message ? '：' + message : '');
    };
    const context = this.getUIContext().getHostContext();
    if (context && !this.chat.readOnly) {
      try {
        this.drafts = preferences.getPreferencesSync(context, { name: 'composer' });
        this.draft = this.drafts.getSync(this.client.draftKey(this.chat.id), '') as string;
        const saved = this.drafts.getSync(this.client.outboxKey(this.chat.id), '') as string;
        if (saved) {
          const command = JSON.parse(saved) as Command;
          if (command.type === 'message.dispatch' && command.threadId === this.chat.id &&
            command.messageId && command.commandId) {
            this.outgoing = command;
            this.queued = true;
            this.draft = command.text ?? '';
            this.attempts = 1;
          }
        }
      } catch {
        this.error = '草稿暂不可用';
      }
    }
    this.connect();
    this.takeShare();
  }

  private takeShare(): void {
    if (this.queued || this.pending) return;
    const text = AppStorage.get<string>('shareText') ?? '';
    const imagesJson = AppStorage.get<string>('shareImagesJson') ?? '';
    if (!text && !imagesJson) {
      return;
    }
    AppStorage.setOrCreate('shareText', '');
    AppStorage.setOrCreate('shareImagesJson', '');
    AppStorage.setOrCreate('shareSeq', 0);
    if (this.chat.readOnly) {
      this.error = t('只读会话不能添加分享内容。', 'Read-only thread cannot accept shared content.');
      return;
    }
    if (text) {
      this.draft = this.draft ? this.draft + '\n' + text : text;
      this.saveDraft();
    }
    if (imagesJson) {
      try {
        const uris = JSON.parse(imagesJson) as string[];
        this.photos = Array.from(new Set(this.photos.concat(uris))).slice(0, 4);
      } catch {
        // Ignore malformed shared image lists.
      }
    }
  }

  private copy(text: string): void {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      pasteboard.getSystemPasteboard().setData(data).then(() => {
        promptAction.showToast({ message: t('已复制', 'Copied') });
      }).catch(() => {
        promptAction.showToast({ message: t('复制失败', 'Copy failed') });
      });
    } catch {
      promptAction.showToast({ message: t('复制失败', 'Copy failed') });
    }
  }

  private async toggleVoice(): Promise<void> {
    if (this.listening) {
      await this.voice?.stop();
      return;
    }
    if (!this.voice) {
      this.voice = new VoiceInput();
    }
    this.voiceBase = this.draft.trim();
    this.voice.onText = (text: string) => {
      this.draft = (this.voiceBase ? this.voiceBase + ' ' : '') + text;
    };
    this.voice.onError = (message: string) => {
      this.listening = false;
      this.saveDraft();
      this.error = t('语音输入不可用：', 'Voice input unavailable: ') + message;
    };
    this.voice.onState = (on: boolean) => {
      this.listening = on;
      if (!on) {
        this.saveDraft();
      }
    };
    this.error = '';
    this.listening = true;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await this.voice.start(context);
    } catch (e) {
      this.listening = false;
      this.error = t('语音输入不可用：', 'Voice input unavailable: ') + ((e as Error).message || '');
    }
  }

  private read(message: Message): void {
    if (this.speaking === message.id) {
      this.reader.stop();
      this.speaking = '';
      return;
    }
    const text = message.text.replace(/```[\s\S]*?```/g, ' ').trim();
    if (!text) {
      return;
    }
    this.error = '';
    this.speaking = message.id;
    this.reader.speak(message.id, text).catch((e: Error) => {
      if (this.speaking === message.id) {
        this.speaking = '';
      }
      this.error = t('朗读不可用', 'Read aloud unavailable') + (e.message ? '：' + e.message : '');
    });
  }

  private openHtml(source: string): void {
    const html = extractHtml(source);
    if (!html) {
      return;
    }
    this.htmlSource = 'data:text/html;charset=utf-8,' + encodeURIComponent(html);
    try {
      this.web = new webview.WebviewController();
    } catch {
      // Keep the existing controller if a new one cannot be created.
    }
    this.htmlOpen = true;
  }

  private streamChanged(): void {
    if (this.stream && this.connection() !== this.shared) {
      this.gitOpen = false;
      this.workspaceOpen = false;
      this.connect();
    }
  }

  aboutToDisappear(): void {
    const shared = this.shared;
    if (shared?.isReady() && this.connected && this.latest) {
      const messages = this.latest.messages.slice(-20);
      if (messages.reduce((size: number, m: Message) => size + m.text.length, 0) <= 100000) {
        recent.set(shared, { id: this.chat.id, messages });
      } else {
        recent.delete(shared);
      }
    }
    this.saveDraft();
    this.voice?.stop().catch(() => {});
    this.reader.dispose();
    clearTimeout(this.reconnectTimer);
    this.stream?.close();
    this.stream = undefined;
    clearTimeout(this.scrollTimer);
    clearTimeout(this.updateTimer);
  }

  private scrollDown(): void {
    clearTimeout(this.scrollTimer);
    this.scrollTimer = setTimeout((): void => { this.scroller.scrollEdge(Edge.Bottom); }, 30);
  }

  private update(state: ChatState): void {
    this.failures = 0;
    this.threadRetry = '';
    this.latest = state;
    if (this.updateTimer !== -1) {
      return;
    }
    if (!this.connected) {
      this.renderState(state);
      return;
    }
    this.updateTimer = setTimeout(() => {
      this.updateTimer = -1;
      if (this.latest) this.renderState(this.latest);
    }, 60);
  }

  private renderState(next: ChatState): void {
    this.messageCount = next.messages.length;
    this.source.set(next.messages);
    this.activeRun = next.activeRun;
    this.status = next.status;
    this.model = next.model;
    this.work = next.work;
    this.queue = next.queue;
    this.plan = next.plan;
    this.runtimeMode = next.runtimeMode;
    this.approvals = next.work.approvals;
    if (!this.connected && !this.chat.readOnly) {
      this.loadModels();
    }
    this.connected = true;
    this.resumeMessage();
    if (this.follow) {
      this.scrollDown();
    }
  }

  private connect(): void {
    clearTimeout(this.reconnectTimer);
    clearTimeout(this.updateTimer);
    this.updateTimer = -1;
    this.stream?.close();
    this.pending = false;
    this.uploadPercent = -1;
    if (this.failures) this.threadRetry = t('正在重新同步会话…', 'Resyncing conversation…');
    this.error = '';
    this.failed = false;
    this.connected = false;
    this.shared = this.connection();
    this.stream = new ThreadStream(this.chat, {
      changed: (state: ChatState) => this.update(state),
      receipt: (action: string, success: boolean) => {
        this.pending = false;
        this.uploadPercent = -1;
        if (action === 'message.dispatch') this.finishMessage(success);
        if (!success) {
          this.error = action === 'message.dispatch' ?
            t('服务器拒绝了消息，已保留草稿。请检查权限或任务状态。', 'Message rejected. Draft kept. Check permissions or run status.') :
            t('操作未被接受，请检查权限或刷新会话状态。', 'Request rejected. Check permissions or refresh.');
        }
      },
      disconnected: (reason: string) => {
        this.workspaceOpen = false;
        this.workOpen = false;
        clearTimeout(this.updateTimer);
        this.updateTimer = -1;
        this.connected = false;
        this.failed = true;
        if ((!this.shared || this.shared.isReady()) && /连接已断开|连接失败|无法连接会话|加载会话超时|操作结果未知|会话订阅已结束|连接不可用/.test(reason)) {
          const wait = retryDelay(this.failures++, true);
          this.threadRetry = t('会话同步中断，约 ', 'Sync interrupted. Retrying in ~') + Math.ceil(wait / 1000) + t(' 秒后重试', 's');
          this.reconnectTimer = setTimeout(() => this.connect(), wait);
        } else {
          this.threadRetry = '';
        }
        if (this.pending && !this.queued && this.uploadPercent < 0) this.uncertain = true;
        this.pending = false;
        this.uploadPercent = -1;
        this.error = this.threadRetry || (this.shared && !this.shared.isReady()) ? '' : reason;
      }
    }, this.shared);
    this.stream.open(this.client);
  }

  private cachedModels(): Provider[] {
    const config = this.client.catalogConfig;
    return config ? usableProviders(config, this.chat.worktreePath || this.chat.root,
      this.chat.catalogProjectId ?? this.chat.projectId) : [];
  }

  private async loadModels(refresh: boolean = false): Promise<void> {
    const stream = this.stream;
    if (!stream) {
      return;
    }
    const cached = this.cachedModels();
    if (!refresh && cached.length && Date.now() - this.client.catalogAt < 300000) {
      this.providers = cached;
      this.loadingModels = false;
      return;
    }
    if (!this.providers.length && cached.length) {
      this.providers = cached;
    }
    this.loadingModels = true;
    try {
      const providers = await stream.catalog(refresh);
      if (this.stream === stream) {
        this.providers = providers;
      }
    } catch {
      if (this.stream === stream && !this.providers.length) {
        this.error = '模型列表加载失败，点击模型名称重试。';
      }
    } finally {
      if (this.stream === stream) {
        this.loadingModels = false;
      }
    }
  }

  private modelLabel(): string {
    const provider = this.providers.find((p: Provider) => p.instanceId === this.model.instanceId);
    const entry = provider?.models.find((m: CatalogModel) => m.slug === this.model.model) ??
      provider?.models.find((m: CatalogModel) => m.aliases?.includes(this.model.model));
    return entry?.name || this.model.model || t('模型', 'Model');
  }

  private async choosePhotos(): Promise<void> {
    try {
      const selected = await pickPhotos(4 - this.photos.length);
      this.photos = Array.from(new Set(this.photos.concat(selected)));
      this.error = '';
    } catch {
      this.error = '未能选择图片，请重试。';
    }
  }

  private select(model: Model): void {
    this.sheet = false;
    if (!this.stream || this.activeRun || !this.connected || this.pending || this.chat.readOnly) {
      return;
    }
    this.error = '';
    this.pending = true;
    this.stream.select(model);
  }

  private reply(id: string, decision: string): void {
    if (this.connected && !this.pending && !this.chat.readOnly && this.stream &&
      this.approvals.some((item: Approval) => item.requestId === id)) {
      this.pending = true;
      this.error = '';
      this.stream.respond(id, decision);
    }
  }

  private act(action: Action): void {
    if (!this.stream || !this.connected || this.pending || this.chat.readOnly) {
      return;
    }
    if (action.requestId && !this.work.prompts.some((p: Prompt) => p.requestId === action.requestId)) {
      return;
    }
    this.error = '';
    this.pending = true;
    this.stream.act(action);
  }

  private commands(): string[] {
    if (!this.draft.startsWith('/') || /\s/.test(this.draft)) {
      return [];
    }
    const provider = this.providers.find((p: Provider) => p.instanceId === this.model.instanceId);
    const extra = provider?.slashCommands?.map((c: SlashCommand) => '/' + c.name.replace(/^\//, '')) ?? [];
    const local = ['/plan', '/default', '/work', '/queue', '/fork', '/clear'];
    return Array.from(new Set(local.concat(extra))).filter((cmd: string) => cmd.startsWith(this.draft));
  }

  private shortcut(cmd: string): void {
    if (this.queued || this.pending || !this.connected || this.chat.readOnly || !this.stream) {
      return;
    }
    if (['/plan', '/default', '/fork', '/clear'].includes(cmd) && this.activeRun) {
      this.error = '请等待本轮结束。';
      return;
    }
    this.draft = '';
    if (cmd === '/plan' || cmd === '/default') {
      this.act({ type: 'thread.interaction-mode.set', interactionMode: cmd === '/plan' ? 'plan' : 'default' });
    } else if (cmd === '/work' || cmd === '/queue') {
      this.workOpen = true;
    } else if (cmd === '/fork') {
      this.pending = true;
      this.stream.fork();
    } else if (cmd === '/clear') {
      this.fresh = true;
    } else {
      this.draft = cmd + ' ';
    }
    this.saveDraft();
  }

  private implement(item: Item): void {
    this.workOpen = false;
    if (this.queued || this.pending || this.draft || this.photos.length) {
      this.error = '请先处理输入框中的草稿。';
      return;
    }
    this.planId = item.planId ?? '';
    this.fresh = false;
    this.draft = '请按此计划实施。';
    if (this.plan) {
      this.act({ type: 'thread.interaction-mode.set', interactionMode: 'default' });
    }
  }

  private finishMessage(accepted: boolean): void {
    this.outgoing = undefined;
    this.queued = false;
    this.attempts = 0;
    if (accepted) {
      this.planId = '';
      this.fresh = false;
      this.draft = '';
      this.photos = [];
      this.follow = true;
      this.scrollDown();
    }
    try {
      this.drafts?.deleteSync(this.client.outboxKey(this.chat.id));
      this.saveDraft();
    } catch {
      this.error = t('本地发送状态保存失败', 'Could not update local delivery status');
    }
  }

  private resumeMessage(): void {
    const command = this.outgoing;
    if (!command || this.saving || !this.connected || !this.stream || this.pending || this.chat.readOnly) return;
    if (this.stream.hasMessage(command.messageId ?? '')) {
      this.finishMessage(true);
      return;
    }
    if (this.attempts >= 3) return;
    if (command.dispatchMode?.type === 'steer_active' && command.dispatchMode.targetRunId !== this.activeRun) {
      this.finishMessage(false);
      this.error = t('原任务已结束，请核对消息后再发送。', 'Run ended. Check the conversation before resending.');
      return;
    }
    this.pending = true;
    this.attempts++;
    try {
      this.stream.dispatchMessage(command);
    } catch {
      this.pending = false;
      this.attempts = 3;
    }
  }

  private async submit(mode: string = 'start_immediately'): Promise<void> {
    if (this.queued || this.pending || this.chat.readOnly || !this.stream ||
      (!this.connected && (mode !== 'start_immediately' || this.photos.length || this.blocked || this.chat.projectId))) {
      return;
    }
    this.error = '';
    if (mode === 'stop' && this.activeRun) {
      this.pending = true;
      this.stream.stop(this.activeRun);
    } else if (this.draft.trim() || this.photos.length) {
      const stream = this.stream;
      this.pending = true;
      try {
        const target = this.activeRun;
        this.uploadPercent = this.photos.length ? 0 : -1;
        const uploads = await readPhotos(this.photos);
        if (stream === this.stream && target === this.activeRun && (!uploads.length || this.connected)) {
          const command = await stream.prepareMessage(this.draft.trim(), uploads, mode, target, this.planId, this.fresh,
            (ratio: number) => {
              const percent = Math.round(ratio * 100);
              if (stream === this.stream && percent !== this.uploadPercent) {
                this.uploadPercent = percent;
              }
            });
          if (stream !== this.stream) return;
          this.uploadPercent = -1;
          this.queued = true;
          this.outgoing = command;
          this.saving = true;
          try {
            if (!this.drafts) throw new Error('storage');
            this.drafts.putSync(this.client.outboxKey(this.chat.id), JSON.stringify(command));
            await this.drafts.flush();
          } catch {
            this.error = t('待发消息仅保存在内存中，请勿退出会话。', 'Message held in memory only. Keep this thread open.');
          } finally {
            this.saving = false;
          }
          this.pending = false;
          this.resumeMessage();
        } else if (stream === this.stream) {
          this.pending = false;
        }
      } catch (e) {
        if (stream === this.stream) {
          this.pending = false;
          this.uploadPercent = -1;
          const reason = (e as Error).message ?? '';
          this.error = /^(图片|仅支持)/.test(reason) ? reason : '图片读取或上传失败，消息尚未发送。';
        }
      }
    }
  }

  private subtitle(): string {
    if (!this.connected) {
      return this.failed ? t('连接中断', 'Disconnected') : t('正在同步…', 'Syncing…');
    }
    if (this.chat.readOnly) {
      return t('只读会话', 'Read-only thread');
    }
    if (this.status === 'waiting') {
      return t('等待操作', 'Working…');
    }
    if (this.activeRun) {
      return t('正在生成…', 'Generating…');
    }
    if (this.status === 'failed') {
      return t('运行失败，请在电脑端查看详情', 'Run failed; check details on the computer');
    }
    if (this.status === 'interrupted' || this.status === 'cancelled') {
      return t('已停止', 'Stopped');
    }
    return this.status === 'queued' ? t('排队中', 'Queued') : this.model.instanceId || t('已连接', 'Connected');
  }

  private quote(text: string): void {
    if (this.chat.readOnly || this.queued || this.pending || this.listening || !text.trim()) return;
    const excerpt = text.trim().split(/\r?\n/).map((line: string) => '> ' + line).join('\n');
    this.draft = (this.draft ? this.draft + '\n\n' : '') + excerpt + '\n\n';
    this.saveDraft();
    try {
      this.getUIContext().getFocusController().requestFocus('chatComposer');
    } catch {
      // The draft is saved even if the keyboard cannot be opened.
    }
  }

  @Builder
  bubble(message: Message) {
    Column({ space: 6 }) {
      if (message.role === 'system') {
        Text(t('系统', 'System')).fontSize(13).fontColor(muted)
      }
      ForEach(message.attachments ?? [], (file: Attachment) => {
        if (file.type === 'image' && this.stream) {
          ChatImage({ attachment: file, client: this.client, stream: this.stream })
        } else {
          Text(file.name).fontSize(13).fontColor(muted)
        }
      }, (file: Attachment) => file.id)
      if (message.role === 'assistant' && !message.streaming && message.text) {
        Markdown({ source: message.text, quote: this.chat.readOnly ? undefined : (value: string) => this.quote(value) })
        Row({ space: 8 }) {
          Button({ type: ButtonType.Circle }) {
            Image(this.speaking === message.id ? $r('app.media.ui_speaker_on') : $r('app.media.ui_speaker')).width(16).height(16)
          }.width(28).height(28).padding(0).backgroundColor(this.speaking === message.id ? accent : surfaceAlt)
            .accessibilityText(this.speaking === message.id ? t('停止朗读', 'Stop reading') : t('朗读', 'Read aloud'))
            .onClick(() => this.read(message))
          Button({ type: ButtonType.Circle }) {
            Image($r('app.media.ui_copy')).width(16).height(16)
          }.width(28).height(28).padding(0).backgroundColor(surfaceAlt)
            .accessibilityText(t('复制', 'Copy')).onClick(() => this.copy(message.text))
          if (!this.chat.readOnly) {
            Button({ type: ButtonType.Circle }) {
              Image($r('app.media.ui_quote')).width(18).height(18)
            }.width(32).height(32).padding(0).backgroundColor(surfaceAlt)
              .accessibilityText(t('引用到输入框', 'Quote in draft'))
              .enabled(!this.queued && !this.pending && !this.listening)
              .onClick(() => this.quote(message.text))
          }
          if (extractHtml(message.text)) {
            Button({ type: ButtonType.Circle }) {
              Image($r('app.media.ui_code')).width(16).height(16)
            }.width(28).height(28).padding(0).backgroundColor(accentSoft)
              .accessibilityText(t('预览 HTML', 'Preview HTML')).onClick(() => this.openHtml(message.text))
          }
        }.margin({ top: 4 })
      } else if (message.text || !message.attachments?.length) {
        Text(message.text || (message.streaming ? '…' : '（非文本消息）')).fontSize(16).fontColor(ink)
          .lineHeight(24).copyOption(CopyOptions.LocalDevice)
          .editMenuOptions(quoteMenu(() => message.text, this.chat.readOnly || message.streaming ?
            undefined : (value: string) => this.quote(value)))
      }
    }.padding(message.role === 'user' ? 13 : { left: 4, right: 4, top: 2, bottom: 2 }).borderRadius(20).alignItems(HorizontalAlign.Start)
    .backgroundColor(message.role === 'user' ? bubble : Color.Transparent)
    .constraintSize({ maxWidth: message.role === 'user' ? '88%' : '100%' })
  }

  @Builder
  modelSheet() {
    ModelSheet({ providers: this.providers, selection: this.model, loading: this.loadingModels,
      runtimeMode: this.runtimeMode, ceiling: this.client.catalogConfig?.managedPolicy?.limits?.maxRuntimeMode ?? '',
      setRuntime: (mode: string) => {
        this.sheet = false;
        if (!this.activeRun && !this.queued) this.act({ type: 'thread.runtime-mode.set', runtimeMode: mode });
      },
      canFavorite: this.client.hasScope('settings:write'),
      updateModels: async (patch: ModelPatch) => {
        const stream = this.stream;
        if (!stream || !this.connected) throw new Error('offline');
        await stream.updateModels(patch);
        const updated = await stream.catalog(true);
        if (this.stream === stream) this.providers = updated;
      },
      choose: (model: Model) => this.select(model) })
  }

  private effortLabel(): string {
    const descriptor = effortFor(this.providers, this.model);
    return descriptor ? effortName(this.model, descriptor) : '';
  }

  @Builder
  activitySheet() {
    if (this.stream) {
      WorkPanel({ stream: this.stream, work: this.work, queue: this.queue, active: this.activeRun,
        locked: this.pending || !this.connected || this.chat.readOnly, act: (a: Action) => this.act(a),
        implement: (item: Item) => this.implement(item), child: (id: string, title: string) => {
          this.workOpen = false;
          this.openChild(id, title);
        } })
    }
  }

  @Builder
  composer() {
    Column({ space: 6 }) {
      if (this.photos.length) {
        Row({ space: 8 }) {
          ForEach(this.photos, (uri: string) => {
            Stack({ alignContent: Alignment.TopEnd }) {
              Image(uri).width(56).height(56).borderRadius(12).objectFit(ImageFit.Cover)
              Button('×').width(23).height(23).fontSize(17).padding(0).backgroundColor('#B0000000')
                .enabled(!this.queued && !this.pending).onClick(() => { this.photos = this.photos.filter((s: string) => s !== uri); })
            }
          }, (uri: string) => uri)
        }.width('100%')
      }
      if (this.queued) {
        Notice({ message: this.pending ? t('正在等待服务器确认…', 'Waiting for confirmation…') :
          this.attempts >= 3 ? t('未收到回执，已暂停自动重试。', 'Unconfirmed. Automatic retries paused.') :
          this.attempts ? t('等待重连核对消息，确认未送达后补发。', 'Will check delivery before retrying.') :
          t('消息待发，连接恢复后自动发送。', 'Queued until reconnect.'),
          tone: this.pending ? 'info' : 'warning',
          actionLabel: this.pending ? '' : t('停止重试', 'Stop retrying'),
          onAction: () => {
            if (!this.pending && !this.saving) {
              const uncertain = this.attempts > 0;
              this.finishMessage(false);
              if (uncertain) this.error = t('消息可能已送达，请核对后再发送。', 'Check delivery before sending again.');
            }
          } })
        if (!this.pending && this.connected && this.attempts >= 3) {
          Button(t('重试发送', 'Retry send')).onClick(() => { this.attempts = 0; this.resumeMessage(); })
        }
      }
      if (this.uploadPercent >= 0) {
        Column({ space: 4 }) {
          Text(this.uploadPercent >= 100 ? t('上传完成，正在发送…', 'Upload complete, sending…') :
            t('上传图片 ', 'Uploading images ') + this.uploadPercent + '%')
            .fontSize(12).fontColor(muted).width('100%')
          Progress({ value: this.uploadPercent, total: 100, type: ProgressType.Linear })
            .width('100%').height(4).color(accent).backgroundColor(track)
        }.width('100%')
      }
      if (!this.queued && this.commands().length) {
        Scroll() {
          Row({ space: 6 }) {
            ForEach(this.commands(), (cmd: string) => {
              Button(cmd).height(32).fontSize(14).fontColor(accent).backgroundColor(accentSoft)
                .onClick(() => this.shortcut(cmd))
            })
          }
        }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%').align(Alignment.Start)
      }
      if (!this.queued && (this.fresh || this.planId)) {
        Button(this.fresh ? t('下次发送使用新上下文 ×', 'Next message uses new context ×') :
          t('引用计划 ×', 'Referencing plan ×')).height(28).fontSize(13)
          .onClick(() => { this.fresh = false; this.planId = ''; })
      }
      TextArea({ text: this.draft, placeholder: t('输入消息，键入 / 查看指令', 'Message, type / for commands') }).width('100%').fontColor(ink)
        .id('chatComposer').constraintSize({ minHeight: 42, maxHeight: 118 }).backgroundColor(surface)
        .enabled(!this.queued && !this.pending).onChange((text: string) => {
          this.draft = text;
          clearTimeout(this.draftTimer);
          this.draftTimer = setTimeout(() => this.saveDraft(), 400);
        })
        .onFocus(() => { if (this.follow) { this.scrollDown(); } })
      if (this.activeRun && (this.draft.trim() || this.photos.length)) {
        Row({ space: 8 }) {
          Button(t('排队发送', 'Queue')).height(34).layoutWeight(1).onClick(() => this.submit('queue_after_active'))
          Button(t('立即追加', 'Steer now')).height(34).layoutWeight(1).fontColor(accent).backgroundColor(accentSoft)
            .onClick(() => this.submit('steer_active'))
        }.width('100%').enabled(this.connected && !this.queued && !this.pending && !this.fresh && !this.planId)
      }
      Row({ space: 6 }) {
        Button({ type: ButtonType.Circle }) {
          Image($r('app.media.ui_plus')).width(21).height(21)
        }.width(36).height(36).padding(0).backgroundColor(surfaceAlt)
          .accessibilityText(t('添加图片', 'Add image')).enabled(!this.queued && !this.pending && this.photos.length < 4)
          .onClick(() => this.choosePhotos())
        Button({ type: ButtonType.Circle }) {
          Image(this.listening ? $r('app.media.ui_mic_on') : $r('app.media.ui_mic')).width(20).height(20)
        }.width(36).height(36).padding(0)
          .backgroundColor(this.listening ? accent : surfaceAlt)
          .accessibilityText(this.listening ? t('停止语音输入', 'Stop voice input') : t('语音输入', 'Voice input'))
          .enabled(this.connected && !this.queued && !this.pending && !this.chat.readOnly)
          .onClick(() => { this.toggleVoice(); })
        Button(this.loadingModels && !this.providers.length ? t('加载中', 'Loading') : this.modelLabel() + ' ﹀')
          .layoutWeight(1).height(36).padding({ left: 4, right: 4 }).fontSize(12).fontWeight(FontWeight.Medium).fontColor(ink)
          .backgroundColor(Color.Transparent).enabled(this.connected && !this.pending && !this.activeRun && !this.loadingModels)
          .onClick(() => {
            this.sheet = true;
            this.loadModels(true);
          })
        if (this.effortLabel()) {
          Button(this.effortLabel()).accessibilityText(t('推理强度', 'Reasoning effort') + ' ' + this.effortLabel())
            .constraintSize({ maxWidth: '27%' }).height(36).fontSize(12).padding({ left: 7, right: 7 })
            .fontColor(muted).backgroundColor(Color.Transparent).enabled(this.connected && !this.pending && !this.activeRun)
            .onClick(() => { this.sheet = true; })
        }
        Button({ type: ButtonType.Circle }) {
          if (this.activeRun) {
            Row().width(14).height(14).borderRadius(3).backgroundColor(surface)
          } else {
            Image($r('app.media.ui_send')).width(22).height(22)
          }
        }.width(38).height(38).padding(0)
          .accessibilityText(this.activeRun ? t('停止生成', 'Stop generating') : t('发送消息', 'Send message'))
          .backgroundColor(ink)
          .enabled(!this.queued && !this.pending && (this.connected ?
            (!!this.activeRun || !!this.draft.trim() || !!this.photos.length) :
            (!this.blocked && !this.activeRun && !this.chat.projectId && !this.photos.length &&
              !!this.draft.trim() && !this.commands().includes(this.draft))))
          .onClick(() => {
            if (this.activeRun) {
              this.submit('stop');
            } else if (this.commands().includes(this.draft)) {
              this.shortcut(this.draft);
            } else {
              this.submit();
            }
          })
      }.width('100%')
    }.width('100%').padding(9).borderRadius(26).backgroundColor(surface).border({ color: track, width: 0.7 })
    .shadow({ radius: 14, color: '#10000000', offsetY: 3 })
    .bindSheet($$this.sheet, this.modelSheet(), { height: '85%', showClose: true })
  }

  @Builder
  htmlSheet() {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        Text(t('HTML 预览', 'HTML preview')).fontSize(18).fontWeight(FontWeight.Bold).fontColor(ink)
          .layoutWeight(1)
        Button(t('关闭', 'Close')).height(34).fontSize(14).fontColor(accent).backgroundColor(surfaceAlt)
          .onClick(() => { this.htmlOpen = false; })
      }.width('100%')
      Web({ src: this.htmlSource, controller: this.web }).layoutWeight(1).width('100%')
    }.width('100%').height('100%').padding({ left: 20, right: 20, top: 16, bottom: 16 }).backgroundColor(bg)
  }

  private gitStream(): ShellStream | undefined {
    return this.connection();
  }

  @Builder
  gitSheet() {
    if (this.stream && this.gitStream()) {
      GitSheet({ stream: this.gitStream() as ShellStream, cwd: this.stream.cwd(),
        write: this.client.hasScope('source-control:write') && !this.chat.readOnly,
        close: () => { this.gitOpen = false; } })
    }
  }

  @Builder
  workspaceSheet() {
    if (this.stream) {
      Workspace({ stream: this.stream, files: this.client.canReadFiles,
        review: this.chat.readOnly || !this.client.canOperate ? undefined : (comment: string) => {
          this.draft += (this.draft ? '\n' : '') + comment;
          this.saveDraft();
          this.workspaceOpen = false;
        },
        terminal: this.client.canUseTerminal && !this.chat.readOnly, terminalId: this.client.terminalId })
    }
  }

  @Builder
  threadMenu() {
    Menu() {
      MenuItem({ content: t('任务与活动', 'Tasks and activity') }).onClick(() => { this.workOpen = true; })
      if (!this.chat.readOnly) {
        MenuItem({ content: this.plan ? t('退出计划模式', 'Exit plan mode') : t('进入计划模式', 'Enter plan mode') })
          .enabled(!this.activeRun && !this.queued && !this.pending && !this.planId)
          .onClick(() => this.act({ type: 'thread.interaction-mode.set', interactionMode: this.plan ? 'default' : 'plan' }))
      }
    }
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 12 }) {
        Icon({ src: $r('app.media.ui_back'), label: t('会话', 'Threads'), tap: () => this.back() })
        Column({ space: 3 }) {
          Text(this.chat.title).fontColor(ink).fontWeight(FontWeight.Bold).fontSize(18)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.subtitle() + (this.work.context ? ' · ' + this.work.context : '')).fontColor(muted).fontSize(13).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        if (this.failed && (!this.recovery || this.restored)) {
          Button(t('重连', 'Reconnect')).backgroundColor(accent).fontColor(Color.White).onClick(() => this.connect())
        } else if (this.connected) {
          Button({ type: ButtonType.Circle }) {
            Image($r('app.media.ui_git')).width(21).height(21)
          }.width(40).height(40).padding(0).backgroundColor(Color.Transparent)
            .accessibilityText('Git')
            .enabled(!!this.stream?.cwd())
            .onClick(() => { this.gitOpen = true; })
            .bindSheet($$this.gitOpen, this.gitSheet(), { height: '92%' })
        }
        if (this.connected && (this.client.canReadFiles || (this.client.canUseTerminal && !this.chat.readOnly))) {
          Icon({ src: $r('app.media.ui_folder'), label: t('工作区', 'Workspace'), tap: () => { this.workspaceOpen = true; } })
            .enabled(!!this.stream?.cwd())
            .bindSheet($$this.workspaceOpen, this.workspaceSheet(), { height: '94%', showClose: true })
        }
        if (this.connected) {
          Button({ type: ButtonType.Circle }) {
            Image($r('app.media.ui_more')).width(21).height(21)
          }.width(40).height(40).padding(0).backgroundColor(Color.Transparent)
            .accessibilityText(t('更多操作', 'More actions')).bindMenu(this.threadMenu(), menuOptions)
            .bindSheet($$this.workOpen, this.activitySheet(), { height: '90%', showClose: true })
        }
      }.width('100%')
      Column({ space: 12 }) {
        if (this.recovery) {
          Notice({ message: this.recovery, tone: this.restored ? 'info' : this.blocked ? 'danger' : 'warning',
            actionLabel: this.restored ? '' : this.blocked ? t('重新授权', 'Authorize') : t('立即重试', 'Retry now'),
            onAction: () => this.retry() })
        }
        if (this.threadRetry && (!this.recovery || this.restored)) {
          Notice({ message: this.threadRetry, tone: 'warning' })
        }
        if (this.uncertain && this.connected) {
          Notice({ message: t('上次操作未收到回执，请先核对结果。', 'Last action unconfirmed. Check its result before retrying.'),
            tone: 'warning', actionLabel: t('知道了', 'Dismiss'), onAction: () => { this.uncertain = false; } })
        }
        if (this.error && (!this.recovery || !this.failed)) {
          Notice({ message: this.error, tone: 'danger' })
        }
        if (this.connected && (this.plan || this.activeRun || this.queue.length || this.work.tasks.length || this.work.agents.length)) {
          Row({ space: 8 }) {
            if (this.plan) {
              Text(t('计划模式', 'Plan mode')).fontSize(13).fontColor(accent).backgroundColor(accentSoft)
                .padding({ left: 10, right: 10, top: 6, bottom: 6 }).borderRadius(16)
            }
            if (this.activeRun && this.work.items.length) {
              Text(activityTitle(this.work.items[0])).fontSize(13).fontColor(muted).maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1).onClick(() => { this.workOpen = true; })
            } else {
              Blank()
            }
            if (this.work.tasks.length || this.work.agents.length || this.activeRun) {
              Button(this.work.tasks.length || this.work.agents.length ?
                t('后台任务 ', 'Background ') + (this.work.tasks.length + this.work.agents.length) : t('任务详情', 'Details'))
                .fontSize(13).height(32).fontColor(ink).backgroundColor(surfaceAlt)
                .onClick(() => { this.workOpen = true; })
            }
            if (this.queue.length) {
              Button(t('队列 ', 'Queue ') + this.queue.length).height(32).fontSize(13).fontColor(accent)
                .backgroundColor(accentSoft).onClick(() => { this.workOpen = true; })
            }
          }.width('100%')
        }
        if (this.connected && this.messageCount === 0) {
          Blank().layoutWeight(1)
          Text(this.chat.readOnly ? t('暂无消息', 'No messages') : t('想做些什么？', 'What would you like to do?'))
            .fontColor(ink).fontWeight(FontWeight.Medium).fontSize(22)
        }
        if (!this.connected && !this.failed && !this.messageCount) {
          CenteredLoading()
        }
        List({ space: 12, scroller: this.scroller }) {
          LazyForEach(this.source, (message: Message) => {
            ListItem() {
              Row() {
                this.bubble(message)
              }.width('100%').justifyContent(message.role === 'user' ? FlexAlign.End : FlexAlign.Start)
            }
          }, (m: Message) => JSON.stringify([m.id, m.updatedAt, m.streaming, m.text.length, m.attachments?.length]))
        }.width('100%').layoutWeight(1).scrollBar(BarState.Off)
        .visibility(!this.connected && !this.failed && !this.messageCount ? Visibility.None : Visibility.Visible)
        .onScrollFrameBegin((offset: number) => {
          if (offset < 0) {
            this.follow = false;
          }
          return { offsetRemain: offset };
        })
        .onReachEnd(() => { this.follow = true; })
        if (!this.follow) {
          Button(t('回到最新', 'Jump to latest')).backgroundColor(surface).fontColor(accent).onClick(() => {
            this.follow = true;
            this.scrollDown();
          })
        }
        if (!this.chat.readOnly) {
          if (this.approvals.length) {
            ApprovalCard({ item: this.approvals[0], locked: this.pending || !this.connected,
              reply: (id: string, decision: string) => this.reply(id, decision) })
          }
          if (!this.approvals.length) {
            ForEach(this.work.prompts.slice(0, 1), (p: Prompt) => {
              QuestionCard({ prompt: p, locked: this.pending || !this.connected, reply: (a: Action) => this.act(a) })
            }, (p: Prompt) => p.requestId)
          }
          this.composer()
        }
      }.width('100%').layoutWeight(1).padding({ left: 4, right: 4 })
    }.width('100%').height('100%')
    .bindSheet($$this.htmlOpen, this.htmlSheet(), { height: '90%', showClose: true })
  }
}
