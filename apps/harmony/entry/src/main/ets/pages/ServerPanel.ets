import { RefreshButton } from './Loading';
import { webSocket } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { Host } from '../Connections';
import { T3Client } from '../T3Client';
import { accent, bg, danger, muted, surface, surfaceAlt, text as ink, track } from '../Theme';
import { Notice } from '../Notice';

interface Metadata {
  label?: string;
  os?: string;
  deviceType: string;
}

interface Approval {
  verificationCode: string;
  client?: Metadata;
}

interface Grant {
  id: string;
  connectDeviceRequest?: Approval;
}

interface Device extends Approval {
  proofKeyThumbprint: string;
}

interface Client {
  client: Metadata;
  current: boolean;
  connected: boolean;
  sessionId: string;
  scopes?: string[];
}

interface Access {
  pairingLinks: Grant[];
  clientSessions: Client[];
  connectDevices?: Device[];
}

interface Event {
  type: string;
  payload: Access;
}

interface Frame {
  _tag: string;
  values?: Event[];
}

function label(client?: Metadata): string {
  return client?.label ?? client?.os ?? client?.deviceType ?? '未知设备';
}

async function devices(client: T3Client): Promise<Access> {
  const address = await client.socketUrl();
  const socket = webSocket.createWebSocket();
  let timeout = -1;
  try {
    return await new Promise<Access>((resolve, reject) => {
      const fail = (): void => reject(new Error('设备列表不可用'));
      timeout = setTimeout(fail, 12000);
      socket.on('open', () => {
        socket.send('{"_tag":"Request","id":"1","tag":"subscribeAuthAccess","payload":{},"headers":[]}').catch(fail);
      });
      socket.on('message', (err, data) => {
        try {
          const raw = typeof data === 'string' ? data : util.TextDecoder.create().decodeToString(new Uint8Array(data));
          const event = (JSON.parse(raw) as Frame).values?.[0];
          if (event?.type === 'snapshot') {
            resolve(event.payload);
          } else {
            fail();
          }
        } catch {
          fail();
        }
      });
      socket.on('error', fail);
      socket.on('close', fail);
      socket.connect(address).catch(fail);
    });
  } finally {
    clearTimeout(timeout);
    socket.close().catch(() => {});
  }
}

@Component
export struct ServerPanel {
  @Require client: T3Client;
  @Require host: Host;
  @Require changeRoute: (tunnel: string) => void;
  @Require switchHost: () => void;
  @State info: string = '正在检测…';
  @State link: string = '';
  @State tunnel: string = '';
  @State enabledRoute: string = '';
  @State access?: Access = undefined;
  @State error: string = '';
  @State refreshing: boolean = false;
  @State busy: boolean = false;

  aboutToAppear(): void {
    this.enabledRoute = this.host.tunnel;
    this.refresh();
  }

  private async refresh(manual: boolean = false): Promise<void> {
    this.refreshing = manual;
    this.busy = true;
    this.error = '';
    if (!manual) this.access = undefined;
    const start = Date.now();
    try {
      const server = await this.client.describe(this.client.origin);
      this.info = '服务端 ' + server.serverVersion + ' · HTTP ' + (Date.now() - start) + ' ms';
    } catch {
      this.info = '无法验证服务器，请检查地址和网络。';
    }
    if (this.client.canConnect) {
      try {
        const state = await this.client.linkState();
        this.link = state.linked && !state.linkRevoked ? '已关联账号' : '请先在电脑端关联 T3 Connect';
        this.tunnel = '';
        if (state.linked && !state.linkRevoked && state.tunnelHostname &&
          /^[a-z0-9-]+(\.[a-z0-9-]+)+$/i.test(state.tunnelHostname)) {
          this.tunnel = 'https://' + state.tunnelHostname;
          this.link += state.managedTunnelActive ? ' · 隧道已启动' : ' · 隧道未启动';
        }
      } catch {
        this.tunnel = '';
        this.link = '无法读取 T3 Connect 状态';
      }
    }
    if (this.client.canManage) {
      try {
        this.access = await devices(this.client);
      } catch {
        this.access = undefined;
        this.error = '无法读取设备列表，请检查权限或刷新。';
      }
    }
    this.refreshing = false;
    this.busy = false;
  }

  private async check(): Promise<void> {
    this.busy = true;
    try {
      this.link = await this.client.checkTunnel();
    } catch {
      this.link = '隧道检测失败，请检查网络和权限。';
    }
    this.busy = false;
  }

