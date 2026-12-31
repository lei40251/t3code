import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { RefreshButton, CenteredLoading } from './Loading';
import { Welcome } from './Welcome';
import { Icon } from './Icon';
import { EmptyState, Notice } from '../Notice';
import { Usage } from './Usage';
import { Admin } from './Admin';
import { Automation } from './Automation';
import { Management } from './Management';
import { Match } from '../ShellStream';
import { Group, retryDelay } from '../T3Client';
import { connection } from '@kit.NetworkKit';
import { ConnectPanel } from './ConnectPanel';
import { Computer, bootstrap } from '../Connect';
import { restoredToken, signInPage, restoreRelayCookies, saveRelayCookies } from '../RelaySession';
import { webview } from '@kit.ArkWeb';
import { Session, store, Host, catalog, session, remember, forget, saveHosts } from '../Connections';
import { ServerPanel } from './ServerPanel';
import { common, wantAgent } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { notificationManager } from '@kit.NotificationKit';
import { ShellStream, notifyStatus } from '../ShellStream';
import { scanBarcode } from '@kit.ScanKit';
import { util } from '@kit.ArkTS';
import { Chat } from './Chat';
import { Conversation } from '../ThreadStream';
import { Pairing, parsePairing, Project, Shell, T3Client, Thread } from '../T3Client';
import { SettingsPanel } from './Settings';
import { savePreference, t } from '../Appearance';
import { ConfigSnapshot } from '../ChatOptions';
import { accent, accentSoft, bg, danger, dangerSoft, muted, selected, success, surface, surfaceAlt, track, text as ink, menuOptions, optionInk } from '../Theme';

function running(thread: Thread): boolean {
  return ['preparing', 'queued', 'starting', 'running'].includes(thread.status);
}

function sentAt(thread: Thread): string {
  const sent = thread.latestUserAuthoredMessageAt === undefined ?
    thread.latestRunRequestedAt : thread.latestUserAuthoredMessageAt;
  return sent && (!thread.createdAt || sent > thread.createdAt) ? sent : thread.createdAt ?? thread.updatedAt;
}

function statusText(status: string): string {
  const labels: Record<string, string> = {
    'idle': t('空闲', 'Idle'), 'preparing': t('准备中', 'Preparing'), 'queued': t('排队中', 'Queued'),
    'starting': t('启动中', 'Starting'), 'running': t('运行中', 'Running'), 'waiting': t('等待中', 'Waiting'),
    'completed': t('已完成', 'Completed'), 'interrupted': t('已中断', 'Interrupted'), 'failed': t('失败', 'Failed'),
    'cancelled': t('已取消', 'Cancelled'), 'rolled_back': t('已回退', 'Rolled back')
  };
  return labels[status] ?? status;
}

@Entry
@Component
struct Index {
  @State code: string = '';
  @State searching: boolean = false;
  @State input: string = '';
  @State target: string = '';
  @State connected: boolean = false;
  @State busy: boolean = false;
  @State error: string = '';
  @State shell: Shell = { projects: [], threads: [], archivedThreads: [] };
  @State selected: string = '';
  @State allProjects: boolean = false;
  @State choosingProject: boolean = false;
  @State archived: boolean = false;
  @State readOnly: boolean = false;
  @State files: boolean = true;
  @State terminal: boolean = false;
  @State chat?: Conversation = undefined;
  private parents: Conversation[] = [];
  @State wide: boolean = false;
  @StorageLink('alerts') alerts: boolean = false;
  @State offline: boolean = false;
  private sync?: ShellStream;
  @State private streamReady: boolean = false;
  private retry = -1;
  private failures: number = 0;
  private renewalTimer: number = -1;
  private recoveredTimer: number = -1;
  private noNetwork: boolean = false;
  private wakePending: boolean = false;
  @State private recovery: string = '';
  @State private blocked: boolean = false;
  @State private restored: boolean = false;
  @State private restoringLogin: boolean = false;
  private relayController: webview.WebviewController = new webview.WebviewController();
  @State hosts: Host[] = [];
  @State current?: Host = undefined;
  @State settings: boolean = false;
  @State direct: boolean = false;
  @State page: string = 'threads';
  @State drawerOpen: boolean = false;
  @StorageProp('theme') theme: string = 'system';
  @StorageProp('navStyle') navStyle: string = 'oneui';
  @StorageProp('listStyle') listStyle: string = 'standard';
  @StorageLink('workingExpanded') workingExpanded: boolean = false;
  @StorageProp('lang') lang: string = 'zh';
  @State connectTunnel: boolean = false;
  @State toolsOpen: boolean = false;
  private automationPanel: boolean = false;
  @State private changingAlerts: boolean = false;
  @StorageProp('pendingThread') @Watch('systemChanged') pendingThread: string = '';
  @StorageProp('pendingLink') @Watch('systemChanged') pendingLink: string = '';
  @StorageProp('launchAction') @Watch('systemChanged') launchAction: string = '';
  @StorageProp('shareSeq') @Watch('systemChanged') shareSeq: number = 0;
  @State gitWrite: boolean = false;
  @State adminWrite: boolean = false;
  @State manage: boolean = false;
  @State loginOpen: boolean = false;
  @State archive: Thread[] = [];
  @State loadingArchive: boolean = false;
  private archiveRequest = 0;
  @State managing: boolean = false;
  @State items: Thread[] = [];
  private sessionList: ListScroller = new ListScroller();
  private reminderOpen: boolean = false;
  private quickBusy: boolean = false;
  @State editProject?: Project = undefined;
  @State query: string = '';
  @State matches: Match[] = [];
  @State filter: string = '全部';
  @State selecting: boolean = false;
  @State checked: string[] = [];
  private searchTimer = -1;
  private client?: T3Client;
  private network?: connection.NetConnection;
  private networkTimer = -1;
  private route: string = '';
  @State private streamGeneration: number = 0;
  private hidden: boolean = false;
  private suspendRequest: number = -1;
  private backgroundGeneration = 0;
  private connectionTask = -1;
  private taskCancelled = (info: backgroundTaskManager.ContinuousTaskCancelInfo): void => {
    if (info.id !== this.connectionTask) return;
    this.connectionTask = -1;
    clearTimeout(this.retry);
    console.info('T3 background connection cancelled: ' + info.reason);
  };
  private taskSuspended = (info: backgroundTaskManager.ContinuousTaskSuspendInfo): void => {
    if (info.continuousTaskId === this.connectionTask) {
      console.info('T3 background connection suspended: ' + info.suspendReason);
    }
  };
  private pending?: Pairing;

  private async activate(client: T3Client, environmentId: string, label: string): Promise<void> {
    const previous = this.hosts.find((h: Host) => h.origin === client.origin && h.environmentId === environmentId);
    const host: Host = { id: previous?.id ?? util.generateRandomUUID(), name: label,
      origin: client.origin, environmentId, tunnel: previous?.tunnel ?? '' };
    client.routes(host);
    this.current = host;
    try {
      this.hosts = await remember(host, client.credentials(), this.hosts);
    } catch {
      this.error = '安全存储不可用，本次连接仅在内存中保留。';
    }
    this.client = client;
    this.pending = undefined;
    this.allProjects = true;
    this.connected = true;
  }

  private async selectCloud(client: T3Client, computer: Computer, snapshot: Shell): Promise<void> {
    if (!this.loginOpen || this.busy) return;
    this.busy = true;
    this.error = '';
    this.target = client.origin;
    this.loginOpen = false;
    this.chat = undefined;
    this.parents = [];
    this.selected = '';
    this.resetList();
    this.archived = false;
    this.resetRecovery();
    this.sync?.close();
    await this.activate(client, computer.environmentId, computer.label);
    const warning = this.error;
    this.busy = false;
    this.sync?.close();
    this.sync = undefined;
    this.streamReady = false;
    await this.load(snapshot);
    if (!this.error) this.error = warning;
  }

  aboutToAppear(): void {
    try {
      backgroundTaskManager.on('continuousTaskCancel', this.taskCancelled);
      backgroundTaskManager.on('continuousTaskSuspend', this.taskSuspended);
    } catch (err) {
      console.warn('T3 background events unavailable: ' + (err as BusinessError).code);
    }
    try {
      this.network = connection.createNetConnection();
      this.network.on('netAvailable', () => this.networkChanged(true));
      this.network.on('netLost', () => this.networkChanged(false));
      this.network.register(() => {});
    } catch {
      // Socket close events also trigger recovery on devices without network monitoring.
    }
    this.restore();
  }

  private async restore(): Promise<void> {
    this.busy = true;
    try {
      const saved = await catalog();
      this.hosts = saved.hosts;
      const last = saved.hosts.find((h: Host) => h.id === saved.active);
      if (last) {
        await this.choose(last, true);
      }
    } catch {
      this.error = '无法读取安全存储，请解锁设备后重试。';
    } finally {
      this.busy = false;
    }
  }

  private async restoreGrant(client: T3Client, host: Host, accountId: string): Promise<Pairing> {
    const active = (): boolean => this.client === client && this.current?.id === host.id;
    if (!active() || this.restoringLogin) throw new Error('中继登录暂不可用，请重试。');
    this.restoringLogin = true;
    try {
      await restoreRelayCookies();
      const token = await restoredToken(this.relayController, accountId, active);
      if (!active()) throw new Error('连接已切换。');
      const computer: Computer = { environmentId: host.environmentId, label: host.name,
        endpoint: { httpBaseUrl: host.origin } };
      return await bootstrap(token, computer);
    } finally {
      this.restoringLogin = false;
    }
  }

