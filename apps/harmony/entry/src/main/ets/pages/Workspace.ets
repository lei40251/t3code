import { RefreshButton, CenteredLoading } from './Loading';
import { lineRef } from '../Tools';
import { t } from '../Appearance';
import { Notice } from '../Notice';
import { ThreadStream } from '../ThreadStream';
import { DiffStat, FileEntry } from '../WorkspaceTypes';
import { ConsolePane } from './ConsolePane';
import { accent as blue, bg, danger, diffAddBg, diffDelBg, muted, success, surface, text as ink, track, warnText, surfaceAlt } from '../Theme';

const pageSize = 150;

function basename(path: string): string {
  return path.split('/').pop() ?? path;
}

function diffColor(line: string): ResourceColor {
  if (line.startsWith('+')) {
    return success;
  }
  if (line.startsWith('-')) {
    return danger;
  }
  return line.startsWith('@@') ? blue : ink;
}

@Component
export struct Workspace {
  review?: (comment: string) => void;
  @State private anchor: string = '';
  @State private comment: string = '';
  @Require stream: ThreadStream;
  @Require files: boolean;
  @Require terminal: boolean;
  @Require terminalId: string;
  @State private tab: string = '文件';
  @State private directory: string = '';
  @State private file: string = '';
  @State private patch?: DiffStat = undefined;
  @State private entries: FileEntry[] = [];
  @State private changes: DiffStat[] = [];
  @State private lines: string[] = [];
  @State private truncated: boolean = false;
  @State private refreshing: boolean = false;
  @State private loading: boolean = false;
  @State private error: string = '';
  @State private page: number = 0;
  @State private terminalOpened: boolean = false;
  private version: number = 0;

  aboutToAppear(): void {
    this.openTab(this.files ? '文件' : '终端');
  }

  aboutToDisappear(): void {
    this.version++;
  }

  private openTab(tab: string): void {
    this.tab = tab;
    this.file = '';
    this.patch = undefined;
    if (tab === '终端') {
      this.terminalOpened = true;
    }
    this.refresh();
  }

  private async refresh(manual: boolean = false): Promise<void> {
    this.refreshing = manual;
    const version = ++this.version;
    this.error = '';
    if (!manual) {
      this.page = 0;
      this.anchor = '';
      this.comment = '';
      this.lines = [];
      this.entries = [];
      this.changes = [];
      this.truncated = false;
    }
    if (this.tab === '终端') {
      this.loading = false;
      return;
    }
    this.loading = true;
    try {
      if (this.tab === 'Git Diff') {
        const result = await this.stream.diff(this.patch);
        if (version !== this.version) {
          return;
        }
        const source = result.sources?.find(s => s.kind === 'working-tree');
        this.truncated = !!result.incomplete || !!source?.truncated;
        if (this.patch) {
          this.lines = source?.diff ? source.diff.split('\n') : [];
        } else {
          this.changes = source?.files ?? [];
        }
      } else if (this.file) {
        const result = await this.stream.readFile(this.file);
        if (version !== this.version) {
          return;
        }
        this.lines = result.contents ? result.contents.split(/\r?\n/) : [];
        this.truncated = !!result.truncated;
      } else {
        const result = await this.stream.listFiles(this.directory);
        if (version !== this.version) {
          return;
        }
        this.entries = (result.entries ?? []).sort((a: FileEntry, b: FileEntry) =>
          a.kind === b.kind ? a.path.localeCompare(b.path) : a.kind === 'directory' ? -1 : 1);
        this.truncated = !!result.truncated;
      }
    } catch {
      if (version === this.version) {
        this.error = this.tab === 'Git Diff' ? '无法读取差异，请确认当前目录是 Git 仓库且有读取权限。' :
          this.file ? '无法预览此文件，可能是二进制文件、文件已移动或无读取权限。' : '目录加载失败，请检查路径和读取权限。';
      }
    } finally {
      if (version === this.version) {
        this.page = Math.min(this.page, Math.max(0, Math.ceil(this.count() / pageSize) - 1));
        this.loading = false;
        this.refreshing = false;
      }
    }
  }

  private up(): void {
    if (this.patch || this.file) {
      this.patch = undefined;
      this.file = '';
    } else {
      this.directory = this.directory.split('/').slice(0, -1).join('/');
    }
    this.refresh();
  }

  private count(): number {
    if (this.file || this.patch) {
      return this.lines.length;
    }
    return this.tab === '文件' ? this.entries.length : this.changes.length;
  }

  @Builder
  tabButton(name: string) {
    Button(name).layoutWeight(1).height(40).padding(0).fontSize(15)
      .backgroundColor(this.tab === name ? surface : Color.Transparent)
      .fontColor(this.tab === name ? blue : ink).onClick(() => {
        if (this.tab !== name) {
          this.openTab(name);
        }
      })
  }

