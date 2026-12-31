import { proof, deviceCode } from './Proof';
import { Host, Session } from './Connections';
import { url, util } from '@kit.ArkTS';
import { http } from '@kit.NetworkKit';
import type { Option, ConfigSnapshot } from './ChatOptions';

export interface Pairing {
  origin: string;
  credential: string;
}

export interface Project {
  defaultModelSelection?: Model | null;
  id: string;
  title: string;
  workspaceRoot: string;
  pinnedAt?: string | null;
  archivedAt?: string | null;
}

export interface Group {
  id: string;
  name: string;
}

interface Handoff {
  state: string;
  handoffId: string;
  label: string;
}

export interface Thread {
  createdAt?: string;
  latestUserAuthoredMessageAt?: string | null;
  latestRunRequestedAt?: string | null;
  pendingRuntimeRequest?: Object | null;
  pendingGuestMessageCount?: number;
  settledOverride?: string | null;
  group?: Group | null;
  handoff?: Handoff;
  lastVisitedAt?: string | null;
  latestRunCompletedAt?: string | null;
  lastResultAt?: string | null;
  latestRunQuiet?: boolean;
  pinnedAt?: string | null;
  snoozedUntil?: string | null;
  worktreePath?: string | null;
  modelSelection?: Model;
  id: string;
  projectId: string;
  title: string;
  updatedAt: string;
  status: string;
}

export interface Shell {
  snapshotSequence?: number;
  eventLogId?: string;
  projects: Project[];
  threads: Thread[];
  archivedThreads: Thread[];
}

export interface Model {
  instanceId: string;
  model: string;
  options?: Option[];
}

interface SocketTicket {
  ticket: string;
}

interface TokenResponse {
  expires_in?: number;
  scope: string;
  access_token: string;
  token_type: string;
}

function parseUrl(value: string): url.URL {
  try {
    return url.URL.parseURL(value);
  } catch {
    throw new Error('无效的配对地址');
  }
}

export function parsePairing(input: string): Pairing {
  let link = parseUrl(input.trim());
  if (link.protocol === 't3code:' || link.protocol === 't3code-dev:') {
    if (link.host !== 'pair') {
      throw new Error('无效的配对链接');
    }
    link = parseUrl(link.params.get('pairingUrl') ?? '');
  }
  const token = new url.URLParams(link.hash.slice(1)).get('token') || link.params.get('token');
  if (!token || !token.trim() || !/^(https?|wss?):$/.test(link.protocol)) {
    throw new Error('无效的配对链接');
  }
  const host = link.params.get('host');
  const target = host ? parseUrl(host) : link;
  if (!target.hostname || target.username || target.password || !/^(https?|wss?):$/.test(target.protocol)) {
    throw new Error('无效的服务器地址');
  }
  const scheme = target.protocol === 'https:' || target.protocol === 'wss:' ? 'https' : 'http';
  return { origin: scheme + '://' + target.host, credential: token.trim() };
}

interface CloudFailure {
  code?: string;
  reason?: string;
  dpopFailureReason?: string;
  credentialFailureReason?: string;
  endpointFailure?: string;
}

function cloudFailure(stage: string, status: number, body: string): Error {
  let failure: CloudFailure = {};
  try {
    failure = JSON.parse(body) as CloudFailure;
  } catch {
    // An unavailable tunnel can return HTML. Never display response bodies or tokens.
  }
  const reason = failure?.dpopFailureReason || failure?.credentialFailureReason ||
    failure?.endpointFailure || failure?.reason || failure?.code || '';
  const detail = /^[a-z][a-z0-9_]{1,64}$/.test(reason) ? ' · ' + reason : '';
  if (reason === 'invalid_bearer' || reason === 'missing_bearer') {
    return new Error(stage + '失败，服务端未接受登录令牌。请重新登录。');
  }
  if (reason === 'tunnel_down' || reason === 'origin_unreachable') {
    return new Error('电脑或隧道离线，请在电脑端检查 T3 Connect。');
  }
  return new Error(stage + '失败（HTTP ' + status + detail + '）');
}

