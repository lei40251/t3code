import { webSocket } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { notificationManager } from '@kit.NotificationKit';
import { WantAgent, wantAgent } from '@kit.AbilityKit';
import { t } from './Appearance';
import { Group, Model, Project, Shell, T3Client, Thread } from './T3Client';

interface Change {
  kind: string;
  result?: Result;
  snapshot?: Shell;
  resolvedRepositoryIdentityRoots?: string[];
  project?: Project;
  projectId?: string;
  thread?: Thread;
  threadId?: string;
  location?: string;
}

export interface Match {
  threadId: string;
  snippet: string;
}

export interface Choice {
  id: string;
  title: string;
  workspaceRoot: string;
}

export interface Destination {
  label: string;
  environmentId: string;
  projectId?: string | null;
  projectChoices?: Choice[];
  projectSelectionRequired?: boolean;
  reason?: string | null;
}

export interface Share {
  threadId: string;
  shareId: string;
  expiresAt?: string;
}

interface CreatedShare {
  id: string;
  expiresAt: string;
}

interface Detail {
  guestShare?: CreatedShare | null;
}

export interface Result {
  threads?: Thread[];
  thread?: Detail;
  matches?: Match[];
  options?: Destination[];
  url?: string;

  share?: CreatedShare;
}

interface Point {
  type: string;
}

export interface Input {
  type?: string;
  commandId?: string;
  threadId?: string;
  projectId?: string;
  workspaceRoot?: string;
  defaultModelSelection?: Model | null;
  archived?: boolean;
  pinned?: boolean;
  title?: string;
  visitedAt?: string;
  opened?: boolean;
  snoozedUntil?: string;
  reason?: string;
  group?: Group | null;
  expectedGroup?: Group | null;
  sourceThreadId?: string;
  targetThreadId?: string;
  sourcePoint?: Point;
  createdBy?: string;
  creationSource?: string;
  environmentId?: string;
  handoffId?: string;
  shareId?: string;
  fields?: string[];
  query?: string;
  acceptBoundedSnapshot?: boolean;
  cwd?: string;
  action?: string;
  refName?: string;
  newRefName?: string;
  path?: string | null;
  cursor?: string;
  limit?: number;
  actionId?: string;
  expectedBranch?: string;
  commitMessage?: string;
  filePaths?: string[];
  switchRef?: boolean;
  force?: boolean;
}

interface Exit {
  _tag: string;
  value?: Result;
}

interface Frame {
  requestId?: string;
  exit?: Exit;
  _tag: string;
  values?: Change[];
}

interface Watch {
  values: (values: Object[]) => void;
  exit: (ok: boolean) => void;
}

interface Cursor {
  requestCompletionMarker: boolean;
  afterSequence?: number;
  eventLogId?: string;
}

export async function notifyStatus(status: string, threadId: string = '', title: string = ''): Promise<boolean> {
  const label = status === 'waiting' ? t('等待处理', 'Needs input') :
    status === 'failed' ? t('任务失败', 'Run failed') : t('任务已完成', 'Run completed');
  let hash = 0;
  for (let i = 0; i < threadId.length; i++) {
    hash = (hash * 31 + threadId.charCodeAt(i)) & 0x7fffffff;
  }
  const id = (hash % 100000) + 1;
  try {
    let agent: WantAgent | undefined = undefined;
    if (threadId) {
      const bundleName = AppStorage.get<string>('bundleName') ?? 'dev.local.harmonyclient';
      agent = await wantAgent.getWantAgent({
        wants: [{ bundleName, abilityName: 'EntryAbility', parameters: { threadId } }],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: id,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      });
    }
    const request: notificationManager.NotificationRequest = {
      id,
      content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: { title: title || label,
          text: title ? label + t('，点击打开会话。', '. Tap to open the thread.') : t('点击打开会话。', 'Tap to open the thread.') }
      }
    };
    if (agent) {
      request.wantAgent = agent;
    }
    await notificationManager.publish(request);
    return true;
  } catch {
    return false;
  }
}

