import { Activity, Agent, Item, ProviderTurn, QueueEntry, Work } from './Activity';
import { http, webSocket } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { PreparedPhoto, preparePhoto } from './Photos';
import { Model, T3Client } from './T3Client';
import { DiffStat, TerminalEvent, WorkspaceInput, WorkspaceResult } from './WorkspaceTypes';
import { Attachment, Provider, RuntimeRequest, Upload, usableProviders } from './ChatOptions';
import { ConfigSnapshot } from './ChatOptions';
import { Input, ShellStream } from './ShellStream';

export interface Message {
  attachments?: Attachment[];
  id: string;
  updatedAt: string;
  role: string;
  text: string;
  streaming: boolean;
}

interface Run {
  id: string;
  status: string;
  ordinal: number;
  queuePosition?: number;
  queueHeld?: boolean;
  userMessageId: string;
}

interface Projection {
  runtimeRequests: RuntimeRequest[];
  turnItems: Item[];
  subagents?: Agent[];
  providerTurns?: ProviderTurn[];
  thread: ThreadInfo;
  messages: Message[];
  runs: Run[];
}

interface ThreadInfo {
  runtimeMode?: string;
  interactionMode?: string;
  worktreePath?: string | null;
  modelSelection?: Model;
}

interface Update {
  kind: string;
  projection?: Projection;
  event?: ThreadEvent;
}

interface ThreadEvent {
  type: string;
  payload: Message | Run | ThreadInfo | RuntimeRequest | Item | Agent | ProviderTurn;
}

interface RpcValue extends WorkspaceResult {
  item?: Item;
  providers?: Provider[];
  attachments?: Attachment[];
  attachmentId?: string;
  relativeUrl?: string;
}

interface Asset {
  _tag: string;
  attachmentId: string;
  fileName: string;
  mimeType: string;
  disposition: string;
}

export interface FavoriteChange {
  provider: string;
  model: string;
  favorite: boolean;
}

interface HiddenChange {
  provider: string;
  model: string;
  hidden: boolean;
}

interface ModelOrder {
  provider: string;
  modelOrder: string[];
}

export interface ModelPatch {
  setModelFavorites?: FavoriteChange[];
  setModelsHidden?: HiddenChange[];
  setProviderModelOrder?: ModelOrder;
}

interface RpcInput extends WorkspaceInput {
  patch?: ModelPatch;
  itemId?: string;
  resource?: Asset;
  threadId?: string;
  messageId?: string;
  attachments?: Attachment[];
  attachmentId?: string;
  type?: string;
  name?: string;
  mimeType?: string;
  sizeBytes?: number;
}

interface Result {
  _tag: string;
  value?: RpcValue;
}

interface Frame {
  _tag: string;
  requestId: string;
  values?: Update[];
  exit?: Result;
}

interface Subscription {
  threadId: string;
}

interface Mode {
  type: string;
  targetRunId?: string;
}

interface PlanRef {
  threadId: string;
  planId: string;
}

export interface Action {
  runtimeMode?: string;
  type: string;
  runId?: string;
  targetRunId?: string;
  queuedRunId?: string;
  subagentId?: string;
  beforeRunId?: string | null;
  interactionMode?: string;
  text?: string;
  requestId?: string;
  answers?: Record<string, string | string[]>;
}

export interface Command extends Action {
  type: string;
  commandId: string;
  threadId: string;
  createdBy?: string;
  creationSource?: string;
  projectId?: string;
  title?: string;
  modelSelection?: Model;
  runtimeMode?: string;
  interactionMode?: string;
  branch?: string | null;
  worktreePath?: string | null;
  messageId?: string;
  text?: string;
  attachments?: Attachment[];
  requestId?: string;
  decision?: string;
  explicitQueue?: boolean;
  sourcePlanRef?: PlanRef;
  sourceThreadId?: string;
  targetThreadId?: string;
  sourcePoint?: Mode;
  freshContext?: boolean;
  dispatchMode?: Mode;
  runId?: string;
  holdQueue?: boolean;
}

export interface Conversation {
  catalogProjectId?: string;
  root: string;
  worktreePath?: string | null;
  id: string;
  title: string;
  readOnly: boolean;
  projectId?: string;
  model?: Model;
}

