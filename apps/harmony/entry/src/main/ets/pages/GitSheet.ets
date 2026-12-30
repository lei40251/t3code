import { ShellStream } from '../ShellStream';
import { accent, bg, danger, muted, surface, surfaceAlt, text as ink } from '../Theme';
import { t } from '../Appearance';
import { Notice } from '../Notice';

interface GitFile {
  path: string;
  insertions?: number;
  deletions?: number;
}

interface GitWorkingTree {
  files?: GitFile[];
}

interface GitCommit {
  commitSha?: string;
}

interface GitStatus {
  isRepo: boolean;
  refName?: string | null;
  headSha?: string | null;
  aheadCount?: number;
  behindCount?: number;
  workingTree?: GitWorkingTree;
}

interface GitRef {
  name: string;
  current?: boolean;
  isRemote?: boolean;
  worktreePath?: string | null;
}

interface GitRefs {
  refs?: GitRef[];
  nextCursor?: string | null;
}

interface StackedOutcome {
  status?: string;
  commit?: GitCommit;
}

interface StackedResult {
  push?: StackedOutcome;
  commit?: StackedOutcome;
}

@Component
export struct GitSheet {
  @Require stream: ShellStream;
  @Require cwd: string;
  @Require write: boolean;
  @Require close: () => void;
  @State private status: GitStatus = { isRepo: false };
  @State private loaded: boolean = false;
  @State private refs: GitRef[] = [];
  @State private message: string = '';
  @State private branch: string = '';
  @State private busy: boolean = false;
  @State private loading: boolean = true;
  @State private error: string = '';
  @State private notice: string = '';

  aboutToAppear(): void {
    this.load();
  }

  private async load(): Promise<void> {
    this.loading = true;
    this.error = '';
    try {
      const status = await this.stream.call('vcs.refreshStatus', { cwd: this.cwd }) as Object as GitStatus;
      this.status = status;
      this.loaded = true;
      if (status.isRepo) {
        const page = await this.stream.call('vcs.listRefs', { cwd: this.cwd, limit: 100 }) as Object as GitRefs;
        this.refs = page.refs ?? [];
      }
    } catch (e) {
      this.error = (e as Error).message || t('读取 Git 状态失败', 'Failed to read Git status');
    } finally {
      this.loading = false;
    }
  }

