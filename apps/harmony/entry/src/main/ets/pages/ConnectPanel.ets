import { RefreshButton, CenteredLoading } from './Loading';
import { clearRelayCookies, currentAccount, relayToken, restoreRelayCookies, saveRelayCookies, signInPage } from '../RelaySession';
import { webview } from '@kit.ArkWeb';
import { T3Client, Shell } from '../T3Client';
import { Computer, computers, bootstrap } from '../Connect';
import { t } from '../Appearance';
import { accent, bg, danger, muted, surfaceAlt, text as ink, track } from '../Theme';
import { Icon } from './Icon';
import { Notice } from '../Notice';

@Component
export struct ConnectPanel {
  @Require close: () => void;
  @Require choose: (client: T3Client, computer: Computer, snapshot: Shell) => Promise<void>;
  @State private active: string = '';
  @State private failed: string = '';
  @State private status: string = '';
  @State private advanced: boolean = false;
  @State private permissions: boolean[] = [false, true, false, false, false, false, false];
  @State private error: string = '';
  @State private entries: Computer[] = [];
  @State private authorized: boolean = false;
  @State private refreshing: boolean = false;
  @State private busy: boolean = false;
  @State private url: string = '';
  private controller: webview.WebviewController = new webview.WebviewController();
  private timer: number = -1;
  private version: number = 0;

  aboutToAppear(): void {
    restoreRelayCookies().finally(() => {
      if (!this.url) this.url = signInPage;
    });
  }

  aboutToDisappear(): void {
    this.stop();
  }

  private async checkSession(version: number): Promise<void> {
    if (version !== this.version || this.authorized) return;
    try {
      const ready = await this.controller.runJavaScript(
        "location.origin === 'https://accounts.t3.codes' && !!window.Clerk?.session && " +
        "(window.Clerk.session.status == null || window.Clerk.session.status === 'active')");
      if (version !== this.version) return;
      if (ready === 'true') {
        this.authorized = true;
        await this.list();
        return;
      }
    } catch {
      // A provider redirect can replace the page while the SDK initializes.
    }
    if (version === this.version && !this.authorized) {
      this.timer = setTimeout(() => this.checkSession(version), 1000);
    }
  }

  private async list(manual: boolean = false): Promise<void> {
    this.refreshing = manual;
    const version = this.version;
    this.busy = true;
    this.error = '';
    try {
      const token = await relayToken(this.controller);
      if (version !== this.version) return;
      const entries = await computers(token);
      if (version === this.version) this.entries = entries;
    } catch (err) {
      if (version !== this.version) return;
      const reason = (err as Error).message;
      this.error = /^(中继|读取设备|T3 Connect)/.test(reason) ? reason :
        t('无法读取电脑列表，请刷新或重新登录。', 'Cannot load computers. Refresh or sign in again.');
    } finally {
      if (version === this.version) {
        this.busy = false;
        this.refreshing = false;
      }
    }
  }

  private stop(): void {
    this.version++;
    this.refreshing = false;
    clearTimeout(this.timer);
    this.busy = false;
    this.active = '';
    this.failed = '';
    this.status = '';
  }

  private async relogin(): Promise<void> {
    this.stop();
    this.busy = true;
    try {
      const result = await this.controller.runJavaScript(
        "(() => { if (location.origin !== 'https://accounts.t3.codes' || !window.Clerk?.loaded) return false; " +
        "window.Clerk.signOut({ redirectUrl: " + JSON.stringify(signInPage) + " }); return true; })()");
      if (result !== 'true') throw new Error('unavailable');
    } catch {
      this.busy = false;
      this.error = t('无法退出账号，请刷新后重试。', 'Cannot sign out. Refresh and try again.');
      return;
    }
    this.error = '';
    this.entries = [];
    this.busy = false;
    this.authorized = false;
    this.version++;
    await clearRelayCookies();
  }

