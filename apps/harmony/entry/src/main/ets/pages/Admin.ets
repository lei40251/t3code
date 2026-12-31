import { CenteredLoading } from './Loading';
import { ShellStream } from '../ShellStream';
import { Project, T3Client } from '../T3Client';
import { ToolAction, ToolRow, loadTools } from '../Tools';
import { t } from '../Appearance';
import { Notice } from '../Notice';
import { PanelHeader, PanelChoice } from './PanelControls';
import { accent, muted, surface, text as ink, danger, surfaceAlt, track, optionInk, accentSoft } from '../Theme';

@Component
export struct Admin {
  @Require stream: ShellStream;
  @Require client: T3Client;
  @Require projects: Project[];
  selectedProject: string = '';
  @State private mcpProject: string = '';
  @State private tab: number = -1;
  @State private root: string = '';
  @State private cwd: string = '';
  @State private rows: ToolRow[] = [];
  @State private form?: ToolAction = undefined;
  @State private target: string = '';
  @State private first: string = '';
  @State private second: string = '';
  @State private refreshing: boolean = false;
  @State private busy: boolean = false;
  @State private error: string = '';
  @State private notice: string = '';
  private alive: boolean = true;

  aboutToAppear(): void {
    const project = this.projects.find((p: Project) => p.id === this.selectedProject) ?? this.projects[0];
    this.root = project?.workspaceRoot ?? '';
    this.cwd = this.root;
  }

  aboutToDisappear(): void {
    this.alive = false;
  }

  private async reload(message: string = '', refresh: boolean = false): Promise<void> {
    this.busy = true;
    this.error = '';
    this.notice = message;
    this.refreshing = refresh;
    if (!refresh) this.rows = [];
    this.form = undefined;
    try {
      const rows = await loadTools(this.stream, this.client, this.tab, this.cwd, this.root, t('zh', 'en') === 'en', this.mcpProject);
      if (this.alive) this.rows = rows;
    } catch (err) {
      this.error = (err as Error).message;
    } finally {
      this.refreshing = false;
      this.busy = false;
    }
  }

  private async submit(): Promise<void> {
    const op = this.form;
    if (!op || this.busy) return;
    this.busy = true;
    this.error = '';
    try {
      const next = await op.run(this.first.trim(), this.second.trim());
      if (!this.alive) return;
      this.form = undefined;
      this.first = '';
      this.second = '';
      if (next) {
        this.rows = [next];
        this.notice = t('可长按复制，刷新返回列表', 'Hold to copy. Refresh to return.');
      } else {
        await this.reload(t('已完成', 'Done'));
      }
    } catch (err) {
      this.error = (err as Error).message;
    } finally {
      this.busy = false;
    }
  }

  private titles(): string[] {
    return [t('Git 仓库', 'Git repositories'), t('Git 账号', 'Git accounts'), t('模型与账号', 'Providers'),
      t('MCP 服务', 'MCP servers'), t('模型用量', 'Model usage'), t('检查更新', 'Updates')];
  }

  private edit(item: ToolRow, op: ToolAction): void {
    this.target = item.title + (this.tab === 0 && !item.detail.includes(this.cwd) ? '\n' + this.cwd : '') +
      (item.detail ? '\n' + item.detail : '');
    this.first = '';
    this.second = '';
    this.notice = '';
    this.error = '';
    this.form = op;
  }

  private cancelEdit(): void {
    this.form = undefined;
    this.first = '';
    this.second = '';
    this.error = '';
  }