export interface ChatState {
  messages: Message[];
  model: Model;
  work: Work;
  plan: boolean;
  runtimeMode: string;
  queue: QueueEntry[];
  activeRun: string;
  status: string;
}

export interface StreamListener {
  changed: (state: ChatState) => void;
  receipt: (action: string, success: boolean) => void;
  disconnected: (reason: string) => void;
}

export class ThreadStream {
  private socket = webSocket.createWebSocket();
  private closed: boolean = false;
  private pending: string = '';
  private serial: number = 1;
  private timeout: number = -1;
  private messages: Map<string, Message> = new Map();
  private runs: Map<string, Run> = new Map();
  private model: Model = { instanceId: '', model: '' };
  private activity = new Activity();
  private plan = false;
  private runtimeMode = '';
  private rpcId: number = 0;
  private terminalRequest: string = '';
  private onTerminal?: (event: TerminalEvent) => void;
  private calls: Map<string, (result?: RpcValue) => void> = new Map();
  private listener: StreamListener;
  private chat: Conversation;
  private client?: T3Client;
  private shared?: ShellStream;
  private sharedSub: string = '';
  private catalogTask?: Promise<Provider[]>;
  private decoder = util.TextDecoder.create('utf-8');

  constructor(chat: Conversation, listener: StreamListener, shared?: ShellStream) {
    this.chat = chat;
    this.listener = listener;
    this.shared = shared;
  }

  async open(client: T3Client): Promise<void> {
    this.client = client;
    this.armTimeout();
    if (this.shared) {
      try {
        await this.shared.waitReady();
        if (this.closed) {
          return;
        }
        if (this.chat.projectId && this.chat.model) {
          this.command({
            type: 'thread.create', commandId: 'create-' + this.chat.id, threadId: this.chat.id,
            createdBy: 'user', creationSource: 'mobile', projectId: this.chat.projectId,
            title: this.chat.title, modelSelection: this.chat.model, runtimeMode: 'approval-required',
            interactionMode: 'default', branch: null, worktreePath: null
          });
        } else {
          this.subscribe();
        }
      } catch {
        this.fail('连接已断开，请重连以同步消息。');
      }
      return;
    }
    try {
      const address = await client.socketUrl();
      if (this.closed) {
        return;
      }
      this.socket.on('open', () => {
        if (this.closed) {
          return;
        }
        if (this.chat.projectId && this.chat.model) {
          this.command({
            type: 'thread.create', commandId: 'create-' + this.chat.id, threadId: this.chat.id,
            createdBy: 'user', creationSource: 'mobile', projectId: this.chat.projectId,
            title: this.chat.title, modelSelection: this.chat.model, runtimeMode: 'approval-required',
            interactionMode: 'default', branch: null, worktreePath: null
          });
        } else {
          this.subscribe();
          // Warm the model catalog in parallel with the thread projection.
          this.catalog().catch(() => {});
        }
      });
      this.socket.on('message', (err, data) => {
        if (this.closed) {
          return;
        }
        try {
          const raw = typeof data === 'string' ? data : this.decoder.decodeToString(new Uint8Array(data));
          this.receive(JSON.parse(raw) as Frame);
        } catch {
          this.fail('无法解析服务端数据，请检查版本后重连。');
        }
      });
      this.socket.on('error', () => this.fail('连接失败，请检查网络或重新配对。'));
      this.socket.on('close', () => this.fail('连接已断开，请重连以同步消息。'));
      await this.socket.connect(address, { pingInterval: 20, pongTimeout: 10 });
    } catch {
      this.fail('无法连接会话，请检查网络和配对权限。');
    }
  }

  private armTimeout(): void {
    clearTimeout(this.timeout);
    this.timeout = setTimeout(() => this.fail(this.pending ?
      '操作结果未知，请重连核实后再操作。' : '加载会话超时，请重连。'), 25000);
  }