export async function request(endpoint: string, options: http.HttpRequestOptions, stage: string = ''): Promise<string> {
  const client = http.createHttp();
  try {
    options.maxRedirects = 0;
    options.usingCache = false;
    options.connectTimeout = 8000;
    options.readTimeout = 20000;
    options.expectDataType = http.HttpDataType.STRING;
    let response: http.HttpResponse;
    try {
      response = await client.request(endpoint, options);
    } catch {
      throw new Error(stage ? stage + '失败，请检查网络。' : '网络请求失败');
    }
    if (response.responseCode !== 200) {
      const detail = response.result as string;
      if (response.responseCode === 403 && detail.includes('connect_approval_pending')) {
        throw new Error('请在电脑端批准此设备，核对验证码 ' + await deviceCode() + ' 后重试。');
      }
      if (stage === '续期' && [400, 401, 403].includes(response.responseCode)) {
        throw new Error('登录授权已失效');
      }
      if (response.responseCode === 401 && (stage === '读取工作区' || stage === '连接会话')) {
        throw new Error('登录授权已失效');
      }
      if (stage) {
        throw cloudFailure(stage, response.responseCode, detail);
      }
      if (response.responseCode === 401 || response.responseCode === 400) {
        throw new Error('配对凭据无效或已过期，请使用新链接重新配对。');
      }
      if (response.responseCode === 403) {
        throw new Error('没有所需权限，请检查电脑端的共享设置。');
      }
      throw new Error('服务器返回 HTTP ' + response.responseCode);
    }
    return response.result as string;
  } finally {
    client.destroy();
  }
}

interface Capabilities {
  accessTokenRenewal?: boolean;
}

export interface Descriptor {
  capabilities?: Capabilities;
  environmentId: string;
  label: string;
  serverVersion: string;
}

export interface LinkState {
  linked: boolean;
  linkRevoked?: boolean;
  tunnelHostname?: string;
  managedTunnelActive?: boolean;
}

interface Reachability {
  status: string;
  cause?: string;
  protocol?: string;
}

interface ActionResult {
  approved?: boolean;
  revoked?: boolean;
}

export function retryDelay(failures: number, lost: boolean): number {
  const ceiling = lost && failures === 0 ? 250 : Math.min(300000, 2000 * 2 ** Math.min(failures, 8));
  return Math.round(ceiling * (0.5 + Math.random() / 2));
}

export class T3Client {
  onRenewing?: () => void;
  private token: string = '';
  canOperate: boolean = false;
  canReadFiles: boolean = false;
  canUseTerminal: boolean = false;
  readonly terminalId: string = 'harmony-' + util.generateRandomUUID();

  private signed = false;
  private cloud = false;
  accountId?: string;
  private scope: string = '';
  origin: string;
  private primary: string;
  private expiresAt: number = 0;
  private renewable: boolean = false;
  private renewing?: Promise<void>;
  private hostId: string = '';
  cloudGrant?: () => Promise<Pairing>;
  onRenew?: (session: Session) => Promise<void>;

  isCloud(): boolean { return this.cloud; }

  outboxKey(thread: string): string {
    return 'outbox/' + this.hostId + '/' + this.draftKey(thread);
  }

  renewalDelay(): number {
    if (!this.expiresAt || !(this.cloud ? this.cloudGrant : this.renewable)) return 0;
    return Math.max(15000, Math.min(86400000, this.expiresAt - Date.now() - 60000));
  }

  async renew(origin: string, rejected: boolean = false): Promise<void> {
    if (!rejected && (!this.expiresAt || this.expiresAt > Date.now() + 61000)) return;
    if (!this.signed || !(this.cloud ? this.cloudGrant : this.renewable)) {
      if (rejected) throw new Error('登录授权已失效');
      return;
    }
    if (!this.renewing) {
      this.onRenewing?.();
      this.renewing = this.exchange(origin).finally(() => { this.renewing = undefined; });
    }
    return this.renewing;
  }

  private async exchange(origin: string): Promise<void> {
    const body = new url.URLParams();
    body.append('grant_type', 'urn:ietf:params:oauth:grant-type:token-exchange');
    body.append('requested_token_type', 'urn:ietf:params:oauth:token-type:access_token');
    if (this.cloud && this.cloudGrant) {
      const grant = await this.cloudGrant();
      if (grant.origin !== this.primary) throw new Error('服务器身份已改变，请重新登录。');
      origin = grant.origin;
      body.append('subject_token_type', 'urn:t3:params:oauth:token-type:environment-bootstrap');
      body.append('subject_token', grant.credential);
      body.append('scope', this.scope);
    } else {
      body.append('subject_token_type', 'urn:ietf:params:oauth:token-type:access_token');
      body.append('subject_token', this.token);
    }
    const endpoint = origin + '/oauth/token';
    const data = await request(endpoint, { method: http.RequestMethod.POST,
      header: { 'Content-Type': 'application/x-www-form-urlencoded', 'DPoP': await proof('POST', endpoint) },
      extraData: body.toString() }, '续期');
    this.accept(JSON.parse(data) as TokenResponse, this.cloud);
    await this.onRenew?.(this.credentials());
  }
  private tunnel: string = '';
  private environmentId: string = '';
  canManage: boolean = false;
  canConnect: boolean = false;
  catalogConfig?: ConfigSnapshot;
  catalogAt: number = 0;