  private confirm(title: string, detail: string, action: () => void): void {
    this.getUIContext().showAlertDialog({
      title, message: detail, primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '确认', action }
    });
  }

  private async run(path: string, body: string): Promise<void> {
    this.busy = true;
    try {
      await this.client.deviceAction(path, body);
      await this.refresh();
    } catch {
      this.error = '操作未确认，请刷新后核对设备状态。';
      this.busy = false;
    }
  }

  @Builder
  deviceList() {
    Text('设备与访问权限').fontSize(14).fontWeight(FontWeight.Medium).fontColor(muted).width('100%')
    if (this.busy && !this.refreshing && !this.access) {
      Column() {
        LoadingProgress().width(24).height(24)
      }.width('100%').padding(18).borderRadius(22).backgroundColor(surfaceAlt)
    } else if (this.access) {
      Column({ space: 12 }) {
        ForEach(this.access.pairingLinks, (grant: Grant) => {
          if (grant.connectDeviceRequest) {
            Column({ space: 8 }) {
              Text(label(grant.connectDeviceRequest.client) + ' · 验证码 ' + grant.connectDeviceRequest.verificationCode)
                .fontSize(14).fontColor(ink).width('100%')
              Row({ space: 8 }) {
                Button('拒绝').height(34).fontSize(14).fontColor(danger).backgroundColor(surface)
                  .onClick(() => this.confirm('拒绝接入？', '此请求将失效。', () =>
                    this.run('pairing-links/revoke', JSON.stringify({ id: grant.id }))))
                Button('批准').height(34).fontSize(14).fontColor(accent).backgroundColor(surface)
                  .onClick(() => this.confirm('批准新设备？',
                    '请在新设备核对验证码 ' + grant.connectDeviceRequest?.verificationCode + '，确认后将信任该设备。', () =>
                    this.run('connect-devices/approve', JSON.stringify({ pairingLinkId: grant.id }))))
              }.width('100%')
            }.width('100%').alignItems(HorizontalAlign.Start)
          }
        })
        ForEach(this.access.connectDevices ?? [], (d: Device) => {
          Row({ space: 10 }) {
            Text(label(d.client)).fontSize(15).fontColor(ink).layoutWeight(1).maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(d.verificationCode).fontSize(12).fontColor(muted)
            Button('取消信任').height(32).fontSize(13).fontColor(danger).backgroundColor(surface)
              .onClick(() => this.confirm('取消信任？', '该设备再次接入时需要重新审批。', () =>
                this.run('connect-devices/revoke', JSON.stringify({ proofKeyThumbprint: d.proofKeyThumbprint }))))
          }.width('100%')
        })
        ForEach(this.access.clientSessions, (c: Client) => {
          Column({ space: 4 }) {
            Row({ space: 8 }) {
              Text(label(c.client)).fontSize(15).fontColor(ink).layoutWeight(1).maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(c.current ? '本机' : c.connected ? '在线' : '离线').fontSize(12)
                .fontColor(c.connected ? accent : muted)
                .padding({ left: 8, right: 8, top: 2, bottom: 2 }).backgroundColor(surface).borderRadius(10)
              if (!c.current) {
                Button('撤销').height(32).fontSize(13).fontColor(danger).backgroundColor(surface)
                  .onClick(() => this.confirm('撤销 ' + label(c.client) + ' 的访问？',
                    '使用同一设备密钥的会话也会断开。', () =>
                    this.run('clients/revoke', JSON.stringify({ sessionId: c.sessionId }))))
              }
            }.width('100%')
            if (c.scopes?.length) {
              Text(c.scopes.join(' · ')).fontSize(11).lineHeight(15).fontColor(muted).width('100%')
                .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }.width('100%').alignItems(HorizontalAlign.Start)
        })
      }.width('100%').padding(16).borderRadius(22).backgroundColor(surfaceAlt).alignItems(HorizontalAlign.Start).enabled(!this.busy)
    } else if (!this.client.canManage) {
      Text('重新配对并开启设备管理后，可审批和撤销其他设备。').fontSize(14).fontColor(muted).width('100%')
        .padding(16).borderRadius(22).backgroundColor(surfaceAlt)
    }
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        Column({ space: 6 }) {
          Text(this.host.name).fontSize(22).fontWeight(FontWeight.Bold).fontColor(ink)
          Text(this.client.origin).fontSize(13).fontColor(muted).wordBreak(WordBreak.BREAK_ALL)
          Text(this.info).fontSize(13).fontColor(muted)
        }.width('100%').padding(16).borderRadius(22).backgroundColor(surfaceAlt).alignItems(HorizontalAlign.Start)
        Row({ space: 10 }) {
          Button('切换或添加服务器').height(38).fontSize(14).backgroundColor(accent).fontColor(Color.White)
            .onClick(() => this.switchHost())
          RefreshButton({ loading: this.refreshing, disabled: this.busy, tap: () => { this.refresh(true); } })
        }.width('100%')
        Column({ space: 8 }) {
          Text('T3 Connect').fontSize(15).fontWeight(FontWeight.Medium).fontColor(ink)
          Text(this.client.canConnect ? this.link : '配对时开启 T3 Connect 可发现电脑的隧道。')
            .fontSize(13).lineHeight(19).fontColor(muted).width('100%')
          if (this.tunnel) {
            Text(this.tunnel).fontSize(13).fontColor(ink).wordBreak(WordBreak.BREAK_ALL)
          }
          if (this.enabledRoute) {
            Text('备用地址 · ' + this.enabledRoute).fontSize(12).fontColor(muted).wordBreak(WordBreak.BREAK_ALL)
          }
          Row({ space: 8 }) {
            if (this.tunnel) {
              Button('检测隧道').height(34).fontSize(13).fontColor(accent).backgroundColor(surface)
                .enabled(!this.busy).onClick(() => this.check())
            }
            if (this.tunnel && this.tunnel !== this.host.origin && !this.enabledRoute) {
              Button('启用自动切换').height(34).fontSize(13).fontColor(accent).backgroundColor(surface)
                .enabled(!this.busy).onClick(() => this.confirm('信任此隧道地址？',
                  '请与电脑端核对。直连不可用时，将使用本机会话凭据连接 ' + this.tunnel,
                  () => this.changeRoute(this.tunnel)))
            }
            if (this.enabledRoute) {
              Button('仅使用直连').height(34).fontSize(13).fontColor(accent).backgroundColor(surface)
                .onClick(() => this.changeRoute(''))
            }
          }.width('100%')
        }.width('100%').padding(16).borderRadius(22).backgroundColor(surfaceAlt).alignItems(HorizontalAlign.Start)
        if (this.error) {
          Notice({ message: this.error, tone: 'danger' })
        }
        this.deviceList()
      }.width('100%').padding({ left: 20, right: 20, top: 16, bottom: 36 }).alignItems(HorizontalAlign.Start)
    }.width('100%').height('100%').align(Alignment.TopStart).scrollBar(BarState.Off).backgroundColor(bg)
  }
}