  private subscribe(): void {
    this.armTimeout();
    const payload: Input = { threadId: this.chat.id, acceptBoundedSnapshot: true };
    if (this.shared) {
      if (this.sharedSub) {
        this.shared.unsubscribe(this.sharedSub);
      }
      try {
        this.sharedSub = this.shared.subscribe('orchestration.subscribeThread', payload,
          (values: Object[]) => this.applyUpdates(values as Update[]),
          (ok: boolean) => {
            this.sharedSub = '';
            if (!this.closed) {
              this.fail(!this.shared?.isReady() ? '连接已断开，请重连以同步消息。' :
                ok ? '会话订阅已结束，请重试连接。' : '无法继续订阅，请确认会话仍存在且有读取权限。');
            }
          });
      } catch {
        this.fail('连接已断开，请重连以同步消息。');
      }
      return;
    }
    this.write(JSON.stringify({ _tag: 'Request', id: '1', tag: 'orchestration.subscribeThread',
      payload, headers: [] }));
  }

  private applyUpdates(values: Update[]): void {
    let changed = false;
    for (const update of values) {
      if (update.projection) {
        clearTimeout(this.timeout);
        this.chat.worktreePath = update.projection.thread.worktreePath;
        this.model = update.projection.thread.modelSelection ?? this.model;
        this.runtimeMode = update.projection.thread.runtimeMode ?? '';
        this.plan = update.projection.thread.interactionMode === 'plan';
        this.activity = new Activity();
        update.projection.runtimeRequests.forEach((r: RuntimeRequest) => this.activity.request(r));
        update.projection.turnItems.forEach((item: Item) => this.activity.update(item));
        update.projection.subagents?.forEach((a: Agent) => this.activity.agent(a));
        update.projection.providerTurns?.forEach((t: ProviderTurn) => this.activity.turn(t));
        this.messages.clear();
        this.runs.clear();
        update.projection.messages.forEach((m: Message) => this.messages.set(m.id, m));
        update.projection.runs.forEach((r: Run) => this.runs.set(r.id, r));
        changed = true;
      } else if (update.event?.type === 'thread.model-selection-updated' || update.event?.type === 'thread.provider-switched') {
        this.model = (update.event.payload as ThreadInfo).modelSelection ?? this.model;
        changed = true;
      } else if (update.event?.type === 'runtime-request.updated') {
        const request = update.event.payload as RuntimeRequest;
        this.activity.request(request);
        changed = true;
      } else if (update.event?.type === 'thread.runtime-mode-updated') {
        this.runtimeMode = (update.event.payload as ThreadInfo).runtimeMode ?? this.runtimeMode;
        changed = true;
      } else if (update.event?.type === 'thread.interaction-mode-updated') {
        this.plan = (update.event.payload as ThreadInfo).interactionMode === 'plan';
        changed = true;
      } else if (update.event?.type === 'subagent.updated') {
        this.activity.agent(update.event.payload as Agent);
        changed = true;
      } else if (update.event?.type === 'provider-turn.updated') {
        this.activity.turn(update.event.payload as ProviderTurn);
        changed = true;
      } else if (update.event?.type === 'turn-item.updated') {
        changed = this.activity.update(update.event.payload as Item) || changed;
      } else if (update.event?.type === 'message.updated') {
        const m = update.event.payload as Message;
        this.messages.set(m.id, m);
        changed = true;
      } else if (update.event?.type === 'run.created' || update.event?.type === 'run.updated') {
        const run = update.event.payload as Run;
        this.runs.set(run.id, run);
        changed = true;
      }
    }
    if (changed) {
      this.publish();
    }
  }

  private async write(data: string): Promise<void> {
    if (this.closed) {
      return;
    }
    try {
      if (!await this.socket.send(data)) {
        this.fail('连接不可用，请重连核实会话状态。');
      }
    } catch {
      this.fail('连接不可用，请重连核实会话状态。');
    }
  }

  private command(payload: Command): void {
    this.pending = payload.type;
    this.armTimeout();
    if (this.shared) {
      const shared = this.shared;
      shared.call('orchestration.dispatchCommand', payload as Input).then(() => {
        if (this.closed) {
          return;
        }
        this.onCommandResult(payload.type, true);
      }).catch((err: Error) => {
        if (!this.closed) {
          if (!shared.isReady() || !/^(服务器拒绝|Server refused)/.test(err.message)) {
            this.fail('操作结果未知，请重连核实后再操作。');
            return;
          }
          this.onCommandResult(payload.type, false);
        }
      });
      return;
    }
    this.serial++;
    this.write(JSON.stringify({ _tag: 'Request', id: String(this.serial),
      tag: 'orchestration.dispatchCommand', payload, headers: [] }));
  }