  private async connect(item: Computer, attempt: number = 0): Promise<void> {
    if (!attempt) {
      this.stop();
      this.active = item.environmentId;
      this.status = t('正在连接…', 'Connecting…');
    }
    const version = this.version;
    try {
      const accountId = await currentAccount(this.controller);
      const token = await relayToken(this.controller, accountId);
      if (version !== this.version) return;
      const pairing = await bootstrap(token, item);
      if (version !== this.version) return;
      const client = new T3Client(pairing.origin);
      const descriptor = await client.describe(pairing.origin, true);
      if (version !== this.version) return;
      if (descriptor.environmentId !== item.environmentId) {
        throw new Error('电脑身份不匹配，请刷新列表。');
      }
      const p = this.permissions;
      await client.pair(pairing.credential, p[0], p[1], p[2], p[3], p[4], true, p[5], p[6]);
      if (version !== this.version) return;
      client.accountId = accountId;
      client.cloudGrant = async () => bootstrap(await relayToken(this.controller, accountId), item);
      await saveRelayCookies();
      if (version !== this.version) return;
      this.status = t('正在载入会话…', 'Loading threads…');
      const snapshot = await client.snapshot();
      if (version === this.version) await this.choose(client, item, snapshot);
    } catch (err) {
      if (version !== this.version) return;
      const message = (err as Error).message || '';
      if (message.startsWith('请在电脑端批准') && attempt < 36) {
        this.status = message.replace(' 后重试。', '，批准后将自动连接。');
        this.timer = setTimeout(() => {
          if (version === this.version) this.connect(item, attempt + 1);
        }, 5000);
        return;
      }
      this.failed = item.environmentId;
      this.active = '';
      this.status = /^(请在电脑端批准|电脑|中继|连接中继|读取工作区|验证电脑|T3 Connect|服务器|网络请求|项目列表)/.test(message) ?
        message : t('连接失败，请刷新后重试。', 'Connection failed. Refresh and retry.');
    }
  }