  private async choose(host: Host, restoring: boolean = false): Promise<void> {
    this.busy = true;
    try {
      const client = new T3Client(host.origin);
      client.restore(await session(host.id));
      client.routes(host);
      const accountId = client.accountId;
      if (client.isCloud() && accountId) {
        client.cloudGrant = () => this.restoreGrant(client, host, accountId);
      }
      if (!restoring) {
        await saveHosts(this.hosts, host.id);
      }
      this.current = host;
      this.target = host.origin;
      this.client = client;
      this.allProjects = true;
      this.connected = true;
      this.busy = false;
      await this.load();
    } catch {
      this.error = '无法恢复安全凭据，请解锁设备或重新配对。';
    } finally {
      this.busy = false;
    }
  }

  private async removeHost(host: Host): Promise<void> {
    this.busy = true;
    try {
      this.hosts = await forget(host, this.hosts);
    } catch {
      this.error = '删除失败，请解锁设备后重试。';
    } finally {
      this.busy = false;
    }
  }

  private async changeRoute(route: string): Promise<void> {
    const host = this.current;
    const client = this.client;
    if (!host || !client || this.busy) {
      return;
    }
    this.settings = false;
    this.busy = true;
    try {
      if (route) {
        await client.describe(route);
      }
      const updated: Host = { id: host.id, name: host.name, environmentId: host.environmentId,
        origin: host.origin, tunnel: route };
      this.hosts = await remember(updated, client.credentials(), this.hosts);
      this.current = updated;
      client.routes(updated);
    } catch {
      this.error = '无法验证隧道或保存设置，请检查电脑端 T3 Connect。';
      return;
    } finally {
      this.busy = false;
    }
    this.load();
  }

  private async signOut(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.settings = false;
    this.busy = true;
    try {
      await saveHosts(this.hosts, '');
      this.disconnect();
    } catch {
      this.error = '未能关闭自动连接，请解锁后重试。';
    } finally {
      this.busy = false;
    }
  }

  private saveAlerts(enabled: boolean): void {
    this.alerts = enabled;
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    if (context) {
      savePreference(context, 'alerts', enabled ? 'true' : 'false');
    }
  }

  private async toggleAlerts(): Promise<void> {
    if (this.changingAlerts) return;
    if (this.alerts) {
      this.saveAlerts(false);
      return;
    }
    this.changingAlerts = true;
    this.error = '';
    const client = this.client;
    try {
      if (!await notificationManager.isNotificationEnabled()) {
        await notificationManager.requestEnableNotification(this.getUIContext().getHostContext() as common.UIAbilityContext);
      }
      if (this.client === client) {
        if (await notificationManager.isNotificationEnabled()) {
          this.saveAlerts(true);
        } else {
          this.error = '请在系统设置中允许通知。';
        }
      }
    } catch {
      this.error = '请在系统设置中允许通知。';
    } finally {
      this.changingAlerts = false;
    }
  }

  private networkChanged(available: boolean): void {
    clearTimeout(this.networkTimer);
    this.networkTimer = setTimeout(async () => {
      if (!this.connected || this.blocked) return;
      try {
        this.noNetwork = (await connection.getDefaultNet()).netId === 0;
      } catch {
        this.noNetwork = !available;
      }
      if (!this.connected || this.blocked) return;
      if (this.noNetwork) {
        clearTimeout(this.recoveredTimer);
        clearTimeout(this.renewalTimer);
        clearTimeout(this.retry);
        this.sync?.close();
        this.streamReady = false;
        this.offline = true;
        this.restored = false;
        this.recovery = t('网络不可用，联网后自动恢复', 'Offline. Waiting for a network.');
      } else if (!this.hidden || this.connectionTask >= 0) {
        this.retryNow();
      }
    }, 450);
  }

  private resetRecovery(): void {
    clearTimeout(this.retry);
    clearTimeout(this.renewalTimer);
    clearTimeout(this.recoveredTimer);
    this.blocked = false;
    this.restored = false;
    this.failures = 0;
    this.recovery = '';
    this.wakePending = false;
    this.noNetwork = false;
  }

  private retryNow(): void {
    if (this.blocked) {
      if (this.client?.isCloud()) {
        this.loginOpen = true;
      } else {
        this.signOut();
      }
      return;
    }
    this.noNetwork = false;
    if (this.busy) {
      this.wakePending = true;
      return;
    }
    clearTimeout(this.retry);
    if (this.offline) this.recovery = t('正在重新连接…', 'Reconnecting…');
    this.load();
  }

  private ready(client: T3Client): void {
    if (this.client !== client) return;
    const recovered = this.offline;
    this.resetRecovery();
    this.offline = false;
    this.streamReady = true;
    if (recovered) {
      this.restored = true;
      this.recovery = t('已恢复连接', 'Back online');
      this.recoveredTimer = setTimeout(() => { this.restored = false; this.recovery = ''; }, 2200);
    }
    const delay = client.renewalDelay();
    if (delay) {
      this.renewalTimer = setTimeout(() => {
        if (this.client === client && (!this.hidden || this.connectionTask >= 0)) this.retryNow();
      }, delay);
    }
  }

  private scheduleRetry(reason: string = '', lost: boolean = false): void {
    this.offline = true;
    this.restored = false;
    clearTimeout(this.retry);
    clearTimeout(this.recoveredTimer);
    clearTimeout(this.renewalTimer);
    this.blocked = /请在电脑端批准|中继授权失败|服务器地址已变化|登录授权已失效|登录页已关闭|会话已结束|重新登录|配对凭据|没有所需权限|服务器身份|项目列表格式|HTTP (400|401|403|404)|未接受登录令牌/.test(reason);
    if (this.blocked) {
      this.recovery = /批准|地址已变化|身份|格式|权限|HTTP (403|404)/.test(reason) ? reason :
        (this.client?.isCloud() ? t('登录授权失效，请重新登录', 'Sign in again to reconnect') :
          t('配对授权失效，请重新配对', 'Pair again to reconnect'));
      return;
    }
    if (this.noNetwork) {
      this.recovery = t('网络不可用，联网后自动恢复', 'Offline. Waiting for a network.');
      return;
    }
    if (this.hidden && this.suspendRequest < 0 && this.connectionTask < 0) return;
    const wait = retryDelay(this.failures, lost);
    this.failures++;
    const cause = /HTTP 5|离线/.test(reason) ? t('电脑暂不可达', 'Host unreachable') : t('连接中断', 'Disconnected');
    this.recovery = cause + ' · ' + t('第 ', 'Retry ') + this.failures + t(' 次重试，约 ', ' in ~') +
      Math.ceil(wait / 1000) + t(' 秒后', 's');
    this.retry = setTimeout(() => this.retryNow(), wait);
  }

  private updateShell(snapshot: Shell): void {
    this.shell = snapshot;
    if (this.hidden && this.suspendRequest >= 0 && !this.hasActiveRuns()) this.endBackgroundSync();
    if (!snapshot.projects.some((p: Project) => p.id === this.selected)) {
      this.selected = '';
    }
  }

  aboutToDisappear(): void {
    try {
      backgroundTaskManager.off('continuousTaskCancel', this.taskCancelled);
      backgroundTaskManager.off('continuousTaskSuspend', this.taskSuspended);
    } catch {
      // Registration may have been denied by the system.
    }
    clearTimeout(this.networkTimer);
    this.network?.unregister(() => {});
    this.disconnect();
  }

  onPageHide(): void {
    if (this.hidden) return;
    this.hidden = true;
    saveRelayCookies().catch(() => {});
    clearTimeout(this.networkTimer);
    this.sync?.cancelProbe();
    if (this.connected && this.sync && !this.offline) {
      this.startConnectionTask(++this.backgroundGeneration);
    } else {
      this.startShortSync();
    }
  }