  @Builder
  entry(index: number, icon: Resource, hint: string) {
    Row({ space: 14 }) {
      Column() {
        Image(icon).width(21).height(21)
      }.width(38).height(38).borderRadius(12).backgroundColor(surfaceAlt).justifyContent(FlexAlign.Center)
      Column({ space: 4 }) {
        Text(this.titles()[index]).fontSize(16).fontWeight(FontWeight.Medium).fontColor(ink)
        Text(hint).fontSize(13).fontColor(muted).lineHeight(18)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Image($r('app.media.ui_back')).width(15).height(15).rotate({ angle: 180 }).opacity(0.4)
    }.width('100%').padding({ left: 14, right: 14, top: 15, bottom: 15 })
    .onClick(() => { this.tab = index; this.reload(); })
  }

  @Builder
  groupTitle(label: string) {
    Text(label).fontSize(13).fontWeight(FontWeight.Medium).fontColor(muted).margin({ left: 6, top: 12, bottom: 8 })
  }

  @Builder
  directory() {
    Scroll() {
      Column() {
        this.groupTitle(t('AI 服务', 'AI services'))
        Column() {
          this.entry(3, $r('app.media.ui_tool'), t('连接外部工具，管理服务授权', 'Connect tools and manage access'))
          Divider().color(track).strokeWidth(0.5).margin({ left: 66, right: 14 })
          this.entry(2, $r('app.media.ui_code'), t('管理模型提供商和登录账号', 'Manage providers and sign-ins'))
        }.borderRadius(18).backgroundColor(surface)
        this.groupTitle(t('代码管理', 'Source control'))
        Column() {
          this.entry(0, $r('app.media.ui_git'), t('查看项目变更、分支和工作树', 'Changes, branches and worktrees'))
          Divider().color(track).strokeWidth(0.5).margin({ left: 66, right: 14 })
          this.entry(1, $r('app.media.ui_computer'), t('管理代码托管平台的登录状态', 'Sign in to Git hosts'))
        }.borderRadius(18).backgroundColor(surface)
        this.groupTitle(t('用量与维护', 'Usage and maintenance'))
        Column() {
          this.entry(4, $r('app.media.ui_usage'), t('查看近 30 天的用量与预估费用', 'Usage and estimated costs over 30 days'))
          Divider().color(track).strokeWidth(0.5).margin({ left: 66, right: 14 })
          this.entry(5, $r('app.media.ui_refresh'), t('查看服务端和提供商版本', 'Server and provider versions'))
        }.borderRadius(18).backgroundColor(surface)
      }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: 24 })
    }.layoutWeight(1).width('100%').align(Alignment.Top).scrollBar(BarState.Off)
  }

  @Builder
  card(item: ToolRow) {
    Column({ space: 8 }) {
      Text(item.title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(ink).copyOption(CopyOptions.LocalDevice)
      if (item.detail) {
        Text(item.detail).fontSize(14).lineHeight(21).fontColor(muted).copyOption(CopyOptions.LocalDevice)
      }
      if (item.path || item.actions.length) {
        Divider().color(track).strokeWidth(0.5)
        Flex({ wrap: FlexWrap.Wrap }) {
          if (item.path) {
            Button(t('打开工作树', 'Open worktree')).height(38).fontSize(14).backgroundColor(accentSoft).fontColor(optionInk)
              .onClick(() => { this.cwd = item.path ?? this.root; this.reload(); })
          }
          ForEach(item.actions, (op: ToolAction) => {
            Button(op.label).height(38).padding({ left: 10, right: 10 }).fontSize(14).backgroundColor(Color.Transparent)
              .fontColor(op.label === t('删除', 'Delete') ? danger : optionInk).onClick(() => this.edit(item, op))
          }, (op: ToolAction) => op.label)
        }
      }
    }.alignItems(HorizontalAlign.Start).width('100%').padding(16).borderRadius(16).backgroundColor(surface)
  }

  @Builder
  editor(op: ToolAction) {
    Scroll() {
      Column({ space: 14 }) {
        Text(this.target).fontColor(muted).fontSize(14).lineHeight(21).copyOption(CopyOptions.LocalDevice)
        if (op.fields.length) {
          TextInput({ text: this.first, placeholder: op.fields[0] }).fontColor(ink).backgroundColor(surface)
            .height(48).borderRadius(14).type(op.secret ? InputType.Password : InputType.Normal)
            .onChange((v: string) => { this.first = v; })
        }
        if (op.fields.length > 1) {
          TextInput({ text: this.second, placeholder: op.fields[1] }).fontColor(ink).backgroundColor(surface)
            .height(48).borderRadius(14).type(op.secret ? InputType.Password : InputType.Normal)
            .onChange((v: string) => { this.second = v; })
        }
        Row({ space: 10 }) {
          Button(t('取消', 'Cancel')).layoutWeight(1).height(44).backgroundColor(surface).fontColor(ink)
            .onClick(() => this.cancelEdit())
          Button(t('确认', 'Confirm')).layoutWeight(1).height(44).fontColor(Color.White)
            .backgroundColor(op.label === t('删除', 'Delete') ? danger : accent).onClick(() => this.submit())
            .enabled((!op.fields.length || !!this.first.trim()) && (op.fields.length < 2 || !!this.second.trim()))
        }
      }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: 8, bottom: 24 })
    }.layoutWeight(1).align(Alignment.Top)
  }

  @Builder
  details() {
    if (this.tab === 3) {
      PanelChoice({ label: t('查看范围', 'Scope'), values: [t('当前电脑', 'This computer'),
        ...this.projects.map((p: Project) => p.title)], index: this.projects.findIndex((p: Project) => p.id === this.mcpProject) + 1,
        select: (i: number) => { this.mcpProject = this.projects[i - 1]?.id ?? ''; this.reload(); } })
    } else if (this.tab === 0 && this.projects.length) {
      PanelChoice({ label: t('项目', 'Project'), values: this.projects.map((p: Project) => p.title),
        index: this.projects.findIndex((p: Project) => p.workspaceRoot === this.root),
        select: (i: number) => { this.root = this.projects[i].workspaceRoot; this.cwd = this.root; this.reload(); } })
    }
    List({ space: 10 }) {
      ForEach(this.rows, (item: ToolRow) => {
        if (item.kind !== 'addMcp') {
          ListItem() {
            if (item.kind === 'emptyMcp') {
              Column({ space: 10 }) {
                Image($r('app.media.ui_tool')).width(36).height(36).margin({ bottom: 4 })
                Text(item.title).fontSize(18).fontWeight(FontWeight.Medium).fontColor(ink)
                Text(this.mcpProject ? t('此处仅显示为当前项目单独配置的服务。', 'Only project-specific servers appear here.') :
                  t('连接服务，让 AI 使用外部工具。', 'Connect a server to give agents access to its tools.'))
                  .fontSize(14).lineHeight(21).fontColor(muted).textAlign(TextAlign.Center).constraintSize({ maxWidth: 260 })
              }.width('100%').padding({ top: 64, bottom: 14 })
            } else {
              this.card(item)
            }
          }.enabled(!this.busy)
        }
      }, (item: ToolRow, index: number) => String(index) + item.title + item.detail + item.actions.map((op: ToolAction) => op.label).join(','))
      ForEach(this.rows.filter((row: ToolRow) => row.kind === 'addMcp'), (item: ToolRow) => {
        ListItem() {
          Row() {
            Button(t('＋ 添加服务', '+ Add server')).height(44).padding({ left: 24, right: 24 })
              .fontSize(15).backgroundColor(accent).fontColor(Color.White).onClick(() => this.edit(item, item.actions[0]))
          }.width('100%').justifyContent(FlexAlign.Center)
        }.enabled(!this.busy)
      })
    }.layoutWeight(1).width('100%').scrollBar(BarState.Auto)
  }

  build() {
    Column({ space: 12 }) {
      if (this.tab < 0) {
        PanelHeader({ title: t('工具', 'Tools') })
        this.directory()
      } else {
        if (this.form) {
          PanelHeader({ title: this.form.label, busy: this.busy, back: () => this.cancelEdit() })
        } else {
          PanelHeader({ title: this.titles()[this.tab], busy: this.busy, refreshing: this.refreshing,
            back: () => { this.tab = -1; this.rows = []; this.error = ''; this.notice = ''; },
            refresh: () => this.reload('', true) })
        }
        if (this.error) {
          Notice({ message: this.error, tone: 'danger' })
        } else if (this.notice) {
          Notice({ message: this.notice, tone: 'info' })
        }
        if (this.busy && !this.refreshing) {
          CenteredLoading()
        } else if (this.form) {
          this.editor(this.form)
        } else {
          this.details()
        }
      }
    }.width('100%').height('100%').backgroundColor(surfaceAlt).padding({ left: 16, right: 16, top: 14, bottom: 12 })
  }
}