  @Builder
  listing() {
    List({ space: 3 }) {
      if (this.file || this.patch) {
        ForEach(this.lines.slice(this.page * pageSize, (this.page + 1) * pageSize), (line: string, i: number) => {
          ListItem() {
            Row({ space: 7 }) {
              if (!this.patch) {
                Text(String(this.page * pageSize + i + 1)).fontSize(12).fontColor(muted).width(34)
                  .textAlign(TextAlign.End).lineHeight(20)
              }
              Text(line || ' ').fontFamily('monospace').fontSize(13).lineHeight(20).layoutWeight(1)
                .fontColor(this.patch ? diffColor(line) : ink).copyOption(CopyOptions.LocalDevice)
                .wordBreak(WordBreak.BREAK_ALL)
                .onClick(() => {
                  if (this.patch && this.review) {
                    const ref = lineRef(this.lines, this.page * pageSize + i);
                    if (ref) this.anchor = this.patch.path + ':' + ref;
                  }
                })
            }.alignItems(VerticalAlign.Top).width('100%').padding({ left: 5, right: 5 })
            .backgroundColor(this.patch && line.startsWith('+') ? diffAddBg :
              this.patch && line.startsWith('-') ? diffDelBg : surface)
          }
        }, (_line: string, i: number) => this.version + ':' + this.page + ':' + i)
      } else if (this.tab === '文件') {
        ForEach(this.entries.slice(this.page * pageSize, (this.page + 1) * pageSize), (entry: FileEntry) => {
          ListItem() {
            Row({ space: 10 }) {
              Text(entry.kind === 'directory' ? '目录' : '文件').fontSize(12)
                .fontColor(entry.kind === 'directory' ? blue : muted)
              Text(basename(entry.path)).fontSize(16).fontColor(entry.ignored ? muted : ink).layoutWeight(1)
              Text('›').fontSize(22).fontColor(muted)
            }.padding(14).width('100%').backgroundColor(surfaceAlt).borderRadius(18)
          }.onClick(() => {
            if (entry.kind === 'directory') {
              this.directory = entry.path;
            } else {
              this.file = entry.path;
            }
            this.refresh();
          })
        }, (entry: FileEntry) => this.version + ':' + entry.path)
      } else {
        ForEach(this.changes.slice(this.page * pageSize, (this.page + 1) * pageSize), (stat: DiffStat) => {
          ListItem() {
            Row({ space: 10 }) {
              Text((stat.previousPath ? stat.previousPath + ' → ' : '') + stat.path).fontSize(15)
                .fontColor(ink).layoutWeight(1).wordBreak(WordBreak.BREAK_ALL)
      Text('+' + stat.additions).fontColor(success)
      Text('−' + stat.deletions).fontColor(danger)
            }.width('100%').padding(15).borderRadius(18).backgroundColor(surfaceAlt)
          }.onClick(() => {
            this.patch = stat;
            this.refresh();
          })
        }, (stat: DiffStat) => this.version + ':' + stat.path)
      }
    }.layoutWeight(1).width('100%').scrollBar(BarState.Off)
  }

  build() {
    Column({ space: 12 }) {
      Text('工作区').fontSize(22).fontWeight(FontWeight.Bold).fontColor(ink)
      Text(this.stream.cwd()).fontSize(12).fontColor(muted).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        .copyOption(CopyOptions.LocalDevice)
      Row() {
        if (this.files) {
          this.tabButton('文件')
          this.tabButton('Git Diff')
        }
        if (this.terminal) {
          this.tabButton('终端')
        }
      }.padding(4).borderRadius(26).width('100%').backgroundColor(track)
      if (this.terminalOpened) {
        Column() {
          ConsolePane({ stream: this.stream, terminalId: this.terminalId })
        }.width('100%').layoutWeight(1).visibility(this.tab === '终端' ? Visibility.Visible : Visibility.None)
      }
      if (this.tab !== '终端') {
        Row({ space: 8 }) {
          if (this.patch || this.file || (this.directory && this.tab === '文件')) {
            Button({ type: ButtonType.Circle }) {
              Image($r('app.media.ui_back')).width(18).height(18)
            }.width(34).height(34).padding(0).backgroundColor(surfaceAlt)
              .accessibilityText(t('返回上级', 'Up one level')).onClick(() => this.up())
          }
          Text(this.patch?.path || this.file || (this.tab === '文件' ? this.directory || '根目录' : '未提交更改'))
            .fontSize(15).fontColor(ink).layoutWeight(1).maxLines(3).wordBreak(WordBreak.BREAK_ALL)
          RefreshButton({ loading: this.refreshing, disabled: this.loading, tap: () => { this.refresh(true); } })
        }.width('100%')
        if (this.patch && this.review) {
          Text(this.anchor || t('点按差异行添加评审意见', 'Tap a diff line to review')).fontSize(13).fontColor(blue)
          if (this.anchor) {
            Row({ space: 6 }) {
              TextInput({ text: this.comment, placeholder: t('评审意见', 'Review comment') }).layoutWeight(1)
                .onChange((v: string) => { this.comment = v; })
              Button(t('加入草稿', 'Add to draft')).fontSize(13).backgroundColor(blue).enabled(!!this.comment.trim())
                .onClick(() => this.review?.(this.anchor + ' ' + this.comment.trim()))
            }
          }
        }
        if (this.loading && !this.refreshing) {
          CenteredLoading()
        } else if (this.error) {
          Notice({ message: this.error, tone: 'danger' })
        } else if (!this.count()) {
          Text(this.patch ? '暂无文本差异，可能是二进制文件或更改已撤销。' :
            this.file ? '空文件' : this.tab === '文件' ? '目录为空' : '没有未提交更改').fontColor(muted)
        } else {
          if (this.truncated) {
            Text('仅显示服务端返回的部分内容').fontColor(warnText).fontSize(13)
          }
          this.listing()
          if (this.count() > pageSize) {
            Row({ space: 12 }) {
              Button('上一页').enabled(this.page > 0).onClick(() => { this.page--; })
              Text((this.page + 1) + ' / ' + Math.ceil(this.count() / pageSize)).fontColor(ink)
              Button('下一页').enabled((this.page + 1) * pageSize < this.count()).onClick(() => { this.page++; })
            }
          }
        }
      }
    }.height('100%').width('100%').padding({ left: 20, right: 20, top: 16, bottom: 16 }).alignItems(HorizontalAlign.Start).backgroundColor(bg)
  }
}