export class ShellStream {
  private socket = webSocket.createWebSocket();
  private closed = false;
  private timer = -1;
  private ready = false;
  private probeTimer = -1;
  private serial = 1;
  private authSnapshots = new Set<string>();
  private calls = new Map<string, (exit?: Exit) => void>();
  private streams = new Map<string, (value?: Object, failed?: boolean) => void>();
  private watches = new Map<string, Watch>();
  private watchSerial = 0;
  private readyWaiters: Array<(ok: boolean) => void> = [];

  isReady(): boolean {
    return this.ready && !this.closed;
  }

  cancelProbe(): void {
    if (this.probeTimer === -1) return;
    clearTimeout(this.probeTimer);
    this.probeTimer = -1;
  }

  // A suspended socket may still look open until the next network round trip.
  probe(stale: () => void): void {
    if (!this.isReady()) return;
    this.cancelProbe();
    const timeout = setTimeout(() => {
      this.probeTimer = -1;
      stale();
    }, 6000);
    this.probeTimer = timeout;
    this.socket.send('{"_tag":"Ping"}').catch(() => false).then((sent: boolean) => {
      if (!sent && this.probeTimer === timeout) {
        this.cancelProbe();
        stale();
      }
    });
  }

  waitReady(): Promise<void> {
    if (this.ready && !this.closed) {
      return Promise.resolve();
    }
    if (this.closed) {
      return Promise.reject(new Error('连接已关闭'));
    }
    return new Promise<void>((resolve, reject) => {
      this.readyWaiters.push((ok: boolean) => {
        if (ok) {
          resolve();
        } else {
          reject(new Error('连接已关闭'));
        }
      });
    });
  }

  subscribe(tag: string, payload: Input, values: (values: Object[]) => void,
    exit: (ok: boolean) => void): string {
    if (!this.ready || this.closed) {
      throw new Error('连接尚未就绪，请稍后重试。');
    }
    const id = 'w' + (++this.watchSerial);
    this.watches.set(id, { values, exit });
    const data = JSON.stringify({ _tag: 'Request', id, tag, payload, headers: [] });
    this.socket.send(data).then((ok: boolean) => {
      if (!ok) {
        this.endWatch(id, false);
      }
    }).catch(() => this.endWatch(id, false));
    return id;
  }

  unsubscribe(id: string): void {
    if (!this.watches.delete(id)) {
      return;
    }
    if (this.ready && !this.closed) {
      this.socket.send(JSON.stringify({ _tag: 'Interrupt', requestId: id, interruptors: [] })).catch(() => {});
    }
  }

  private endWatch(id: string, ok: boolean): void {
    const watch = this.watches.get(id);
    if (!watch) {
      return;
    }
    this.watches.delete(id);
    watch.exit(ok);
  }

  async call(tag: string, payload: Input): Promise<Result> {
    if (!this.ready || this.closed) {
      throw new Error('连接尚未就绪，请稍后重试。');
    }
    const id = String(++this.serial);
    const data = JSON.stringify({ _tag: 'Request', id, tag, payload, headers: [] });
    if (tag === 'provider.auth.subscribe') {
      this.authSnapshots.add(id);
    }
    return new Promise<Result>((resolve, reject) => {
      const timer = setTimeout(() => this.calls.get(id)?.(), /^(git\.|sourceControl\.|server\.update|vcs\.)/.test(tag) ? 120000 : 25000);
      this.calls.set(id, (exit?: Exit) => {
        clearTimeout(timer);
        this.calls.delete(id);
        if (this.authSnapshots.delete(id) && !this.closed) {
          this.socket.send(JSON.stringify({ _tag: 'Interrupt', requestId: id, interruptors: [] })).catch(() => {});
        }
        if (exit?._tag === 'Success') {
          resolve(exit.value ?? {});
        } else {
          reject(new Error(exit ? '服务器拒绝操作，请核对权限和当前状态。' : '操作结果未知，请刷新核对。'));
        }
      });
      this.socket.send(data).then((ok: boolean) => {
        if (!ok) {
          this.calls.get(id)?.();
        }
      }).catch(() => this.calls.get(id)?.());
    });
  }