  constructor(origin: string) {
    this.origin = origin;
    this.primary = origin;
  }

  assetUrl(path: string): string {
    return path.startsWith('/api/assets/') ? this.origin + path : '';
  }

  hasScope(name: string): boolean {
    return this.scope.split(' ').includes(name);
  }

  async pair(credential: string, readOnly: boolean, files: boolean, terminal: boolean, connect: boolean, manage: boolean, cloud: boolean = false,
    git: boolean = false, admin: boolean = false): Promise<void> {
    const body = new url.URLParams();
    body.append('grant_type', 'urn:ietf:params:oauth:grant-type:token-exchange');
    body.append('subject_token_type', 'urn:t3:params:oauth:token-type:environment-bootstrap');
    body.append('requested_token_type', 'urn:ietf:params:oauth:token-type:access_token');
    body.append('subject_token', credential);
    const scopes = ['orchestration:read', 'diagnostics:read'];
    if (!readOnly) {
      scopes.push('orchestration:operate');
    }
    if (files) {
      scopes.push('filesystem:read');
    }
    if (!readOnly && terminal) {
      scopes.push('terminal:operate');
    }
    if (connect) {
      scopes.push('relay:read');
    }
    if (manage && !readOnly) {
      scopes.push('access:read', 'access:write');
    }
    if (git && !readOnly) {
      scopes.push('source-control:write');
    }
    if (admin && !readOnly) {
      scopes.push('settings:write', 'providers:manage', 'environment:maintain');
    }
    body.append('scope', scopes.join(' '));
    body.append('client_label', 'HarmonyOS');
    const endpoint = this.origin + '/oauth/token';
    const result = await request(endpoint, {
      method: http.RequestMethod.POST,
      header: { 'Content-Type': 'application/x-www-form-urlencoded', 'DPoP': await proof('POST', endpoint) },
      extraData: body.toString()
    }, cloud ? '电脑会话授权' : '');
    this.accept(JSON.parse(result) as TokenResponse, cloud);
  }

  private accept(session: TokenResponse, cloud: boolean): void {
    if (session.token_type !== 'DPoP' || !session.access_token) {
      throw new Error('服务器未返回绑定本机的会话。');
    }
    this.restore({ token: session.access_token, scope: session.scope, proof: true, cloud, accountId: this.accountId,
      expiresAt: session.expires_in ? Date.now() + session.expires_in * 1000 : 0 });
  }

  credentials(): Session {
    return { token: this.token, scope: this.scope, proof: this.signed, cloud: this.cloud, accountId: this.accountId, expiresAt: this.expiresAt };
  }

  restore(session: Session): void {
    this.expiresAt = session.expiresAt ?? 0;
    this.signed = session.proof === true;
    this.cloud = session.cloud === true;
    this.accountId = session.accountId;
    this.token = session.token;
    this.scope = session.scope;
    this.canManage = this.scope.split(' ').includes('access:write') && this.scope.split(' ').includes('access:read');
    this.canConnect = this.scope.split(' ').includes('relay:read');
    this.canOperate = session.scope.split(' ').includes('orchestration:operate');
    this.canReadFiles = session.scope.split(' ').includes('filesystem:read');
    this.canUseTerminal = session.scope.split(' ').includes('terminal:operate');
  }

  draftKey(threadId: string): string {
    return this.environmentId + '/' + threadId;
  }

  routes(host: Host): void {
    this.hostId = host.id;
    this.environmentId = host.environmentId;
    this.tunnel = host.tunnel;
    if (!this.tunnel) {
      this.origin = this.primary;
    }
  }