  private onCommandResult(action: string, ok: boolean): void {
    if (this.pending === action) {
      this.pending = '';
    }
    clearTimeout(this.timeout);
    if (action === 'thread.create') {
      if (!ok) {
        this.fail('新建失败，请检查项目、模型和操作权限。');
        return;
      }
      this.chat.projectId = undefined;
      this.subscribe();
    } else {
      this.listener.receipt(action, ok);
    }
  }

  private rpc(tag: string, payload: RpcInput): Promise<RpcValue> {
    if (this.shared) {
      if (this.closed) {
        return Promise.reject(new Error('连接已断开'));
      }
      return this.shared.call(tag, payload as Input).then((value) => value as Object as RpcValue)
        .catch(() => {
          throw new Error('请求失败');
        });
    }
    return new Promise<RpcValue>((resolve, reject) => {
      if (this.closed) {
        reject(new Error('连接已断开'));
        return;
      }
      const id = 'aux-' + (++this.rpcId);
      const timer = setTimeout(() => {
        this.calls.delete(id);
        reject(new Error('请求超时'));
      }, 30000);
      this.calls.set(id, (result?: RpcValue) => {
        clearTimeout(timer);
        if (result) {
          resolve(result);
        } else {
          reject(new Error('请求失败'));
        }
      });
      this.write(JSON.stringify({ _tag: 'Request', id, tag, payload, headers: [] }));
    });
  }

  listFiles(directoryPath: string): Promise<WorkspaceResult> {
    return this.rpc('projects.listEntries', { cwd: this.cwd(), directoryPath });
  }

  readFile(relativePath: string): Promise<WorkspaceResult> {
    return this.rpc('projects.readFile', { cwd: this.cwd(), relativePath });
  }

  diff(file?: DiffStat): Promise<WorkspaceResult> {
    const input: RpcInput = { cwd: this.cwd(), sourceKind: 'working-tree', metadataOnly: !file };
    if (file) {
      input.file = { sourceKind: 'working-tree', path: file.path, previousPath: file.previousPath,
        changeType: file.changeType };
    }
    return this.rpc('review.getDiffPreview', input);
  }

  cwd(): string {
    return this.chat.worktreePath || this.chat.root;
  }

  attachTerminal(terminalId: string, cols: number, listener: (event: TerminalEvent) => void): void {
    this.detachTerminal();
    this.onTerminal = listener;
    const payload: RpcInput = { threadId: this.chat.id, terminalId, cwd: this.cwd(),
      worktreePath: this.chat.worktreePath ?? null, cols, rows: 24, maxHistoryBytes: 65536,
      restartIfNotRunning: true };
    if (this.shared) {
      try {
        this.terminalRequest = this.shared.subscribe('terminal.attach', payload as Input,
          (values: Object[]) => values.forEach((event: Object) => this.onTerminal?.(event as TerminalEvent)),
          (ok: boolean) => {
            this.terminalRequest = '';
            this.onTerminal?.({ type: ok ? 'closed' : 'error',
              message: '终端不可用，请检查工作目录和终端权限。' });
            this.onTerminal = undefined;
          });
      } catch {
        this.onTerminal?.({ type: 'error', message: '终端不可用，请检查工作目录和终端权限。' });
        this.onTerminal = undefined;
      }
      return;
    }
    this.terminalRequest = 'pty-' + (++this.rpcId);
    this.write(JSON.stringify({ _tag: 'Request', id: this.terminalRequest, tag: 'terminal.attach', payload, headers: [] }));
  }

  detachTerminal(): void {
    if (this.terminalRequest) {
      if (this.shared) {
        this.shared.unsubscribe(this.terminalRequest);
      } else {
        this.write(JSON.stringify({ _tag: 'Interrupt', requestId: this.terminalRequest, interruptors: [] }));
      }
      this.terminalRequest = '';
      this.onTerminal = undefined;
    }
  }