  async one(tag: string, payload: object, timeoutMs: number = 15000): Promise<Object> {
    if (!this.ready || this.closed) {
      throw new Error('连接尚未就绪，请稍后重试。');
    }
    const id = String(++this.serial);
    const data = JSON.stringify({ _tag: 'Request', id, tag, payload, headers: [] });
    return new Promise<Object>((resolve, reject) => {
      const timer = setTimeout(() => {
        this.streams.delete(id);
        reject(new Error(t('请求超时，请稍后重试。', 'Request timed out.')));
      }, timeoutMs);
      this.streams.set(id, (value?: Object, failed?: boolean) => {
        clearTimeout(timer);
        this.streams.delete(id);
        if (failed || value === undefined) {
          reject(new Error(t('服务器拒绝操作，请核对权限和当前状态。', 'Server refused the request.')));
        } else {
          resolve(value);
        }
      });
      this.socket.send(data).then((ok: boolean) => {
        if (!ok) {
          this.streams.get(id)?.();
        }
      }).catch(() => this.streams.get(id)?.());
    });
  }

  close(): void {
    if (this.closed) {
      return;
    }
    this.closed = true;
    this.cancelProbe();
    const waiters = this.readyWaiters;
    this.readyWaiters = [];
    waiters.forEach((waiter: (ok: boolean) => void) => waiter(false));
    this.calls.forEach((finish: (exit?: Exit) => void) => finish());
    this.streams.forEach((finish: (value?: Object, failed?: boolean) => void) => finish(undefined, true));
    this.streams.clear();
    const watches = Array.from(this.watches.values());
    this.watches.clear();
    watches.forEach((watch: Watch) => watch.exit(false));
    clearTimeout(this.timer);
    this.socket.close().catch(() => {});
  }