  async describe(origin: string, cloud: boolean = this.cloud): Promise<Descriptor> {
    const data = JSON.parse(await request(origin + '/.well-known/t3/environment', {
      method: http.RequestMethod.GET
    }, cloud ? '验证电脑身份' : '')) as Descriptor;
    if (!data.environmentId || (this.environmentId && this.environmentId !== data.environmentId)) {
      throw new Error('服务器身份已改变，请重新配对。');
    }
    this.renewable = data.capabilities?.accessTokenRenewal === true;
    return data;
  }

  private async headers(method: string, endpoint: string): Promise<Record<string, string>> {
    const headers: Record<string, string> = {};
    if (this.signed) {
      headers['Authorization'] = 'DPoP ' + this.token;
      headers['DPoP'] = await proof(method, endpoint, this.token);
    } else {
      headers['Authorization'] = 'Bearer ' + this.token;
    }
    return headers;
  }

  private async api(path: string, body?: string): Promise<string> {
    const endpoint = this.origin + '/api/' + path;
    const headers = await this.headers(body === undefined ? 'GET' : 'POST', endpoint);
    headers['Content-Type'] = 'application/json';
    return request(endpoint, {
      method: body === undefined ? http.RequestMethod.GET : http.RequestMethod.POST,
      header: headers,
      extraData: body
    });
  }

  async linkState(): Promise<LinkState> {
    return JSON.parse(await this.api('connect/link-state')) as LinkState;
  }

  async checkTunnel(): Promise<string> {
    const health = JSON.parse(await this.api('connect/reachability', '{}')) as Reachability;
    return health.status === 'reachable' ? '隧道在线 ' + (health.protocol ?? '') :
      '隧道不可用 · ' + (health.cause ?? '请检查电脑端连接');
  }

  async deviceAction(path: string, body: string): Promise<void> {
    const result = JSON.parse(await this.api('auth/' + path, body)) as ActionResult;
    if (!result.approved && !result.revoked) {
      throw new Error('请求已失效');
    }
  }

  async socketUrl(origin: string = this.origin, retried: boolean = false): Promise<string> {
    await this.renew(origin);
    const previous = this.token;
    const result = await request(origin + '/api/auth/websocket-ticket/rpc', {
      method: http.RequestMethod.POST,
      header: await this.headers('POST', origin + '/api/auth/websocket-ticket/rpc')
    }, '连接会话').catch(async (err: Error): Promise<string> => {
      if (retried || err.message !== '登录授权已失效') throw err;
      if (previous === this.token) await this.renew(origin, true);
      return '';
    });
    if (!result && !retried) return this.socketUrl(origin, true);
    const ticket = (JSON.parse(result) as SocketTicket).ticket;
    if (!ticket) {
      throw new Error('缺少连接凭证');
    }
    const socket = origin.replace(/^http/, 'ws') + '/ws?orchestrationProtocol=2&wsTicket=' + encodeURIComponent(ticket);
    return this.signed ? socket + '&dpop=' + encodeURIComponent(await proof('GET', origin + '/ws', ticket)) : socket;
  }

  async snapshot(verified?: (origin: string) => void): Promise<Shell> {
    try {
      return await this.readShell(this.primary, verified);
    } catch (e) {
      const message = (e as Error).message;
      if (!this.tunnel || this.tunnel === this.primary || !/网络请求失败|请检查网络|HTTP 5|HTTP 408|隧道离线/.test(message)) {
        throw new Error(message);
      }
      return this.readShell(this.tunnel, verified);
    }
  }

  private async readShell(origin: string, verified?: (origin: string) => void): Promise<Shell> {
    if (this.environmentId) {
      await this.describe(origin);
    }
    verified?.(origin);
    const endpoint = origin + '/api/orchestration/shell';
    await this.renew(origin);
    const previous = this.token;
    const read = async (): Promise<string> => {
      const headers = await this.headers('GET', endpoint);
      headers['x-t3-orchestration-protocol'] = '2';
      return request(endpoint, { method: http.RequestMethod.GET, header: headers }, '读取工作区');
    };
    const result = await read().catch(async (err: Error): Promise<string> => {
      if (err.message !== '登录授权已失效') throw err;
      if (this.token === previous) await this.renew(origin, true);
      return read();
    });
    const shell = JSON.parse(result) as Shell;
    if (!Array.isArray(shell.projects) || !Array.isArray(shell.threads) || !Array.isArray(shell.archivedThreads)) {
      throw new Error('项目列表格式不兼容，请检查 T3 Server 版本。');
    }
    this.origin = origin;
    return shell;
  }
}