  private async startConnectionTask(generation: number): Promise<void> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      const request = new backgroundTaskManager.ContinuousTaskRequest();
      request.backgroundTaskModes = [backgroundTaskManager.BackgroundTaskMode.MODE_MULTI_DEVICE_CONNECTION];
      request.backgroundTaskSubmodes = [backgroundTaskManager.BackgroundTaskSubmode.SUBMODE_NORMAL_NOTIFICATION];
      request.wantAgent = await wantAgent.getWantAgent({
        wants: [{ bundleName: context.abilityInfo.bundleName, abilityName: context.abilityInfo.name }],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 2,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      });
      if (generation !== this.backgroundGeneration) return;
      const result = await backgroundTaskManager.startBackgroundRunning(context, request);
      const id = result.continuousTaskId;
      if (id === undefined) throw new Error('Missing continuous task ID');
      // The user may already be back in the app when the OS grants the request.
      if (generation !== this.backgroundGeneration) {
        await backgroundTaskManager.stopBackgroundRunning(context, id);
        return;
      }
      this.connectionTask = id;
      console.info('T3 background connection started: ' + id);
    } catch (err) {
      console.warn('T3 background connection unavailable: ' + (err as BusinessError).code);
      if (generation === this.backgroundGeneration) this.startShortSync();
    }
  }

  private startShortSync(): void {
    if (!this.connected || this.suspendRequest >= 0) return;
    if (!this.chat && !this.busy && !this.hasActiveRuns()) return;
    try {
      const task = backgroundTaskManager.requestSuspendDelay('同步会话消息和任务状态', () => {
        if (this.suspendRequest === task.requestId) this.endBackgroundSync();
      });
      this.suspendRequest = task.requestId;
    } catch {
      // The system may have exhausted this app's transient task quota.
      this.suspendRequest = -1;
    }
  }

  private hasActiveRuns(): boolean {
    return this.shell.threads.some((thread: Thread) =>
      ['preparing', 'starting', 'running'].includes(thread.status));
  }

  private endBackgroundSync(): void {
    this.backgroundGeneration++;
    if (this.connectionTask >= 0) {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const taskId = this.connectionTask;
      this.connectionTask = -1;
      backgroundTaskManager.stopBackgroundRunning(context, taskId).then(() => {
        console.info('T3 background connection stopped: ' + taskId);
      }).catch((err: BusinessError) => {
        console.warn('T3 background connection stop failed: ' + err.code);
      });
    }
    if (this.suspendRequest < 0) return;
    const id = this.suspendRequest;
    this.suspendRequest = -1;
    if (this.hidden) clearTimeout(this.retry);
    try {
      backgroundTaskManager.cancelSuspendDelay(id);
    } catch {
      // The OS may already have reclaimed the task.
    }
  }

  onPageShow(): void {
    const resumed = this.hidden;
    this.hidden = false;
    this.endBackgroundSync();
    const sync = this.sync;
    if (this.connected && !this.blocked && (this.offline || (resumed && this.client?.renewalDelay() === 15000) || (this.current?.tunnel && this.route === this.current.tunnel))) {
      this.retryNow();
    }
    if (resumed && !this.busy && !this.blocked && sync?.isReady()) {
      sync.probe(() => {
        if (this.sync !== sync) return;
        sync.close();
        this.streamReady = false;
        this.offline = true;
        this.load();
      });
    }
    this.handleSystem();
  }

  private systemChanged(): void {
    this.handleSystem();
  }

  private async openSharedThread(id: string): Promise<void> {
    if (!this.connected || !this.client || this.busy) {
      return;
    }
    let thread = this.shell.threads.concat(this.shell.archivedThreads).find((item: Thread) => item.id === id);
    if (!thread) {
      thread = { id, projectId: '', title: t('会话', 'Thread'), updatedAt: new Date().toISOString(), status: '' };
    }
    AppStorage.setOrCreate('pendingThread', '');
    this.openThread(thread);
  }

  private linkThread(link: string): string {
    const match = /^t3code:\/\/thread\/([^?#]+)/.exec(link);
    if (match) {
      return decodeURIComponent(match[1]);
    }
    const query = link.split('?')[1] ?? '';
    for (const part of query.split('&')) {
      const pair = part.split('=');
      if (pair[0] === 'thread' && pair[1]) {
        return decodeURIComponent(pair[1]);
      }
    }
    return '';
  }

  private handleSystem(): void {
    const action = AppStorage.get<string>('launchAction') ?? '';
    if (action) {
      AppStorage.setOrCreate('launchAction', '');
      if (action === 'new_thread') {
        if (this.connected && this.client?.canOperate && !this.busy && this.shell.projects.length) {
          if (this.selected) {
            this.createChat();
          } else {
            this.choosingProject = true;
          }
        }
      } else if (action === 'search') {
        if (this.connected) {
          this.parents = [];
          this.chat = undefined;
          this.resetList();
          this.page = 'threads';
          this.allProjects = !this.selected;
          this.searching = true;
          try {
            focusControl.requestFocus('search');
          } catch {
            // Focusing search is unavailable on this window version.
          }
        }
      } else if (action === 'connect' && !this.connected) {
        this.loginOpen = true;
      }
    }
    const waiting = AppStorage.get<string>('pendingThread') ?? '';
    if (waiting && this.connected && !this.busy) {
      this.openSharedThread(waiting);
    }
    const link = AppStorage.get<string>('pendingLink') ?? '';
    if (link) {
      if (link.startsWith('t3code://pair')) {
        if (!this.connected && !this.busy) {
          AppStorage.setOrCreate('pendingLink', '');
          this.prepare(link);
        }
      } else {
        const threadId = this.linkThread(link);
        if (!threadId) {
          AppStorage.setOrCreate('pendingLink', '');
        } else if (this.connected && !this.busy) {
          AppStorage.setOrCreate('pendingLink', '');
          this.openSharedThread(threadId);
        }
      }
    }
    const seq = AppStorage.get<number>('shareSeq') ?? 0;
    if (seq > 0 && this.connected && this.client?.canOperate && !this.busy && !this.chat) {
      const project = this.shell.projects.find((item: Project) => item.id === this.selected) ?? this.shell.projects[0];
      if (project) {
        this.selected = project.id;
        this.createChat();
      }
    }
  }

  private useAddress(): void {
    const address = this.input.trim();
    if (!this.code.trim()) {
      this.prepare(address);
      return;
    }
    const host = address.split(/[?#]/)[0];
    const scheme = /^(?:\d{1,3}\.){3}\d{1,3}(?::\d+)?$|^\[[a-fA-F0-9:]+\](?::\d+)?$/.test(host) ? 'http://' : 'https://';
    this.prepare((host.includes('://') ? host : scheme + host) + '#token=' + encodeURIComponent(this.code.trim()));
  }

  private prepare(value: string): void {
    this.code = '';
    this.input = '';
    this.error = '';
    try {
      this.pending = parsePairing(value);
      this.target = this.pending.origin;
    } catch {
      this.error = '无法识别配对链接，请从电脑端复制完整链接或重新扫码。';
    }
  }

  private async scan(): Promise<void> {
    this.busy = true;
    try {
      const context = this.getUIContext().getHostContext();
      if (context) {
        const result = await scanBarcode.startScanForResult(context);
        this.prepare(result.originalValue);
      }
    } catch {
      this.error = '未完成扫码，可重试或粘贴配对链接。';
    } finally {
      this.busy = false;
    }
  }

  private async load(initial?: Shell): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.error = '';
    try {
      if (!this.client && this.pending) {
        const client = new T3Client(this.target);
        const descriptor = await client.describe(this.target);
        const pairing = this.pending;
        if (!pairing || pairing.origin !== this.target) {
          throw new Error('服务器地址已变化，请重新选择。');
        }
        await client.pair(pairing.credential, this.readOnly, this.files, this.terminal,
          this.connectTunnel, this.manage, false, this.gitWrite, this.adminWrite);
        await this.activate(client, descriptor.environmentId, descriptor.label);
      }
      if (this.client) {
        clearTimeout(this.retry);
        const client = this.client;
        const host = this.current;
        client.onRenewing = () => {
          if (this.client !== client) return;
          clearTimeout(this.recoveredTimer);
          this.restored = false;
          this.recovery = t('正在更新连接授权…', 'Renewing access…');
        };
        if (host) {
          client.onRenew = async (next: Session) => {
            if (this.client === client && this.current?.id === host.id) {
              await store('session-' + host.id, JSON.stringify(next));
            }
          };
        }
        let prepared: Promise<string> | undefined;
        const snapshot = initial ?? await client.snapshot((origin: string) => {
          // Only request a ticket after identity verification, and replace it on tunnel fallback.
          if (this.client === client && (!this.sync?.isReady() || origin !== this.route)) {
            prepared = client.socketUrl(origin).catch(() => '');
          }
        });
        if (this.client !== client) {
          return;
        }
        if (this.route !== client.origin) {
          this.sync?.close();
        }
        this.target = client.origin;
        this.route = client.origin;
        this.updateShell(snapshot);
        let sync = this.sync;
        if (!sync || !sync.isReady()) {
          sync?.close();
          sync = new ShellStream();
          this.sync = sync;
          this.streamGeneration++;
          this.streamReady = false;
          sync.open(client, snapshot, (next: Shell) => {
            if (this.sync === sync) this.updateShell(next);
          }, (status: string, id: string, title: string) => {
            if (!this.alerts) return;
            if (!this.hidden && this.chat?.id === id) return;
            const onlyNeeded = AppStorage.get<boolean>('notifyOnlyNeeded') ?? false;
            if (onlyNeeded && status === 'completed') return;
            notifyStatus(status, id, title).then((ok: boolean) => {
              if (ok || this.client !== client) {
                return;
              }
              this.saveAlerts(false);
              this.error = '无法发送通知，请检查系统通知权限。';
            });
          }, (reason?: string) => {
            if (this.sync !== sync) return;
            this.streamReady = false;
            this.scheduleRetry(reason, true);
          }, () => {
            if (this.sync !== sync) return;
            this.ready(client);
            if (this.archived) {
              this.loadArchive();
            }
          }, prepared);
          this.prefetch(sync, client);
        } else {
          this.ready(client);
          if (this.archived) await this.loadArchive();
        }
      }
    } catch (e) {
      const message = (e as Error).message ?? '';
      if (this.client) {
        this.scheduleRetry(message);
        return;
      }
      this.error = /^(请在电脑端批准|配对凭据|没有所需权限|服务器|项目列表)/.test(message) ? message :
        '连接失败，请检查网络和服务器地址。若链接已使用，请重新生成。';
    } finally {
      this.busy = false;
      if (this.wakePending && this.client && !this.blocked) {
        this.wakePending = false;
        this.retryNow();
      }
      this.handleSystem();
    }
  }

  private prefetch(sync: ShellStream, client: T3Client): void {
    sync.waitReady().then(() => {
      if (this.client !== client || !sync.isReady()) {
        return;
      }
      if (!client.catalogConfig || Date.now() - client.catalogAt > 300000) {
        sync.call('server.getConfig', {}).then((value) => {
          if (this.client !== client) {
            return;
          }
          client.catalogConfig = value as ConfigSnapshot;
          client.catalogAt = Date.now();
        }).catch(() => {});
      }
    }).catch(() => {});
  }

  private disconnect(): void {
    this.endBackgroundSync();
    this.parents = [];
    this.automationPanel = false;
    this.archive = [];
    this.archiveRequest++;
    this.loadingArchive = false;
    this.resetList();
    this.managing = false;
    this.items = [];
    this.editProject = undefined;
    clearTimeout(this.retry);
    this.sync?.close();
    this.sync = undefined;
    this.streamReady = false;
    this.chat = undefined;
    this.offline = false;
    this.resetRecovery();
    this.client = undefined;
    this.current = undefined;
    this.settings = false;
    this.route = '';
    this.manage = false;
    this.page = 'threads';
    this.direct = false;
    this.code = '';
    this.input = '';
    this.toolsOpen = false;
    this.gitWrite = false;
    this.adminWrite = false;
    this.connectTunnel = false;
    this.terminal = false;
    this.pending = undefined;
    this.shell = { projects: [], threads: [], archivedThreads: [] };
    this.target = '';
    this.selected = '';
    this.allProjects = false;
    this.error = '';
    this.connected = false;
    this.archived = false;
  }

  onBackPress(): boolean {
    if (this.drawerOpen) {
      this.drawerOpen = false;
      return true;
    }
    if (this.toolsOpen) {
      this.toolsOpen = false;
      return true;
    }
    if (this.loginOpen) {
      this.loginOpen = false;
      return true;
    }
    if (this.direct && !this.target && !this.connected) {
      this.direct = false;
      this.code = '';
      this.input = '';
      this.error = '';
      return true;
    }
    if (this.page !== 'threads' && !this.chat) {
      this.page = 'threads';
      return true;
    }
    if (this.chat) {
      this.leaveChat();
      return true;
    }
    if (this.searching) {
      this.searching = false;
      this.search('');
      return true;
    }
    if (this.selecting || this.query || this.filter !== '全部') {
      this.resetList();
      return true;
    }
    if (this.connected && (this.selected || !this.allProjects || this.archived)) {
      this.archived = false;
      this.allProjects = true;
      this.selected = '';
      return true;
    }
    if (!this.connected && this.target) {
      if (!this.busy) {
        this.disconnect();
      }
      return true;
    }
    return false;
  }

  private async loadArchive(): Promise<void> {
    if (!this.sync?.isReady()) {
      return;
    }
    const id = ++this.archiveRequest;
    this.loadingArchive = true;
    try {
      const result = await this.sync.call('orchestration.getArchivedShellSnapshot', {});
      if (id === this.archiveRequest) {
        this.archive = result.threads ?? [];
      }
    } catch {
      if (id === this.archiveRequest) {
        this.error = '无法加载归档，请刷新重试。';
      }
    } finally {
      if (id === this.archiveRequest) {
        this.loadingArchive = false;
      }
    }
  }

  private resetList(): void {
    this.searching = false;
    clearTimeout(this.searchTimer);
    this.query = '';
    this.matches = [];
    this.filter = '全部';
    this.selecting = false;
    this.checked = [];
  }

  private search(value: string): void {
    clearTimeout(this.searchTimer);
    this.query = value;
    this.matches = [];
    const query = value.trim();
    if (query.length < 2) {
      return;
    }
    this.searchTimer = setTimeout(async () => {
      const stream = this.sync;
      if (!stream) {
        return;
      }
      try {
        const result = await stream.call('orchestration.searchThreads', { query });
        if (stream === this.sync && value === this.query) {
          this.matches = result.matches ?? [];
        }
      } catch {
        if (stream === this.sync && value === this.query) {
          this.error = '正文搜索不可用，已按标题和分组筛选。';
        }
      }
    }, 350);
  }

  private unread(t: Thread): boolean {
    const result = (t.latestRunQuiet ? t.lastResultAt : null) ?? t.latestRunCompletedAt;
    return !!(t.lastVisitedAt && Date.parse(t.lastVisitedAt) === 0) ||
      (!!result && (!t.lastVisitedAt || Date.parse(result) > Date.parse(t.lastVisitedAt)));
  }

  private snoozed(t: Thread): boolean {
    return !!t.snoozedUntil && Date.parse(t.snoozedUntil) > Date.now();
  }

  private timeLabel(date: string): string {
    const minutes = Math.max(0, Math.floor((Date.now() - Date.parse(date)) / 60000));
    if (minutes < 1) return t('刚刚', 'now');
    if (minutes < 60) return minutes + t(' 分钟', 'm');
    if (minutes < 1440) return Math.floor(minutes / 60) + t(' 小时', 'h');
    if (minutes < 10080) return Math.floor(minutes / 1440) + t(' 天', 'd');
    const stamp = new Date(date);
    return (stamp.getMonth() + 1) + '/' + stamp.getDate();
  }

  private threadFilter(): (thread: Thread) => boolean {
    const query = this.query.trim().toLowerCase();
    const hits = new Set(this.matches.map((m: Match) => m.threadId));
    return (t: Thread) => (this.allProjects || t.projectId === this.selected) &&
      (!query || t.title.toLowerCase().includes(query) || t.group?.name.toLowerCase().includes(query) || hits.has(t.id)) &&
      (this.archived || (this.filter === '稍后' ? this.snoozed(t) :
        (!!query || !this.snoozed(t)) && (this.filter !== '未读' || this.unread(t)) &&
          (this.filter !== '置顶' || !!t.pinnedAt) && (this.filter !== '待处理' || t.status === 'waiting') &&
          (this.filter !== '运行中' || running(t))));
  }

  private threads(): (Thread | number)[] {
    const regular: Thread[] = [];
    const working: Thread[] = [];
    const include = this.threadFilter();
    const groupRunning = !this.archived && !this.query.trim() && this.filter === '全部';
    for (const thread of this.archived ? this.archive : this.shell.threads) {
      if (!include(thread)) continue;
      if (groupRunning && running(thread) && !thread.pinnedAt && !thread.group &&
        !thread.pendingRuntimeRequest && !thread.pendingGuestMessageCount && thread.settledOverride !== 'settled') {
        working.push(thread);
      } else {
        regular.push(thread);
      }
    }
    regular.sort((a: Thread, b: Thread) => Number(!!b.pinnedAt) - Number(!!a.pinnedAt) ||
      b.updatedAt.localeCompare(a.updatedAt));
    if (!working.length) return regular;
    const visible = this.workingExpanded ? working.sort((a: Thread, b: Thread) => sentAt(b).localeCompare(sentAt(a))) :
      working.filter((thread: Thread) => thread.id === this.chat?.id);
    return [...regular, working.length, ...visible];
  }

  private groups(): Group[] {
    const byId = new Map<string, Group>();
    this.shell.threads.forEach((t: Thread) => {
      if (t.group) {
        byId.set(t.group.id, t.group);
      }
    });
    return Array.from(byId.values());
  }

  private manageItems(threads: Thread[], project?: Project, reminder: boolean = false): void {
    if (!this.sync || this.busy || !this.client?.canOperate || (this.selecting && !threads.length && !project)) {
      return;
    }
    this.items = threads;
    this.reminderOpen = reminder;
    this.editProject = project;
    this.managing = true;
  }

  private openThread(thread: Thread): void {
    if (this.selecting) {
      this.checked = this.checked.includes(thread.id) ? this.checked.filter((id: string) => id !== thread.id) :
        this.checked.concat(thread.id);
      return;
    }
    if (this.chat?.id === thread.id) {
      return;
    }
    this.parents = [];
    const project = this.shell.projects.find((p: Project) => p.id === thread.projectId);
    this.chat = { id: thread.id, title: thread.title, catalogProjectId: thread.projectId, readOnly: this.archived || !this.client?.canOperate,
      root: project?.workspaceRoot ?? '', worktreePath: thread.worktreePath };
    if (!this.chat.readOnly) {
      this.sync?.call('orchestration.dispatchCommand', { commandId: util.generateRandomUUID(),
        type: 'thread.visit', threadId: thread.id, opened: true, visitedAt: new Date().toISOString() })
        .catch(() => {});
    }
  }

  @Builder
  toolsPanel() {
    if (!this.streamReady) {
      Column() {
        if (this.recovery || this.error) {
          Notice({ message: this.recovery || this.error, tone: this.blocked ? 'danger' : 'warning',
            actionLabel: this.blocked ? t('重新授权', 'Authorize') : t('立即重试', 'Retry now'),
            onAction: () => { this.toolsOpen = false; this.retryNow(); } })
        } else {
          CenteredLoading()
        }
      }.width('100%').height('100%').padding(20).backgroundColor(bg)
    } else if (this.automationPanel && this.sync) {
      Automation({ stream: this.sync, projects: this.shell.projects, threads: this.shell.threads,
        canOperate: !!this.client?.canOperate, selectedProject: this.allProjects ? '' : this.selected })
    } else if (this.sync && this.client) {
      Admin({ stream: this.sync, client: this.client, projects: this.shell.projects,
        selectedProject: this.allProjects ? '' : this.selected })
    }
  }

  @Builder
  management() {
    if (this.sync) {
      Management({ stream: this.sync, threads: this.items, project: this.editProject,
        reminder: this.reminderOpen,
        groups: this.groups(), archived: this.archived, access: !!this.client?.canManage,
        defaultModel: this.shell.threads.slice().sort((a: Thread, b: Thread) =>
          b.updatedAt.localeCompare(a.updatedAt))[0]?.modelSelection,
        done: (action: string) => {
          this.managing = false;
          if (this.archived) {
            this.loadArchive();
          }
          if (this.items.some((t: Thread) => t.id === this.chat?.id) &&
            ['delete', 'archive', 'unarchive', 'handoff'].includes(action)) {
            this.leaveChat();
          }
          this.checked = [];
          this.selecting = false;
        } })
    }
  }

  private leaveChat(): void {
    this.chat = this.parents.pop();
  }

  private openChild(id: string, title: string): void {
    const parent = this.chat;
    if (!parent || id === parent.id || this.parents.some((p: Conversation) => p.id === id)) {
      return;
    }
    const thread = this.shell.threads.find((t: Thread) => t.id === id);
    const project = this.shell.projects.find((p: Project) => p.id === thread?.projectId);
    this.parents.push(parent);
    this.chat = { id, title: thread?.title ?? title, catalogProjectId: thread?.projectId ?? parent.catalogProjectId, root: project?.workspaceRoot ?? parent.root,
      worktreePath: thread?.worktreePath, readOnly: parent.readOnly || this.shell.archivedThreads.some((t: Thread) => t.id === id) };
  }

  private createChat(): void {
    if (!this.selected) {
      this.choosingProject = true;
      return;
    }
    const project = this.shell.projects.find((p: Project) => p.id === this.selected);
    const model = project?.defaultModelSelection ?? this.shell.threads.filter((t: Thread) => t.projectId === this.selected)
      .sort((a: Thread, b: Thread) => b.updatedAt.localeCompare(a.updatedAt))[0]?.modelSelection;
    if (!model) {
      this.error = '请先在电脑端为项目设置默认模型。';
      return;
    }
    this.error = '';
    this.parents = [];
    this.chat = { id: util.generateRandomUUID(), title: '新会话', readOnly: false,
      projectId: this.selected, catalogProjectId: this.selected, model, root: project?.workspaceRoot ?? '' };
  }

  @Builder
  cloudLogin() {
    ConnectPanel({ close: () => { this.loginOpen = false; },
      choose: (client: T3Client, computer: Computer, snapshot: Shell) => this.selectCloud(client, computer, snapshot) })
  }

  @Builder
  pairing() {
    Scroll() {
      Column({ space: 16 }) {
        Row() {
          Icon({ src: $r('app.media.ui_back'), label: t('返回', 'Back'), tap: () => { this.onBackPress(); } })
          Text(t('添加环境', 'Add environment')).fontSize(22).fontWeight(FontWeight.Bold).fontColor(ink).layoutWeight(1)
          Button(t('设置', 'Settings')).fontSize(14).fontColor(accent).backgroundColor(surfaceAlt).height(34)
            .onClick(() => { this.page = 'settings'; })
        }.width('100%')
        if (this.target) {
          Text(t('确认连接这台电脑', 'Confirm this computer')).fontSize(20).fontColor(ink)
          Text(this.target).fontColor(accent).fontSize(18).wordBreak(WordBreak.BREAK_ALL)
          Text(this.target.startsWith('http:') ?
            'HTTP 连接未加密，仅在可信网络中继续。' : '请确认这是你信任的服务器。')
            .fontColor(muted).fontSize(15)
          Row({ space: 10 }) {
            Toggle({ type: ToggleType.Switch, isOn: this.readOnly })
              .selectedColor(accent).onChange((value: boolean) => { this.readOnly = value; })
            Text(this.readOnly ? '只读模式已开启' : '只读模式已关闭，可发送消息和停止生成').fontSize(14).layoutWeight(1)
          }
          Row({ space: 10 }) {
            Toggle({ type: ToggleType.Switch, isOn: this.files }).selectedColor(accent)
              .onChange((value: boolean) => { this.files = value; })
            Text('读取项目文件和 Git Diff').fontSize(14).layoutWeight(1)
          }
          if (!this.readOnly) {
            Row({ space: 10 }) {
              Toggle({ type: ToggleType.Switch, isOn: this.terminal }).selectedColor(accent)
                .onChange((value: boolean) => { this.terminal = value; })
              Text('允许在电脑上执行终端命令').fontSize(14).layoutWeight(1)
            }
          }
          Row({ space: 10 }) {
            Toggle({ type: ToggleType.Switch, isOn: this.connectTunnel }).selectedColor(accent)
              .onChange((value: boolean) => { this.connectTunnel = value; })
            Text('读取 T3 Connect 隧道状态').fontSize(14).layoutWeight(1)
          }
          if (!this.readOnly) {
            Row({ space: 10 }) {
              Toggle({ type: ToggleType.Switch, isOn: this.gitWrite }).selectedColor(accent)
                .onChange((value: boolean) => { this.gitWrite = value; })
              Text(t('Git 写入、克隆和推送', 'Git writes, clone and push')).fontSize(14).layoutWeight(1)
            }
            Row({ space: 10 }) {
              Toggle({ type: ToggleType.Switch, isOn: this.adminWrite }).selectedColor(accent)
                .onChange((value: boolean) => { this.adminWrite = value; })
              Text(t('管理账号、设置、诊断和服务器更新', 'Accounts, settings, diagnostics and updates')).fontSize(14).layoutWeight(1)
            }
            Row({ space: 10 }) {
              Toggle({ type: ToggleType.Switch, isOn: this.manage }).selectedColor(accent)
                .onChange((value: boolean) => { this.manage = value; })
              Text('管理设备，可批准或撤销访问').fontSize(14).layoutWeight(1)
            }
          }
          Text('配对后安全保存会话，下次启动自动连接。').fontSize(13).fontColor(muted)
          Button(t('确认配对', 'Pair')).width('100%').backgroundColor(accent).fontColor(Color.White).onClick(() => this.load())
          Button(t('换一个链接', 'Use another link')).width('100%').backgroundColor(ink).fontColor(surface).onClick(() => this.disconnect())
        } else {
          Column({ space: 14 }) {
            Image($r('app.media.ui_scan')).width(64).height(64)
            Text(t('点按扫描', 'Tap to scan')).fontSize(14).fontColor(ink)
            Text(t('在电脑上打开“共享与访问”，或运行 t3 pair。', 'On desktop, open Sharing & access or run t3 pair.'))
              .textAlign(TextAlign.Center).fontSize(14).lineHeight(20).fontColor(ink).opacity(0.74)
          }.width('100%').height(250).justifyContent(FlexAlign.Center).padding(20).borderRadius(26)
          .radialGradient({ center: ['50%', '50%'], radius: 190,
            colors: [[$r('app.color.scanCenter'), 0], [$r('app.color.scanEdge'), 1]] })
          .onClick(() => this.scan()).accessibilityText(t('扫描配对二维码', 'Scan QR code'))
          Text(t('或输入地址和配对码', 'Or enter the address and code')).fontSize(14).fontColor(muted)
            .margin({ left: 16, top: 8 })
          Column() {
            Row() {
              Text(t('地址', 'Address')).width(70).fontColor(muted).fontSize(16)
              TextInput({ placeholder: '192.168.1.100:3773', text: this.input }).layoutWeight(1)
                .type(this.input.includes('token=') ? InputType.Password : InputType.Normal)
                .showPasswordIcon(false).height(48).padding(0).backgroundColor(Color.Transparent).fontColor(ink)
                .onChange((v: string) => { this.input = v; })
            }
            Divider().color(track)
            Row() {
              Text(t('配对码', 'Code')).width(70).fontColor(muted).fontSize(16)
              TextInput({ placeholder: t('配对码', 'Pairing code'), text: this.code }).layoutWeight(1)
                .type(InputType.Password).height(48).padding(0).backgroundColor(Color.Transparent).fontColor(ink)
                .onChange((v: string) => { this.code = v; })
                .onSubmit(() => { if (this.input.trim()) this.useAddress(); })
            }
          }.width('100%').padding({ left: 16, right: 16 }).backgroundColor(surfaceAlt).borderRadius(26)
          Button(t('连接', 'Connect')).enabled(!!this.input.trim()).height(48)
            .width('100%').backgroundColor(ink).fontColor(surface).onClick(() => this.useAddress())
          Text(t('也可以在地址栏粘贴完整配对链接。', 'You can also paste a pairing link in Address.'))
            .fontSize(13).fontColor(muted).margin({ left: 16 })
          if (this.hosts.length) {
            Text(t('已保存的电脑', 'Saved computers')).fontSize(14).fontColor(muted).margin({ left: 16, top: 8 })
          }
          ForEach(this.hosts, (host: Host) => {
            Row({ space: 8 }) {
              Column({ space: 4 }) {
                Text(host.name).fontWeight(FontWeight.Medium).fontColor(ink)
                Text(host.origin).fontSize(13).fontColor(muted).wordBreak(WordBreak.BREAK_ALL)
              }.layoutWeight(1).alignItems(HorizontalAlign.Start).onClick(() => this.choose(host))
              Button('移除').fontSize(14).fontColor(danger).backgroundColor(dangerSoft)
                .onClick(() => this.getUIContext().showAlertDialog({
                  title: '移除本机保存的连接？', message: host.origin + '，再次连接需要重新配对。',
                  primaryButton: { value: '取消', action: () => {} },
                  secondaryButton: { value: '移除', action: () => this.removeHost(host) }
                }))
            }.width('100%').padding(12).borderRadius(18).backgroundColor(surfaceAlt)
          }, (host: Host) => host.id)
        }
      }.width('100%').alignItems(HorizontalAlign.Start).enabled(!this.busy)
    }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
  }

  @Builder
  projects() {
    if (!this.busy && !this.error && this.shell.projects.length === 0) {
      EmptyState({ title: t('这台电脑还没有项目', 'No projects on this computer yet'),
        detail: t('在电脑端添加项目后，就可以在手机上开始会话。', 'Add a project on your computer to start threads from your phone.') })
    }
    List({ space: 10 }) {
      ForEach(this.shell.projects.slice().sort((a: Project, b: Project) => Number(!!b.pinnedAt) - Number(!!a.pinnedAt)), (project: Project) => {
        ListItem() {
          Column({ space: 6 }) {
            Row() {
              Text((project.pinnedAt ? t('置顶 · ', 'Pinned · ') : '') + project.title + (project.archivedAt ? t(' · 已归档', ' · Archived') : ''))
                .fontSize(18).fontWeight(FontWeight.Medium).fontColor(ink).layoutWeight(1)
              if (this.client?.canOperate) {
                Button('•••').fontColor(muted).backgroundColor(Color.Transparent).width(42).height(36).padding(0)
                  .accessibilityText('管理项目').onClick(() => this.manageItems([], project))
              }
            }.width('100%')
            Text(project.workspaceRoot).fontSize(13).fontColor(muted).maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }.width('100%').padding(16).alignItems(HorizontalAlign.Start)
          .backgroundColor(surfaceAlt).borderRadius(18)
        }.onClick(() => {
          this.resetList();
          this.selected = project.id;
          this.allProjects = false;
          this.archived = false;
        })
      }, (project: Project) => JSON.stringify([project.id, project.title, project.workspaceRoot, project.archivedAt, project.pinnedAt]))
    }.layoutWeight(1).width('100%').scrollBar(BarState.Off)
  }

  private filterLabel(name: string): string {
    const labels: Record<string, string> = { '全部': 'All', '未读': 'Unread', '稍后': 'Later',
      '置顶': 'Pinned', '待处理': 'Waiting', '运行中': 'Running' };
    return t(name, labels[name] ?? name);
  }

  @Builder
  filterMenu() {
    Menu() {
      if (!this.archived) {
        ForEach(['全部', '未读', '运行中', '待处理', '置顶', '稍后'], (name: string) => {
          MenuItem({ content: this.filterLabel(name),
            labelInfo: this.filter === name ? '✓' : '' })
            .contentFontColor(this.filter === name ? optionInk : ink).labelFontColor(optionInk)
            .onClick(() => { this.filter = name; })
        })
      }
      if (this.client?.canOperate) {
        MenuItem({ content: t('多选', 'Select') }).onClick(() => { this.selecting = true; this.checked = []; })
      }
      MenuItem({ content: t('归档', 'Archived') }).onClick(() => this.showList('archive'))
    }
  }

  private sidebarTitle(): string {
    if (this.page === 'settings') return t('设置', 'Settings');
    if (this.page === 'usage') return t('用量', 'Usage');
    if (!this.allProjects && !this.selected) return t('项目', 'Projects');
    return this.allProjects ? (this.archived ? t('已归档', 'Archived') : this.filter !== '全部' ?
      this.filterLabel(this.filter) : t('会话', 'Threads')) :
      this.shell.projects.find((p: Project) => p.id === this.selected)?.title ?? '';
  }

  @Builder
  sidebarHeader() {
    Row({ space: 4 }) {
      if (this.page === 'threads' && this.searching && !this.selecting) {
        Icon({ src: $r('app.media.ui_back'), label: t('关闭搜索', 'Close search'), tap: () => {
          this.searching = false;
          this.search('');
        } })
        Search({ value: this.query, placeholder: t('搜索会话', 'Search threads') }).maxLength(200).height(40)
          .id('search').layoutWeight(1).backgroundColor(surfaceAlt).defaultFocus(true)
          .onChange((value: string) => this.search(value))
      } else {
        this.menuButton()
        Text(this.sidebarTitle())
          .fontSize(22).fontWeight(FontWeight.Bold).fontColor(ink).maxLines(1).layoutWeight(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.page === 'threads' && (this.allProjects || this.selected) && !this.selecting) {
          Icon({ src: $r('app.media.ui_search'), label: t('搜索', 'Search'), tap: () => { this.searching = true; } })
        }
      }
      if (this.page === 'threads' && this.selecting) {
        Button(this.checked.length ? t('清空', 'Clear') : t('全选', 'All')).height(34).fontSize(14)
          .fontColor(accent).backgroundColor(surfaceAlt).onClick(() => {
            const ids: string[] = [];
            if (!this.checked.length) {
              for (const row of this.threads()) {
                if (typeof row !== 'number') ids.push(row.id);
              }
            }
            this.checked = ids;
          })
        Button(t('管理 ', 'Manage ') + this.checked.length).height(34).fontSize(14).enabled(!!this.checked.length)
          .onClick(() => this.manageItems((this.archived ? this.archive : this.shell.threads)
            .filter((v: Thread) => this.checked.includes(v.id))))
        Button(t('取消', 'Cancel')).height(34).fontSize(14).fontColor(accent).backgroundColor(surfaceAlt)
          .onClick(() => { this.selecting = false; this.checked = []; })
      } else if (this.page === 'threads' && !this.allProjects && !this.selected) {
        if (this.client?.canOperate) {
          Button(t('添加项目', 'Add project')).fontSize(14).height(36).backgroundColor(surfaceAlt).fontColor(accent)
            .onClick(() => this.manageItems([]))
        }
      } else if (this.page === 'threads') {
        Button({ type: ButtonType.Circle }) {
          Image($r('app.media.ui_filter')).width(24).height(24)
        }.width(42).height(42).padding(0).backgroundColor(this.filter === '全部' ? Color.Transparent : accentSoft)
          .accessibilityText(t('筛选', 'Filter')).bindMenu(this.filterMenu(), menuOptions)
      }
    }.width('100%').height(42)
  }

  private async quickAction(thread: Thread, action: string): Promise<void> {
    const stream = this.sync;
    if (!stream || !this.client?.canOperate || this.selecting || this.quickBusy) return;
    this.quickBusy = true;
    try {
      this.sessionList.closeAllSwipeActions();
      if (action === 'snooze') {
        this.manageItems([thread], undefined, true);
        return;
      }
      await stream.call('orchestration.dispatchCommand', { type: 'thread.' + action,
        commandId: util.generateRandomUUID(), threadId: thread.id,
        reason: action === 'unsnooze' ? 'user' : undefined,
        visitedAt: action === 'visit' ? new Date().toISOString() : undefined });
    } catch (err) {
      if (this.sync === stream) this.error = (err as Error).message;
    } finally {
      this.quickBusy = false;
    }
  }

  @Builder
  swipeStart(thread: Thread) {
    Button(thread.pinnedAt ? t('取消置顶', 'Unpin') : t('置顶', 'Pin')).height(40).fontSize(14)
      .backgroundColor(accentSoft).fontColor(accent).margin({ right: 8 })
      .onClick(() => this.quickAction(thread, thread.pinnedAt ? 'unpin' : 'pin'))
  }

  @Builder
  swipeEnd(thread: Thread) {
    Row({ space: 6 }) {
      if (this.unread(thread) || thread.latestRunCompletedAt || thread.lastResultAt) {
        Button(this.unread(thread) ? t('已读', 'Read') : t('未读', 'Unread')).height(40).fontSize(14)
          .backgroundColor(surfaceAlt).fontColor(ink)
          .onClick(() => this.quickAction(thread, this.unread(thread) ? 'visit' : 'mark-unread'))
      }
      Button(this.snoozed(thread) ? t('取消提醒', 'Unsnooze') : t('稍后', 'Snooze')).height(40).fontSize(14)
        .backgroundColor(accentSoft).fontColor(accent)
        .onClick(() => this.quickAction(thread, this.snoozed(thread) ? 'unsnooze' : 'snooze'))
    }.padding({ left: 8 })
  }

  private threadKey(t: Thread): string {
    return JSON.stringify([t.id, t.title, t.updatedAt, t.status, t.group, t.pinnedAt, t.snoozedUntil,
        t.lastVisitedAt, t.latestRunCompletedAt, t.lastResultAt, t.latestRunQuiet, t.modelSelection?.instanceId, t.handoff?.state, this.archived, this.allProjects, this.chat?.id === t.id, this.listStyle,
        this.lang, this.selecting, this.client?.canOperate, this.matches.find((m: Match) => m.threadId === t.id)?.snippet]);
  }

  @Builder
  threadRow(thread: Thread) {
    ListItem() {
      Row({ space: 6 }) {
        if (this.selecting) {
          Text(this.checked.includes(thread.id) ? '●' : '○').fontSize(22).fontColor(accent)
        }
        Column({ space: 7 }) {
          Row({ space: 9 }) {
            Text((this.shell.projects.find((p: Project) => p.id === thread.projectId)?.title || '·')
              .slice(0, 1).toUpperCase()).fontSize(13).fontWeight(FontWeight.Bold).fontColor(ink)
              .width(23).height(23).textAlign(TextAlign.Center).backgroundColor(track).borderRadius(7)
            if (this.unread(thread)) {
              Column().width(8).height(8).borderRadius(4).backgroundColor(accent).margin({ top: 7 }).accessibilityText(t('未读', 'Unread'))
            }
            Text((thread.pinnedAt ? t('置顶 · ', 'Pinned · ') : '') + thread.title)
              .fontColor(ink).fontWeight(this.unread(thread) ? FontWeight.Bold : FontWeight.Medium)
              .fontSize(this.listStyle === 'compact' ? 15 : 16).layoutWeight(1)
              .maxLines(this.listStyle === 'compact' ? 1 : 2).textOverflow({ overflow: TextOverflow.Ellipsis })
            if (this.listStyle === 'compact' && ['running', 'waiting', 'failed', 'queued'].includes(thread.status)) {
              Text(statusText(thread.status)).fontSize(12).fontColor(thread.status === 'failed' ? danger : accent)
            }
            Text(this.timeLabel(thread.updatedAt)).fontSize(12).fontColor(muted)
          }.width('100%').alignItems(VerticalAlign.Top)
          if (this.query && this.matches.some((m: Match) => m.threadId === thread.id)) {
            Text(this.matches.find((m: Match) => m.threadId === thread.id)?.snippet ?? '')
              .fontColor(muted).fontSize(13).maxLines(2)
          }
          if (this.listStyle !== 'compact') {
            Row({ space: 6 }) {
              Text([this.allProjects ? this.shell.projects.find((p: Project) => p.id === thread.projectId)?.title :
                this.current?.name || this.target, thread.group?.name].filter((v?: string) => !!v).join(' · '))
                .fontSize(12).fontColor(muted).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              if (this.snoozed(thread)) {
                Text(t('提醒 · ', 'Reminder · ') + new Date(thread.snoozedUntil!).toLocaleString()).fontSize(12).fontColor(muted)
              } else if (thread.status !== 'idle') {
                Text(statusText(thread.status)).fontSize(12).fontColor(thread.status === 'failed' ? danger : accent)
              }
              Text(thread.modelSelection?.instanceId || '').fontSize(12).fontColor(muted).maxLines(1)
                .constraintSize({ maxWidth: '32%' }).textOverflow({ overflow: TextOverflow.Ellipsis })
            }.width('100%')
            if (thread.handoff) {
              Text(t('交接 · ', 'Handoff · ') + thread.handoff.label + ' · ' + thread.handoff.state).fontSize(13).fontColor(accent)
            }
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%').padding({ left: 12, right: 12, top: this.listStyle === 'compact' ? 9 : 13, bottom: this.listStyle === 'compact' ? 9 : 13 })
      .backgroundColor(this.chat?.id === thread.id ? selected : surfaceAlt).borderRadius(18)
    }.enabled(!this.busy || !!this.sync?.isReady()).onClick(() => this.openThread(thread))
    .swipeAction(this.archived || this.selecting || !this.client?.canOperate ? {} : {
      start: this.swipeStart.bind(this, thread), end: this.swipeEnd.bind(this, thread),
      edgeEffect: SwipeEdgeEffect.None
    })
    .gesture(LongPressGesture().onAction(() => {
      if (this.client?.canOperate && !this.selecting) this.manageItems([thread]);
    }))
  }

  @Builder
  sessions() {
    if (!(this.archived ? this.archive : this.shell.threads).some(this.threadFilter())) {
      EmptyState({
        title: this.query ? t('没有匹配的会话', 'No matching threads') : this.archived ?
          t('暂无已归档的会话', 'No archived threads') : t('暂无会话', 'No threads yet'),
        detail: this.query ? t('换个关键词试试。', 'Try a different keyword.') :
          t('点击右下角的按钮开始一个新会话。', 'Tap the compose button to start a new thread.') })
      if (this.query) {
        Blank()
      }
    }
    List({ scroller: this.sessionList, space: this.listStyle === 'compact' ? 4 : 8 }) {
      ForEach(this.threads(), (item: Thread | number) => {
        if (typeof item === 'number') {
          ListItem() {
            Row({ space: 8 }) {
              Text(t('运行中', 'Running')).fontSize(14).fontWeight(FontWeight.Medium).fontColor(muted).layoutWeight(1)
              Text(String(item)).fontSize(14).fontColor(muted)
              Image($r('app.media.ui_back')).width(14).height(14).opacity(0.55)
                .rotate({ angle: this.workingExpanded ? -90 : 180 })
            }.width('100%').height(44).padding({ left: 12, right: 12 })
          }.onClick(() => {
            this.workingExpanded = !this.workingExpanded;
            savePreference(this.getUIContext().getHostContext() as common.UIAbilityContext,
              'workingExpanded', String(this.workingExpanded));
          })
        } else {
          this.threadRow(item)
        }
      }, (item: Thread | number) => typeof item === 'number' ? 'working-' + item : this.threadKey(item))
    }.layoutWeight(1).width('100%').scrollBar(BarState.Off)
  }

  @Builder
  projectSheet() {
    Column({ space: 14 }) {
      Text(t('选择新会话的项目', 'Choose a project')).fontSize(21).fontWeight(FontWeight.Bold).fontColor(ink)
        .width('100%').padding({ right: 44 })
      List({ space: 8 }) {
        ForEach(this.shell.projects, (p: Project) => {
          ListItem() {
            Row({ space: 10 }) {
              Column({ space: 3 }) {
                Text(p.title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(ink).maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(p.workspaceRoot).fontSize(12).fontColor(muted).maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }.alignItems(HorizontalAlign.Start).layoutWeight(1)
              Text('›').fontSize(20).fontColor(muted)
            }.width('100%').padding(14).borderRadius(16).backgroundColor(surfaceAlt)
          }.onClick(() => {
            this.choosingProject = false;
            this.page = 'threads';
            this.allProjects = false;
            this.archived = false;
            this.selected = p.id;
            this.createChat();
          })
        }, (p: Project) => p.id)
      }.layoutWeight(1).scrollBar(BarState.Off)
    }.width('100%').height('100%').padding({ left: 20, right: 20, top: 18, bottom: 16 })
    .alignItems(HorizontalAlign.Start).backgroundColor(bg)
  }

  private activeTab(): string {
    return !this.selected && !this.allProjects ? 'projects' : this.archived ? 'archive' : 'threads';
  }

  @Builder
  tab(key: string, label: string, action: () => void) {
    Button(label).fontSize(15).fontWeight(this.activeTab() === key ? FontWeight.Bold : FontWeight.Medium)
      .layoutWeight(1).padding(0).height(46).fontColor(this.activeTab() === key ? accent : ink)
      .backgroundColor(this.activeTab() === key ? accentSoft : Color.Transparent).onClick(() => { this.resetList(); action(); })
  }

  @Builder
  navigation() {
    Row({ space: 12 }) {
      Row() {
        this.navIcon('threads', $r('app.media.ui_threads'), t('会话', 'Threads'))
        this.navIcon('usage', $r('app.media.ui_usage'), t('用量', 'Usage'))
        this.navIcon('settings', $r('app.media.ui_gear'), t('设置', 'Settings'))
      }.layoutWeight(1).height(56).padding(4).borderRadius(this.navStyle === 'oneui' ? 30 : 12)
      .backgroundColor(surface).shadow({ radius: 10, color: '#20000000', offsetY: 2 })
      if (this.client?.canOperate) {
        Button({ type: ButtonType.Normal }) {
          Image($r('app.media.ui_compose')).width(24).height(24)
        }.width(56).height(56).padding(0).borderRadius(this.navStyle === 'oneui' ? 28 : 16).backgroundColor(accent)
          .accessibilityText(t('新建会话', 'New thread')).enabled(!this.busy && !!this.shell.projects.length)
          .shadow({ radius: 8, color: '#23000000', offsetY: 2 }).onClick(() => this.createChat())
          .bindSheet($$this.choosingProject, this.projectSheet(), { height: SheetSize.MEDIUM, showClose: true })
      }
    }.width('100%')
  }

  @Builder
  navIcon(key: string, icon: Resource, label: string) {
    Button({ type: ButtonType.Normal }) {
      Image(icon).width(23).height(23)
    }.layoutWeight(1).height(48).borderRadius(24).padding(0)
      .backgroundColor(this.page === key ? track : Color.Transparent)
      .accessibilityText(label).onClick(() => {
        this.page = key;
        if (key === 'threads') this.showList('threads');
      })
  }

  private showList(which: string): void {
    this.page = 'threads';
    this.resetList();
    this.selected = '';
    this.allProjects = which !== 'projects';
    this.archived = which === 'archive';
    if (this.archived) this.loadArchive();
  }

  @Builder
  drawerRow(label: string, icon: Resource, active: boolean, destructive: boolean, action: () => void) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 14 }) {
        Image(icon).width(21).height(21).opacity(active ? 1 : 0.78)
        Text(label).fontSize(16).fontWeight(active ? FontWeight.Bold : FontWeight.Medium)
          .fontColor(destructive ? danger : active ? accent : ink).layoutWeight(1)
      }.width('100%')
    }.width('100%').height(48).padding({ left: 16, right: 12 }).borderRadius(16)
    .backgroundColor(active ? accentSoft : Color.Transparent).accessibilityText(label)
    .enabled(!destructive || !this.busy)
    .onClick(() => {
      this.drawerOpen = false;
      action();
    })
  }

  private openTools(automation: boolean): void {
    this.automationPanel = automation;
    this.toolsOpen = true;
  }

  @Builder
  drawerSection(label: string) {
    Text(label).fontSize(13).fontWeight(FontWeight.Medium).fontColor(muted)
      .width('100%').padding({ left: 16, top: 20, bottom: 6 })
  }

  @Builder
  drawer() {
    Column() {
      Row({ space: 6 }) {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 12 }) {
            Row() {
              Image($r('app.media.ui_computer')).width(23).height(23)
            }.width(44).height(44).borderRadius(15).backgroundColor(accentSoft).justifyContent(FlexAlign.Center)
            Column({ space: 4 }) {
              Text(this.current?.name || this.target || t('服务器', 'Server')).fontSize(16)
                .fontWeight(FontWeight.Bold).fontColor(ink).maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Row({ space: 6 }) {
                Column().width(7).height(7).borderRadius(4).backgroundColor(this.offline ? muted : success)
                Text(this.blocked ? t('需处理', 'Action required') : this.offline ? t('已离线', 'Offline') :
                  this.streamReady ? t('已连接', 'Connected') : t('同步中', 'Syncing')).fontSize(12).fontColor(muted)
              }
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
            Text('›').fontSize(21).fontColor(muted)
          }.width('100%')
        }.layoutWeight(1).padding(0).height(48).borderRadius(14).backgroundColor(Color.Transparent)
        .onClick(() => { this.drawerOpen = false; this.settings = true; })
        RefreshButton({ loading: this.busy || this.loadingArchive, tap: () => { this.load(); } })
      }.width('100%').padding({ left: 8, top: 10, bottom: 18 })
      Divider().color(track)
      Scroll() {
        Column({ space: 3 }) {
          this.drawerSection(t('工作区', 'Workspace'))
          this.drawerRow(t('全部会话', 'All threads'), $r('app.media.ui_threads'),
            this.page === 'threads' && this.allProjects && !this.archived, false, () => { this.showList('threads'); })
          this.drawerRow(t('项目', 'Projects'), $r('app.media.ui_folder'),
            this.page === 'threads' && !this.allProjects && !this.archived, false, () => { this.showList('projects'); })
          this.drawerRow(t('已归档', 'Archived'), $r('app.media.ui_archive'),
            this.page === 'threads' && this.archived, false, () => { this.showList('archive'); })
          this.drawerSection(t('工具与偏好', 'Tools & preferences'))
          this.drawerRow(t('工具', 'Tools'), $r('app.media.ui_tool'), false, false, () => this.openTools(false))
          this.drawerRow(t('自动化', 'Automation'), $r('app.media.ui_clock'), false, false, () => this.openTools(true))
          this.drawerRow(t('设置', 'Settings'), $r('app.media.ui_gear'), this.page === 'settings', false, () => { this.page = 'settings'; })
          Button({ type: ButtonType.Normal }) {
            Row({ space: 14 }) {
              Image($r('app.media.ui_bell')).width(21).height(21).opacity(0.78)
              Text(t('任务通知', 'Task notifications')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(ink).layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.alerts }).selectedColor(accent)
                .hitTestBehavior(HitTestMode.None)
            }.width('100%')
          }.width('100%').height(48).padding({ left: 16, right: 12 })
          .borderRadius(16).backgroundColor(Color.Transparent)
          .accessibilityText(this.alerts ? t('关闭通知', 'Disable notifications') : t('开启通知', 'Enable notifications'))
          .enabled(!this.changingAlerts).onClick(() => { this.toggleAlerts(); })
        }.width('100%').padding({ bottom: 12 })
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
      Divider().color(track).margin({ bottom: 8 })
      this.drawerRow(t('断开连接', 'Disconnect'), $r('app.media.ui_power'), false, true, () => {
        this.signOut();
      })
    }.width('84%').constraintSize({ maxWidth: 344 }).height('100%')
    .padding({ left: 14, right: 14, top: 14, bottom: 10 })
    .backgroundColor(surface).borderRadius({ topRight: 26, bottomRight: 26 })
    .expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.CUTOUT], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .shadow({ radius: 18, color: '#20000000', offsetX: 3 })
  }

  @Builder
  menuButton() {
    Button({ type: ButtonType.Circle }) {
      Image($r('app.media.ui_menu')).width(24).height(24)
    }.width(40).height(40).padding(0).backgroundColor(Color.Transparent)
      .accessibilityText(t('菜单', 'Menu')).onClick(() => { this.drawerOpen = true; })
  }

  private handleKey(event: KeyEvent): void {
    if (event.type !== KeyType.Down) {
      return;
    }
    if (event.keyCode === 2070) {
      if (this.drawerOpen) {
        this.drawerOpen = false;
      } else if (this.toolsOpen) {
        this.toolsOpen = false;
      } else if (this.chat) {
        this.leaveChat();
      }
      return;
    }
    const ctrl = event.getModifierKeyState ? event.getModifierKeyState(['ctrl']) : false;
    if (!ctrl) {
      return;
    }
    if (event.keyCode === 2030) {
      if (this.connected && this.client?.canOperate && !this.busy && this.shell.projects.length) {
        this.createChat();
      }
    } else if (event.keyCode === 2022) {
      if (this.connected) {
        this.page = 'threads';
        this.allProjects = !this.selected;
        this.searching = true;
        try {
          focusControl.requestFocus('search');
        } catch {
          // Focusing search is unavailable on this window version.
        }
      }
    } else if (event.keyCode === 2043) {
      this.page = 'settings';
    } else if (event.keyCode === 2001 && this.connected) {
      this.resetList();
      this.page = 'threads';
      this.selected = '';
      this.allProjects = false;
      this.archived = false;
    } else if (event.keyCode === 2002 && this.connected) {
      this.resetList();
      this.page = 'threads';
      this.allProjects = !this.selected;
      this.archived = false;
    } else if (event.keyCode === 2003 && this.connected) {
      this.resetList();
      this.page = 'threads';
      this.allProjects = !this.selected;
      this.archived = true;
      this.loadArchive();
    }
  }

  @Builder
  serverPanel() {
    if (this.client && this.current) {
      ServerPanel({ client: this.client, host: this.current,
        switchHost: () => this.signOut(), changeRoute: (route: string) => this.changeRoute(route) })
    }
  }

  @Builder
  sidebar() {
    Column({ space: 10 }) {
      if (this.recovery) {
        Notice({ message: this.recovery, tone: this.restored ? 'info' : this.blocked ? 'danger' : 'warning',
          actionLabel: this.restored ? '' : this.blocked ? t('重新授权', 'Authorize') : t('立即重试', 'Retry now'),
          onAction: () => this.retryNow() })
      } else if (this.error) {
        Notice({ message: this.error, tone: 'danger', actionLabel: t('重试', 'Retry'),
          onAction: () => { this.load(); } })
      }
      if (this.connected) {
        this.sidebarHeader()
        Column({ space: 10 }) {
          if (this.page === 'settings') {
            SettingsPanel({ theme: this.theme, navStyle: this.navStyle, listStyle: this.listStyle, lang: this.lang })
              .width('100%').layoutWeight(1)
          } else if (this.page === 'usage') {
            if (this.streamReady && this.sync && this.client) {
              Usage({ stream: this.sync, client: this.client!, reauth: () => {
                this.loginOpen = true;
                this.error = '';
              } })
            } else {
              CenteredLoading()
            }
          } else if (!this.selected && !this.allProjects) {
            if (this.busy && !this.shell.projects.length) {
              CenteredLoading()
            } else {
              this.projects()
            }
          } else if (this.archived ? !this.archive.length && (this.loadingArchive || (!this.streamReady && !this.error)) :
            this.busy && !this.shell.threads.length) {
            CenteredLoading()
          } else {
            this.sessions()
          }
        }.width('100%').layoutWeight(1).padding({ left: 4, right: 4 }).alignItems(HorizontalAlign.Start)
        Row() {
          this.navigation()
        }.width('100%').bindSheet($$this.toolsOpen, this.toolsPanel(), {
          height: '94%', showClose: true, keyboardAvoidMode: SheetKeyboardAvoidMode.RESIZE_ONLY
        })
      } else if (this.page === 'settings') {
        SettingsPanel({ theme: this.theme, navStyle: this.navStyle, listStyle: this.listStyle, lang: this.lang })
          .width('100%').layoutWeight(1)
      } else {
        Stack() {
          this.pairing()
          if (this.busy) {
            LoadingProgress().color(accent).width(32).height(32)
          }
        }.width('100%').layoutWeight(1)
      }
    }.height('100%').width(this.wide && this.connected ? 304 : '100%')
    .alignItems(HorizontalAlign.Start).bindSheet($$this.settings, this.serverPanel(), { height: SheetSize.LARGE, showClose: true })
  }

  build() {
    Stack() {
    if (this.restoringLogin) {
      Web({ src: signInPage, controller: this.relayController, incognitoMode: false })
        .width(1).height(1).opacity(0).enabled(false).focusable(false)
        .javaScriptAccess(true).domStorageAccess(true).fileAccess(false).mixedMode(MixedMode.None)
        .onLoadIntercept((event) => event.data.isMainFrame() &&
          !event.data.getRequestUrl().startsWith('https://accounts.t3.codes/'))
    }
    if (this.loginOpen) {
      Column() { this.cloudLogin() }.width('100%').height('100%')
    }
    if (!this.loginOpen) {
    if (!this.connected && !this.target && !this.direct && !this.error) {
      Stack() {
        Welcome({ saved: this.hosts.length > 0, login: () => { this.loginOpen = true; },
          direct: () => { this.direct = true; } })
          .enabled(!this.busy)
        if (this.busy) {
          LoadingProgress().width(32).height(32)
        }
      }.width('100%').height('100%')
    } else {
      Stack({ alignContent: Alignment.TopStart }) {
        Row({ space: 16 }) {
          if (!this.chat || this.wide) {
            this.sidebar()
          }
          if (this.chat && this.client) {
            Column() {
              ForEach([this.chat], (conversation: Conversation) => {
                Chat({ chat: conversation, client: this.client!, recovery: this.recovery, blocked: this.blocked,
                  restored: this.restored, retry: () => this.retryNow(), streamGeneration: this.streamGeneration, connection: () => this.sync,
                  back: () => this.leaveChat(),
                  openChild: (id: string, title: string) => this.openChild(id, title) })
              }, (conversation: Conversation) => conversation.id)
            }.layoutWeight(1).height('100%').padding({ bottom: 8 })
          } else if (this.wide && this.connected) {
            Column({ space: 12 }) {
              Text(t('选择会话', 'Select a thread')).fontSize(24).fontWeight(FontWeight.Bold).fontColor(ink)
              Text(t('从左侧打开项目或新建会话', 'Open a project or create a thread on the left')).fontColor(muted)
            }.layoutWeight(1).height('100%').justifyContent(FlexAlign.Center).backgroundColor(surface).borderRadius(22)
          }
        }.bindSheet($$this.managing, this.management(), { height: SheetSize.LARGE, showClose: true })
        .padding({ left: 16, right: 16, top: 14, bottom: this.connected ? 0 : 8 })
        .height('100%').width('100%').backgroundColor(bg)
        .expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.CUTOUT], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        .focusable(true).defaultFocus(true)
        .onKeyEvent((event: KeyEvent) => { this.handleKey(event); })
        .onAreaChange((oldArea: Area, area: Area) => {
          this.wide = Number(area.width) >= 720;
        })
        if (this.drawerOpen) {
          Column().width('100%').height('100%').backgroundColor('#66000000')
            .expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.CUTOUT], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
            .onClick(() => { this.drawerOpen = false; })
          this.drawer()
        }
      }.width('100%').height('100%')
    }
    }
    }.width('100%').height('100%')
  }
}