  async open(client: T3Client, shell: Shell, changed: (shell: Shell) => void,
    alert: (status: string, id: string, title: string) => void, lost: (reason?: string) => void, connected: () => void, prepared?: Promise<string>): Promise<void> {
    const fail = (): void => {
      if (!this.closed) {
        this.close();
        lost();
      }
    };
    const send = async (data: string): Promise<void> => {
      try {
        if (!await this.socket.send(data)) {
          fail();
        }
      } catch {
        fail();
      }
    };
    const cursor: Cursor = { requestCompletionMarker: true, afterSequence: shell.snapshotSequence, eventLogId: shell.eventLogId };
    let current = shell;
    this.timer = setTimeout(fail, 25000);
    try {
      const address = (await prepared) || await client.socketUrl();
      if (this.closed) {
        return;
      }
      this.socket.on('open', () => {
        if (this.closed) return;
        send(JSON.stringify({ _tag: 'Request', id: '1', tag: 'orchestration.subscribeShell',
          payload: cursor, headers: [] }));
      });
      this.socket.on('close', fail);
      this.socket.on('error', fail);
      this.socket.on('message', (err, data) => {
        if (this.closed) {
          return;
        }
        try {
          const raw = typeof data === 'string' ? data : util.TextDecoder.create().decodeToString(new Uint8Array(data));
          const frame = JSON.parse(raw) as Frame;
          this.cancelProbe();
          if (frame.requestId && frame.requestId !== '1') {
            if (this.watches.has(frame.requestId)) {
              if (frame._tag === 'Chunk') {
                send(JSON.stringify({ _tag: 'Ack', requestId: frame.requestId }));
                this.watches.get(frame.requestId)?.values((frame.values ?? []) as Object[]);
              } else if (frame._tag === 'Exit') {
                this.endWatch(frame.requestId, frame.exit?._tag === 'Success');
              }
              return;
            }
            if (this.streams.has(frame.requestId)) {
              const finish = this.streams.get(frame.requestId);
              if (frame._tag === 'Exit') {
                send(JSON.stringify({ _tag: 'Ack', requestId: frame.requestId }));
                finish?.(undefined, true);
              } else if (frame._tag === 'Chunk') {
                send(JSON.stringify({ _tag: 'Ack', requestId: frame.requestId }));
                const list = frame.values as Object[] | undefined;
                if (list?.length) {
                  finish?.(list[list.length - 1], false);
                  send(JSON.stringify({ _tag: 'Interrupt', requestId: frame.requestId, interruptors: [] }));
                }
              }
              return;
            }
            if (frame._tag === 'Exit') {
              this.calls.get(frame.requestId)?.(frame.exit);
            } else if (frame._tag === 'Chunk') {
              send(JSON.stringify({ _tag: 'Ack', requestId: frame.requestId }));
              if (this.authSnapshots.has(frame.requestId) && frame.values?.length) {
                this.calls.get(frame.requestId)?.({ _tag: 'Success', value: frame.values[frame.values.length - 1] as Result });
                return;
              }
              for (const event of frame.values ?? []) {
                if (event.kind === 'action_finished') {
                  this.calls.get(frame.requestId)?.({ _tag: 'Success', value: event.result });
                } else if (event.kind === 'action_failed') {
                  this.calls.get(frame.requestId)?.({ _tag: 'Failure' });
                }
              }
            }
            return;
          }
          if (frame._tag === 'Exit') {
            fail();
            return;
          }
          if (frame._tag !== 'Chunk' || !frame.values) {
            return;
          }
          clearTimeout(this.timer);
          const before = current;
          for (const item of frame.values) {
            if (item.kind === 'snapshot-required' || item.kind === 'thread.patched') {
              fail();
              return;
            }
            current = applyChange(current, item, alert);
          }
          if (!this.ready) {
            this.ready = true;
            const waiters = this.readyWaiters;
            this.readyWaiters = [];
            waiters.forEach((waiter: (ok: boolean) => void) => waiter(true));
            connected();
          }
          if (before !== current) {
            changed(current);
          }
          send('{"_tag":"Ack","requestId":"1"}');
        } catch {
          fail();
        }
      });
      await this.socket.connect(address, { pingInterval: 20, pongTimeout: 10 });
    } catch (err) {
      if (!this.closed) {
        this.close();
        lost((err as Error).message);
      }
    }
  }
}

function applyChange(shell: Shell, item: Change, alert: (status: string, id: string, title: string) => void): Shell {
  if (item.snapshot) {
    // Repository identity enrichment contains only a subset of projects and empty thread arrays.
    return item.resolvedRepositoryIdentityRoots ? shell : item.snapshot;
  }
  let projects = shell.projects;
  let threads = shell.threads;
  let archived = shell.archivedThreads;
  const project = item.project;
  const thread = item.thread;
  if (project || item.projectId) {
    const id = project?.id ?? item.projectId;
    projects = projects.slice();
    const index = projects.findIndex((p: Project) => p.id === id);
    if (project) {
      projects[index < 0 ? projects.length : index] = project;
    } else {
      if (index >= 0) {
        projects.splice(index, 1);
      }
      threads = threads.filter((t: Thread) => t.projectId !== id);
      archived = archived.filter((t: Thread) => t.projectId !== id);
    }
  } else if (thread || item.threadId) {
    const id = thread?.id ?? item.threadId;
    const previous = threads.find((t: Thread) => t.id === id);
    if (thread || item.location === 'active') {
      threads = threads.filter((t: Thread) => t.id !== id);
    }
    if (thread || item.location === 'archive') {
      archived = archived.filter((t: Thread) => t.id !== id);
    }
    if (thread && item.location === 'archive') {
      archived.push(thread);
    } else if (thread) {
      threads.push(thread);
      if (previous && previous.status !== thread.status &&
        ['completed', 'failed', 'waiting'].includes(thread.status)) {
        alert(thread.status, thread.id, thread.title);
      }
    }
  } else {
    return shell;
  }
  return { projects, threads, archivedThreads: archived };
}