  @Builder
  device(item: Computer) {
    Row({ space: 12 }) {
      Column({ space: 5 }) {
        Row({ space: 8 }) {
          Row().width(7).height(7).borderRadius(4).backgroundColor(this.failed === item.environmentId ? danger :
            this.active === item.environmentId ? accent : muted)
          Image($r('app.media.ui_computer')).width(16).height(16)
          Text(item.label).fontColor(ink).fontSize(16).fontWeight(FontWeight.Bold).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        }
        Text(this.active === item.environmentId || this.failed === item.environmentId ?
          this.status : t('可用', 'Available')).fontSize(13).lineHeight(19)
          .fontColor(this.failed === item.environmentId ? danger : muted)
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: this.active === item.environmentId })
        .selectedColor(accent).accessibilityText(item.label)
        .onChange((enabled: boolean) => {
          if (enabled && !this.active) this.connect(item);
          else if (!enabled && this.active === item.environmentId) this.stop();
        })
    }.width('100%').padding({ left: 16, right: 16, top: 14, bottom: 14 })
    .enabled(!this.active || this.active === item.environmentId)
    .onClick(() => { if (!this.active) this.connect(item); })
  }

  @Builder
  devices() {
    Scroll() {
      Column({ space: 16 }) {
        if (this.error) {
          Column({ space: 10 }) {
            Text(t('无法加载 T3 Connect 环境', 'Could not load T3 Connect environments'))
              .fontSize(16).fontWeight(FontWeight.Bold).fontColor(ink)
            Text(this.error).fontSize(14).lineHeight(20).fontColor(muted)
            Row({ space: 10 }) {
              Button(t('重试', 'Try again')).fontSize(14).height(38).fontColor(accent)
                .backgroundColor(bg).enabled(!this.busy)
                .onClick(() => { if (!this.active) this.list(); })
              Button(t('重新登录', 'Sign in again')).fontSize(14).height(38).fontColor(ink)
                .backgroundColor(bg).enabled(!this.active)
                .onClick(() => { this.relogin(); })
            }
          }.width('100%').alignItems(HorizontalAlign.Start).padding(20).backgroundColor(surfaceAlt).borderRadius(24)
        } else if (!this.entries.length) {
          Text(t('没有其他已关联的云环境。', 'No additional linked cloud environments.'))
            .width('100%').fontSize(14).lineHeight(20).fontColor(muted).padding(20)
            .backgroundColor(surfaceAlt).borderRadius(24)
        } else {
          Column() {
            ForEach(this.entries, (item: Computer, index: number) => {
              if (index > 0) { Divider().color(track) }
              this.device(item)
            }, (item: Computer) => item.environmentId + item.label + item.endpoint.httpBaseUrl)
          }.width('100%').backgroundColor(surfaceAlt).borderRadius(24)
        }
        Button(t('连接权限', 'Connection permissions') + (this.advanced ? '  −' : '  ＋')).fontSize(14)
          .backgroundColor(Color.Transparent).fontColor(muted).enabled(!this.active)
          .onClick(() => { this.advanced = !this.advanced; })
        if (this.advanced) {
          Column({ space: 8 }) {
            ForEach([t('只读模式', 'Read only'), t('读取项目文件', 'Read files'), t('操作终端', 'Terminal'),
              t('读取隧道状态', 'Tunnel status'), t('管理设备', 'Manage devices'), t('Git 写入', 'Git writes'),
              t('管理账号、设置和更新', 'Accounts, settings and updates')], (name: string, index: number) => {
              Row() {
                Text(name).fontSize(15).fontColor(ink).layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.permissions[index] }).selectedColor(accent)
                  .onChange((v: boolean) => { this.permissions[index] = v; })
              }.width('100%').enabled(!this.permissions[0] || [0, 1, 3].includes(index))
            })
          }.padding(16).backgroundColor(surfaceAlt).borderRadius(20).enabled(!this.active)
        }
      }.width('100%').padding({ left: 20, right: 20, top: 16, bottom: 36 })
    }.width('100%').layoutWeight(1).scrollBar(BarState.Off).align(Alignment.Top)
  }

  build() {
    Column() {
      Row({ space: 6 }) {
        Icon({ src: this.authorized ? $r('app.media.ui_close') : $r('app.media.ui_back'),
          label: t('返回', 'Back'), tap: () => this.close() })
        Text(this.authorized ? t('设置 T3 Connect', 'Set up T3 Connect') : 'T3 Connect')
          .fontSize(18).fontWeight(FontWeight.Medium).fontColor(ink).layoutWeight(1)
        if (this.authorized) {
          Button(t('退出账号', 'Sign out')).height(36).fontSize(14).fontColor(ink)
            .backgroundColor(surfaceAlt).enabled(!this.busy && !this.active).onClick(() => this.relogin())
        }
        RefreshButton({ loading: this.refreshing, disabled: !!this.active || this.busy, tap: () => {
          if (this.authorized) {
            this.stop();
            this.list(true);
          } else {
            this.error = '';
            this.refreshing = true;
            this.controller.loadUrl(this.url || signInPage);
          }
        } })
      }.width('100%').padding({ left: 8, right: 14, top: 8, bottom: 8 })
      if (this.error) {
        Column() {
          Notice({ message: this.error, tone: 'danger' })
        }.padding({ left: 16, right: 16, bottom: 8 })
      }
      if (this.url) {
        Web({ src: this.url, controller: this.controller, incognitoMode: false })
          .width('100%').layoutWeight(1).visibility(this.authorized ? Visibility.None : Visibility.Visible)
          .javaScriptAccess(true).domStorageAccess(true)
          .onPageEnd(() => {
            if (!this.authorized) this.refreshing = false;
            if (!this.authorized) {
              clearTimeout(this.timer);
              this.checkSession(++this.version);
            }
          })
          .fileAccess(false).mixedMode(MixedMode.None)
          .onLoadIntercept((event) => {
            const target = event.data.getRequestUrl();
            return event.data.isMainFrame() && !target.startsWith('https://') && target !== 'about:blank';
          })
          .onErrorReceive((event) => {
            if (event.request.isMainFrame() && !this.authorized) {
              this.refreshing = false;
              this.error = t('无法加载登录页，请刷新重试。', 'Unable to load sign-in. Refresh and retry.');
            }
          })
      }
      if (this.authorized) {
        if (this.busy && !this.refreshing) {
          CenteredLoading()
        } else {
          this.devices()
        }
      }
    }.width('100%').height('100%').backgroundColor(bg)
    .expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.CUTOUT], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}