  async writeTerminal(terminalId: string, data: string, expectedPid?: number): Promise<void> {
    await this.rpc('terminal.write', { threadId: this.chat.id, terminalId, data, expectedPid });
  }

  async closeTerminal(terminalId: string): Promise<void> {
    await this.rpc('terminal.close', { threadId: this.chat.id, terminalId });
  }

  async updateModels(patch: ModelPatch): Promise<void> {
    const order = patch.setProviderModelOrder;
    if (order) {
      const previous = this.client?.catalogConfig?.settings?.providerModelPreferences?.[order.provider]?.modelOrder ?? [];
      const present = new Set(order.modelOrder);
      order.modelOrder = order.modelOrder.concat(previous.filter((slug: string) => !present.has(slug)));
    }
    await this.rpc('server.updateSettings', { patch });
    if (this.client) this.client.catalogConfig = undefined;
    this.catalogTask = undefined;
  }

  async catalog(refresh: boolean = false): Promise<Provider[]> {
    if (!this.catalogTask || refresh) {
      const client = this.client;
      const cwd = this.cwd();
      const projectId = this.chat.catalogProjectId ?? this.chat.projectId;
      this.catalogTask = this.rpc('server.getConfig', {}).then((value) => {
        const providers = usableProviders(value as ConfigSnapshot, cwd, projectId);
        if (client && !this.closed) {
          client.catalogConfig = value as ConfigSnapshot;
          client.catalogAt = Date.now();
        }
        return providers;
      }).catch((e: Error) => {
        this.catalogTask = undefined;
        throw e;
      });
    }
    return this.catalogTask;
  }

  async image(attachment: Attachment): Promise<string> {
    const result = await this.rpc('assets.createUrl', { resource: { _tag: 'attachment',
      attachmentId: attachment.id, fileName: attachment.name, mimeType: attachment.mimeType, disposition: 'inline' } });
    return result.relativeUrl ?? '';
  }

  select(model: Model): void {
    this.command({ type: model.instanceId === this.model.instanceId ? 'thread.model-selection.set' : 'provider.switch',
      threadId: this.chat.id, commandId: util.generateRandomUUID(), modelSelection: model });
  }

  respond(requestId: string, decision: string): void {
    this.command({ type: 'runtime-request.respond', threadId: this.chat.id, commandId: util.generateRandomUUID(),
      requestId, decision, createdBy: 'user', creationSource: 'mobile' });
  }

  async detail(itemId: string): Promise<Item | undefined> {
    return (await this.rpc('orchestration.getTurnItem', { threadId: this.chat.id, itemId })).item;
  }

  act(a: Action): void {
    this.command({ type: a.type, threadId: this.chat.id, commandId: util.generateRandomUUID(),
      runId: a.runId, targetRunId: a.targetRunId, queuedRunId: a.queuedRunId, subagentId: a.subagentId,
      beforeRunId: a.beforeRunId, runtimeMode: a.runtimeMode, interactionMode: a.interactionMode, text: a.text,
      requestId: a.requestId, answers: a.answers, createdBy: 'user', creationSource: 'mobile' });
  }

  fork(): void {
    this.command({ type: 'thread.fork', threadId: this.chat.id, commandId: util.generateRandomUUID(),
      sourceThreadId: this.chat.id, targetThreadId: util.generateRandomUUID(),
      sourcePoint: { type: 'latest_stable' }, title: this.chat.title + ' · 分叉',
      createdBy: 'user', creationSource: 'mobile' });
  }

  hasMessage(id: string): boolean {
    return this.messages.has(id);
  }

  dispatchMessage(payload: Command): void {
    if (this.closed || this.pending || payload.type !== 'message.dispatch' ||
      payload.threadId !== this.chat.id || !payload.commandId || !payload.messageId) {
      throw new Error('会话尚未就绪');
    }
    this.command(payload);
  }