  private async run(label: string, task: () => Promise<string>): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.error = '';
    this.notice = '';
    try {
      const detail = await task();
      this.notice = detail ? label + ' · ' + detail : label + t(' 完成', ' done');
      await this.load();
    } catch (e) {
      this.error = label + t(' 失败：', ' failed: ') + ((e as Error).message || '');
    } finally {
      this.busy = false;
    }
  }

  private files(): GitFile[] {
    return this.status.workingTree?.files ?? [];
  }

  private stacked(action: string, commitMessage?: string, filePaths?: string[]): Promise<string> {
    return this.stream.call('git.runStackedAction', {
      actionId: 'harmony-' + Date.now(), action, cwd: this.cwd,
      expectedBranch: this.status.refName ?? undefined, commitMessage, filePaths
    }).then((raw: Object) => {
      const result = raw as StackedResult;
      const outcome = action === 'push' ? result.push : result.commit;
      return [outcome?.status, outcome?.commit?.commitSha?.slice(0, 8)].filter(Boolean).join(' · ');
    });
  }

  @Builder
  header() {
    Row({ space: 10 }) {
      Text('Git').fontSize(20).fontWeight(FontWeight.Bold).fontColor(ink).layoutWeight(1)
      if (this.loading || this.busy) {
        LoadingProgress().width(20).height(20).color(accent)
      }
      Button({ type: ButtonType.Circle }) {
        Image($r('app.media.ui_refresh')).width(18).height(18)
      }.width(36).height(36).padding(0).backgroundColor(surfaceAlt)
        .accessibilityText(t('刷新', 'Refresh')).enabled(!this.loading && !this.busy).onClick(() => this.load())
      Button(t('关闭', 'Close')).height(34).fontSize(14).fontColor(accent).backgroundColor(surfaceAlt)
        .onClick(() => this.close())
    }.width('100%')
  }

  @Builder
  branchCard() {
    if (this.status) {
      Column({ space: 10 }) {
        Row({ space: 8 }) {
          Column({ space: 2 }) {
            Text(this.status.refName || 'HEAD').fontSize(16).fontWeight(FontWeight.Bold).fontColor(ink)
            Text('↑ ' + (this.status.aheadCount ?? 0) + '   ↓ ' + (this.status.behindCount ?? 0) +
              '   ·   ' + (this.status.workingTree?.files?.length ?? 0) + t(' 个更改', ' changes'))
              .fontSize(12).fontColor(muted)
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          if (this.write) {
            Button(t('拉取', 'Pull')).height(32).fontSize(13).fontColor(accent).backgroundColor(surface)
              .enabled(!this.busy)
              .onClick(() => this.run(t('拉取', 'Pull'), async () => {
                await this.stream.call('vcs.pull', { cwd: this.cwd });
                return '';
              }))
            Button(t('推送', 'Push')).height(32).fontSize(13).fontColor(accent).backgroundColor(surface)
              .enabled(!this.busy)
              .onClick(() => this.run(t('推送', 'Push'), () => this.stacked('push')))
          }
        }.width('100%')
        if (this.write) {
          Row({ space: 8 }) {
            TextInput({ text: this.branch, placeholder: t('新分支名', 'New branch') }).layoutWeight(1)
              .fontColor(ink).backgroundColor(surface).enabled(!this.busy)
              .onChange((value: string) => { this.branch = value; })
            Button(t('新建并切换', 'Create & switch')).height(36).fontSize(13).fontColor(accent)
              .backgroundColor(surface).enabled(!this.busy && !!this.branch.trim())
              .onClick(() => {
                const name = this.branch.trim();
                this.run(t('新建分支', 'Create branch'), async () => {
                  await this.stream.call('vcs.createRef', { cwd: this.cwd, refName: name, switchRef: true });
                  this.branch = '';
                  return name;
                });
              })
          }.width('100%')
        }
      }.width('100%').padding(14).borderRadius(18).backgroundColor(surfaceAlt)
    }
  }

  @Builder
  changesCard() {
    Column({ space: 10 }) {
      Text(t('更改', 'Changes')).fontSize(13).fontWeight(FontWeight.Medium).fontColor(muted)
      if (this.write) {
        Row({ space: 8 }) {
          TextInput({ text: this.message, placeholder: t('提交说明', 'Commit message') }).layoutWeight(1)
            .fontColor(ink).backgroundColor(surface).enabled(!this.busy)
            .onChange((value: string) => { this.message = value; })
          Button(t('全部提交', 'Commit all')).height(36).fontSize(13).fontColor(accent).backgroundColor(surface)
            .enabled(!this.busy && !!this.message.trim())
            .onClick(() => {
              const message = this.message.trim();
              this.run(t('提交', 'Commit'), async () => {
                const detail = await this.stacked('commit', message);
                this.message = '';
                return detail;
              });
            })
        }.width('100%')
      }
      if (!this.files().length) {
        Text(t('工作区没有未提交的更改。', 'No uncommitted changes.')).fontSize(14).fontColor(muted)
      } else {
        Column({ space: 8 }) {
          ForEach(this.files(), (file: GitFile) => {
            Row({ space: 8 }) {
              Text(file.path).fontSize(13).fontColor(ink).layoutWeight(1).maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              if (this.write) {
                Button(t('提交', 'Commit')).height(28).fontSize(12).fontColor(accent).backgroundColor(surface)
                  .enabled(!this.busy && !!this.message.trim())
                  .onClick(() => {
                    const message = this.message.trim();
                    const path = file.path;
                    this.run(t('提交', 'Commit'), async () => {
                      const detail = await this.stacked('commit', message, [path]);
                      this.message = '';
                      return detail;
                    });
                  })
              }
            }.width('100%').padding({ left: 12, right: 12, top: 8, bottom: 8 }).borderRadius(14).backgroundColor(surface)
          }, (file: GitFile) => file.path)
        }.width('100%')
      }
    }.width('100%').padding(14).borderRadius(18).backgroundColor(surfaceAlt).alignItems(HorizontalAlign.Start)
  }

  @Builder
  refsCard() {
    Column({ space: 8 }) {
      Text(t('分支与工作树', 'Branches & worktrees')).fontSize(13).fontWeight(FontWeight.Medium).fontColor(muted)
      ForEach(this.refs, (ref: GitRef) => {
        Row({ space: 8 }) {
          Column({ space: 2 }) {
            Text((ref.current ? '✓ ' : '') + ref.name).fontSize(14).fontColor(ink).maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (ref.worktreePath) {
              Text(ref.worktreePath).fontSize(11).fontColor(muted).maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          if (this.write && !ref.worktreePath && !ref.isRemote && !ref.current) {
            Button(t('切换', 'Switch')).height(28).fontSize(12).fontColor(accent).backgroundColor(surfaceAlt)
              .enabled(!this.busy)
              .onClick(() => {
                const name = ref.name;
                this.run(t('切换分支', 'Switch'), async () => {
                  await this.stream.call('vcs.switchRef', { cwd: this.cwd, refName: name });
                  return name;
                });
              })
          }
        }.width('100%').padding({ left: 12, right: 12, top: 8, bottom: 8 }).borderRadius(14)
        .backgroundColor(surface)
      }, (ref: GitRef) => ref.name + (ref.current ? '*' : ''))
    }.width('100%').padding(14).borderRadius(18).backgroundColor(surfaceAlt).alignItems(HorizontalAlign.Start)
  }

  build() {
    Column({ space: 12 }) {
      this.header()
      if (this.error) {
        Notice({ message: this.error, tone: 'danger' })
      }
      if (this.notice) {
        Notice({ message: this.notice, tone: 'info' })
      }
      Scroll() {
        Column({ space: 12 }) {
          if (this.loading && !this.loaded) {
            Column({ space: 10 }) {
              LoadingProgress().width(28).height(28).color(accent)
              Text(t('正在读取 Git 状态…', 'Loading Git status…')).fontSize(14).fontColor(muted)
            }.width('100%').padding(24).borderRadius(18).backgroundColor(surfaceAlt)
          } else if (this.loaded && !this.status.isRepo) {
            Text(t('该目录不是 Git 仓库。', 'This folder is not a Git repository.'))
              .fontSize(14).fontColor(muted).width('100%').padding(16)
              .borderRadius(18).backgroundColor(surfaceAlt)
          } else if (this.loaded) {
            this.branchCard()
            this.changesCard()
            if (this.refs.length) {
              this.refsCard()
            }
          }
        }.width('100%').padding({ bottom: 24 })
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
    }.width('100%').height('100%').padding({ left: 16, right: 16, top: 16 }).backgroundColor(bg)
  }
}
