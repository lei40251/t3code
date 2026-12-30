import { RefreshButton, CenteredLoading } from './Loading';
import { ShellStream } from '../ShellStream';
import { Project, T3Client, Thread } from '../T3Client';
import { ToolAction, ToolRow, loadTools } from '../Tools';
import { t } from '../Appearance';
import { Notice } from '../Notice';
import { accent, bg, muted, surface, text as ink, danger, surfaceAlt } from '../Theme';

@Component
export struct Admin {
  initialTab: number = 0;
  @Require stream: ShellStream;
  @Require client: T3Client;
  @Require projects: Project[];
  thread?: Thread;
  @State private tab: number = 0;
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
    this.tab = this.initialTab;
    const project = this.projects.find((p: Project) => p.id === this.thread?.projectId) ?? this.projects[0];
    this.root = project?.workspaceRoot ?? '';
    this.cwd = this.thread?.worktreePath || this.root;
    this.reload();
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
      const rows = await loadTools(this.stream, this.client, this.tab, this.cwd, this.root, t('zh', 'en') === 'en');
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

  @Builder
  card(item: ToolRow) {
    Column({ space: 9 }) {
      Text(item.title).fontSize(17).fontWeight(FontWeight.Medium).fontColor(ink).copyOption(CopyOptions.LocalDevice)
      if (item.detail) {
        Text(item.detail).fontSize(14).fontColor(muted).wordBreak(WordBreak.BREAK_ALL).copyOption(CopyOptions.LocalDevice)
      }
      Flex({ wrap: FlexWrap.Wrap }) {
        if (item.path) {
          Button(t('打开工作树', 'Open worktree')).height(34).fontSize(14).backgroundColor(accent)
            .onClick(() => { this.cwd = item.path ?? this.root; this.reload(); })
        }
        ForEach(item.actions, (op: ToolAction) => {
          Button(op.label).height(34).fontSize(14).backgroundColor(surface).fontColor(accent).margin(3)
            .onClick(() => {
              this.target = item.title + (this.tab === 0 && !item.detail.includes(this.cwd) ? '\n' + this.cwd : '') +
                (item.detail ? '\n' + item.detail : '');
              this.first = '';
              this.second = '';
              this.notice = '';
              this.error = '';
              this.form = op;
            })
        }, (op: ToolAction) => op.label)
      }
    }.alignItems(HorizontalAlign.Start).width('100%').padding(16).borderRadius(22).backgroundColor(surfaceAlt)
  }

  build() {
    Column({ space: 12 }) {
      Row() {
        Text(t('工具', 'Tools')).fontColor(ink).fontSize(24).fontWeight(FontWeight.Bold).layoutWeight(1)
        RefreshButton({ loading: this.refreshing, disabled: this.busy || !!this.form, tap: () => { this.reload('', true); } })
      }.width('100%').padding({ right: 56 })
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(['Git', t('Git 账号', 'Git accounts'), t('模型与账号', 'Providers'), 'MCP',
          t('用量', 'Usage'), t('更新', 'Updates')], (name: string, i: number) => {
          Button(name).height(34).fontSize(14).margin(3).fontColor(this.tab === i ? Color.White : ink)
            .backgroundColor(this.tab === i ? accent : surfaceAlt).enabled(!this.busy && !this.form)
            .onClick(() => { this.tab = i; this.reload(); })
        })
      }
      if (this.error) {
        Notice({ message: this.error, tone: 'danger' })
      } else if (this.notice) {
        Notice({ message: this.notice, tone: 'info' })
      }
      if (this.busy && !this.refreshing) {
        CenteredLoading()
      } else if (this.form) {
        Scroll() {
          Column({ space: 14 }) {
            Text(this.form.label).fontColor(ink).fontSize(20)
            Text(this.target).fontColor(muted).fontSize(14).wordBreak(WordBreak.BREAK_ALL)
            if (this.form.fields.length) {
              TextInput({ text: this.first, placeholder: this.form.fields[0] }).fontColor(ink).backgroundColor(surfaceAlt)
                .type(this.form.secret ? InputType.Password : InputType.Normal)
                .onChange((v: string) => { this.first = v; })
            }
            if (this.form.fields.length > 1) {
              TextInput({ text: this.second, placeholder: this.form.fields[1] }).fontColor(ink).backgroundColor(surfaceAlt)
                .type(this.form.secret ? InputType.Password : InputType.Normal)
                .onChange((v: string) => { this.second = v; })
            }
            Row({ space: 10 }) {
              Button(t('取消', 'Cancel')).backgroundColor(surfaceAlt).fontColor(ink)
                .onClick(() => { this.form = undefined; this.first = ''; this.second = ''; this.error = ''; })
              Button(t('确认', 'Confirm')).backgroundColor(accent).onClick(() => this.submit())
                .enabled((!this.form.fields.length || !!this.first.trim()) &&
                  (this.form.fields.length < 2 || !!this.second.trim()))
            }
          }
        }.layoutWeight(1).scrollBar(BarState.Off)
      } else {
        if (this.tab === 0 && this.projects.length) {
          Select(this.projects.map((p: Project): SelectOption => ({ value: p.title }))).enabled(!this.busy)
            .value(this.projects.find((p: Project) => p.workspaceRoot === this.root)?.title || this.cwd)
            .onSelect((i: number) => { this.root = this.projects[i].workspaceRoot; this.cwd = this.root; this.reload(); })
        }
        List({ space: 10 }) {
          ForEach(this.rows, (item: ToolRow) => {
            ListItem() { this.card(item) }.enabled(!this.busy)
          }, (item: ToolRow, index: number) => String(index) + item.title + item.detail)
        }.width('100%').layoutWeight(1).scrollBar(BarState.Off)
      }
    }.width('100%').height('100%').backgroundColor(bg).padding({ left: 20, right: 20, top: 16, bottom: 16 })
  }
}