  async prepareMessage(text: string, photos: Upload[], mode: string, target: string, planId: string,
    fresh: boolean, onProgress?: (ratio: number) => void): Promise<Command> {
    const messageId = util.generateRandomUUID();
    let attachments: Attachment[] = [];
    if (photos.length) {
      const prepared: PreparedPhoto[] = [];
      const uploadedIds: string[] = [];
      try {
        for (const photo of photos) {
          prepared.push(await preparePhoto(photo));
        }
        const total = prepared.reduce((sum: number, photo: PreparedPhoto) => sum + photo.sizeBytes, 0);
        let uploaded = 0;
        for (const photo of prepared) {
          const base = uploaded;
          const attachment = await this.uploadPhoto(photo, (ratio: number) => {
            onProgress?.(total > 0 ? Math.min(1, (base + photo.sizeBytes * ratio) / total) : 0);
          });
          uploadedIds.push(attachment.id);
          attachments.push(attachment);
          uploaded += photo.sizeBytes;
          onProgress?.(total > 0 ? Math.min(1, uploaded / total) : 1);
        }
      } catch (e) {
        uploadedIds.forEach((id: string) => {
          this.rpc('attachments.delete', { attachmentId: id }).catch(() => {});
        });
        const reason = (e as Error).message ?? '';
        throw new Error(reason || '图片上传失败');
      }
    }
    return {
      type: 'message.dispatch', commandId: util.generateRandomUUID(), threadId: this.chat.id,
      messageId, text, attachments, createdBy: 'user',
      creationSource: 'mobile', dispatchMode: { type: mode, targetRunId: mode === 'steer_active' ? target : undefined },
      explicitQueue: mode === 'queue_after_active' ? true : undefined, freshContext: fresh || undefined,
      sourcePlanRef: planId ? { threadId: this.chat.id, planId } : undefined
    };
  }

  private async uploadPhoto(photo: PreparedPhoto, onProgress: (ratio: number) => void): Promise<Attachment> {
    const slot = await this.rpc('attachments.createUploadUrl', {
      type: 'image', name: photo.name, mimeType: photo.mimeType, sizeBytes: photo.sizeBytes
    });
    if (!slot.attachmentId || !slot.relativeUrl) {
      throw new Error('图片上传失败');
    }
    const endpoint = (this.client?.origin ?? '') + slot.relativeUrl;
    await this.uploadBytes(endpoint, photo.mimeType, photo.bytes, onProgress);
    return { type: 'image', id: slot.attachmentId, name: photo.name, mimeType: photo.mimeType, sizeBytes: photo.sizeBytes };
  }

  private uploadBytes(endpoint: string, mimeType: string, bytes: ArrayBuffer,
    onProgress: (ratio: number) => void): Promise<void> {
    const client = http.createHttp();
    return new Promise<void>((resolve, reject) => {
      let settled = false;
      const done = (error?: Error) => {
        if (settled) {
          return;
        }
        settled = true;
        try {
          client.off('dataSendProgress');
          client.destroy();
        } catch {
          // The HTTP client may already be released after a transport error.
        }
        if (error) {
          reject(error);
        } else {
          resolve();
        }
      };
      try {
        client.on('dataSendProgress', (info: http.DataSendProgressInfo) => {
          const total = info.totalSize > 0 ? info.totalSize : bytes.byteLength;
          const sent = Math.max(0, Math.min(info.sendSize, total));
          // The socket buffer can accept the whole body before the server has received it.
          onProgress(total > 0 ? Math.min(0.99, sent / total) : 0);
        });
      } catch {
        // Progress events are optional; the upload still completes without them.
      }
      client.request(endpoint, {
        method: http.RequestMethod.POST,
        header: { 'Content-Type': mimeType },
        extraData: bytes,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 15000,
        readTimeout: 180000,
        usingCache: false,
        maxRedirects: 0
      }).then((response: http.HttpResponse) => {
        if (response.responseCode >= 200 && response.responseCode < 300) {
          onProgress(1);
          done();
        } else if (response.responseCode === 413) {
          done(new Error('图片超过当前连接的大小限制'));
        } else if (response.responseCode === 404) {
          done(new Error('图片上传链接已失效，请重试'));
        } else {
          done(new Error('图片上传失败（HTTP ' + response.responseCode + '）'));
        }
      }).catch(() => {
        done(new Error('图片上传失败，请检查网络'));
      });
    });
  }

  stop(runId: string): void {
    this.command({ type: 'run.interrupt', commandId: util.generateRandomUUID(),
      threadId: this.chat.id, runId, holdQueue: true });
  }

  private receive(frame: Frame): void {
    if (this.terminalRequest && frame.requestId === this.terminalRequest) {
      if (frame._tag === 'Chunk') {
        const events = frame.values as Object[] as TerminalEvent[];
        events.forEach((event: TerminalEvent) => this.onTerminal?.(event));
        this.write(JSON.stringify({ _tag: 'Ack', requestId: frame.requestId }));
      } else if (frame._tag === 'Exit') {
        this.terminalRequest = '';
        this.onTerminal?.({ type: frame.exit?._tag === 'Success' ? 'closed' : 'error',
          message: '终端不可用，请检查工作目录和终端权限。' });
        this.onTerminal = undefined;
      }
    } else if (frame._tag === 'Exit' && this.calls.has(frame.requestId)) {
      const reply = this.calls.get(frame.requestId);
      this.calls.delete(frame.requestId);
      reply?.(frame.exit?._tag === 'Success' ? frame.exit.value ?? {} as RpcValue : undefined);
    } else if (frame._tag === 'Exit' && frame.requestId === '1') {
      this.fail('无法继续订阅，请确认会话仍存在且有读取权限。');
    } else if (frame._tag === 'Exit' && this.pending && frame.requestId === String(this.serial)) {
      clearTimeout(this.timeout);
      const action = this.pending;
      this.pending = '';
      const ok = frame.exit?._tag === 'Success';
      if (action === 'thread.create') {
        if (!ok) {
          this.fail('新建失败，请检查项目、模型和操作权限。');
          return;
        }
        this.chat.projectId = undefined;
        this.subscribe();
      } else {
        this.listener.receipt(action, ok);
      }
    } else if (frame._tag === 'Chunk' && frame.requestId === '1' && frame.values) {
      this.write(JSON.stringify({ _tag: 'Ack', requestId: '1' }));
      this.applyUpdates(frame.values);
    } else if (frame._tag === 'Defect') {
      this.fail('服务端无法处理请求，请检查版本与权限。');
    }
  }

  private publish(): void {
    let activeRun = '';
    let status = 'idle';
    let newest = -1;
    this.runs.forEach((run: Run) => {
      const active = ['preparing', 'starting', 'running', 'waiting'].includes(run.status);
      if ((active && !activeRun) || ((active === (activeRun !== '')) && run.ordinal > newest)) {
        newest = run.ordinal;
        status = run.status;
        activeRun = active ? run.id : '';
      }
    });
    const queued = Array.from(this.runs.values()).filter((r: Run) => r.status === 'queued')
      .sort((a: Run, b: Run) => (a.queuePosition ?? a.ordinal) - (b.queuePosition ?? b.ordinal));
    const queue: QueueEntry[] = queued.map((r: Run): QueueEntry => {
      return { id: r.id, text: this.messages.get(r.userMessageId)?.text ?? '', held: !!r.queueHeld };
    });
    const messages = Array.from(this.messages.values()).filter((m: Message) =>
      !queued.some((r: Run) => r.userMessageId === m.id));
    this.listener.changed({ messages, activeRun, status, model: this.model, work: this.activity.snapshot(),
      plan: this.plan, runtimeMode: this.runtimeMode, queue });
  }

  private fail(reason: string): void {
    if (!this.closed) {
      this.close();
      this.listener.disconnected(reason);
    }
  }

  close(): void {
    if (this.closed) {
      return;
    }
    this.closed = true;
    if (this.shared && this.sharedSub) {
      this.shared.unsubscribe(this.sharedSub);
      this.sharedSub = '';
    }
    if (this.shared && this.terminalRequest) {
      this.shared.unsubscribe(this.terminalRequest);
      this.terminalRequest = '';
    }
    this.onTerminal?.({ type: 'error', message: '连接已断开，返回会话重连后可重新打开终端。' });
    this.onTerminal = undefined;
    this.calls.forEach((reply: (result?: RpcValue) => void) => reply());
    this.calls.clear();
    clearTimeout(this.timeout);
    try {
      this.socket.close().catch(() => {});
    } catch {
      // A ticket request may still be in progress, before the socket is connected.
    }
  }
}
