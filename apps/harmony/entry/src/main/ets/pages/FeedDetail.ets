import { ShellStream } from '../ShellStream';
import { Markdown } from '../Markdown';
import {
  FeedDetail, FeedRef, feedAction, feedComment, feedDetail, feedReview, feedSetState
} from '../Tools';
import { t } from '../Appearance';
import { Notice } from '../Notice';
import { accent, accentSoft, bg, danger, muted, surface, surfaceAlt, text as ink, track } from '../Theme';

@Component
export struct FeedDetailView {
  @Require stream: ShellStream;
  @Require reference: FeedRef;
  @Require done: () => void;
  @State private info?: FeedDetail = undefined;
  @State private loading: boolean = true;
  @State private busy: boolean = false;
  @State private error: string = '';
  @State private notice: string = '';
  @State private body: string = '';
  private alive: boolean = true;

  aboutToAppear(): void {
    this.load();
  }

  aboutToDisappear(): void {
    this.alive = false;
  }

  private async load(): Promise<void> {
    this.loading = true;
    this.error = '';
    try {
      const info = await feedDetail(this.stream, this.reference);
      if (this.alive) {
        this.info = info;
      }
    } catch (e) {
      if (this.alive) {
        this.error = t('无法加载详情，请检查权限或网络。', 'Could not load details. Check access or network.');
      }
    } finally {
      if (this.alive) {
        this.loading = false;
      }
    }
  }

  private async run(action: () => Promise<void>, message: string): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.error = '';
    this.notice = '';
    try {
      await action();
      if (this.alive) {
        this.notice = message;
        this.body = '';
        await this.load();
      }
    } catch (e) {
      if (this.alive) {
        this.error = t('操作未完成，请检查权限或稍后重试。', 'Action failed. Check access or try again.');
      }
    } finally {
      if (this.alive) {
        this.busy = false;
      }
    }
  }

  private verdictLabel(verdict: string): string {
    if (verdict === 'approve') return t('批准', 'Approve');
    if (verdict === 'request-changes') return t('请求修改', 'Request changes');
    return t('评论', 'Comment');
  }

  private actionLabel(action: string): string {
    if (action === 'merge') return t('合并', 'Merge');
    if (action === 'close') return t('关闭', 'Close');
    if (action === 'reopen') return t('重新打开', 'Reopen');
    if (action === 'ready') return t('标记可评审', 'Mark ready');
    if (action === 'draft') return t('转为草稿', 'Convert to draft');
    return action;
  }

  private confirm(action: string): void {
    const run = (): void => {
      if (this.info) {
        const info = this.info;
        this.run(() => feedAction(this.stream, this.reference, info, action),
          t('已执行：', 'Done: ') + this.actionLabel(action));
      }
    };
    if (action === 'merge') {
      this.getUIContext().showAlertDialog({
        title: t('确认合并？', 'Merge this pull request?'),
        message: t('合并后可能直接进入主分支，请确认检查已通过。', 'This may land changes on the base branch.'),
        primaryButton: { value: t('取消', 'Cancel'), action: () => {} },
        secondaryButton: { value: t('合并', 'Merge'), action: run }
      });
    } else {
      run();
    }
  }

  @Builder
  detailBody(info: FeedDetail) {
    Scroll() {
      Column({ space: 12 }) {
        Text(info.title).fontSize(22).fontWeight(FontWeight.Bold).fontColor(ink)
        Text(info.subtitle).fontSize(14).fontColor(muted)
        ForEach(info.meta, (line: string) => {
          Text(line).fontSize(13).fontColor(muted).copyOption(CopyOptions.LocalDevice)
        }, (line: string) => line)
        if (info.body) {
          Column() {
            Markdown({ source: info.body })
          }.width('100%').padding(14).borderRadius(18).backgroundColor(surfaceAlt).alignItems(HorizontalAlign.Start)
        }
        if (info.states.length) {
          Text(t('状态 ', 'State ')).fontSize(14).fontColor(muted)
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(info.states, (state: string) => {
              Button(state).height(34).fontSize(14).margin({ right: 6, bottom: 6 })
                .fontColor(info.currentState === state ? Color.White : ink)
                .backgroundColor(info.currentState === state ? accent : surfaceAlt)
                .enabled(!this.busy && info.canState && !this.loading)
                .onClick(() => {
                  this.run(() => feedSetState(this.stream, this.reference, state),
                    t('状态已更新', 'State updated'));
                })
            }, (state: string) => state)
          }.width('100%')
        }
        if (info.verdicts.length) {
          Text(t('评审', 'Review')).fontSize(14).fontColor(muted)
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(info.verdicts, (verdict: string) => {
              Button(this.verdictLabel(verdict)).height(36).fontSize(14).margin({ right: 6, bottom: 6 })
                .backgroundColor(verdict === 'approve' ? accent : surfaceAlt)
                .fontColor(verdict === 'approve' ? Color.White : ink)
                .enabled(!this.busy && !this.loading)
                .onClick(() => {
                  if (verdict !== 'approve' && !this.body.trim()) {
                    this.error = t('请先填写评审意见。', 'Write a review comment first.');
                    return;
                  }
                  const text = this.body.trim();
                  const info = this.info;
                  if (info) {
                    this.run(() => feedReview(this.stream, this.reference, info, verdict, text),
                      t('评审已提交', 'Review submitted'));
                  }
                })
            }, (verdict: string) => verdict)
          }.width('100%')
        }
        if (info.actions.length) {
          Text(t('操作', 'Actions')).fontSize(14).fontColor(muted)
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(info.actions.filter((a: string) => ['merge', 'close', 'reopen', 'ready', 'draft'].includes(a)),
              (action: string) => {
                Button(this.actionLabel(action)).height(36).fontSize(14).margin({ right: 6, bottom: 6 })
                  .fontColor(danger).backgroundColor(surfaceAlt).enabled(!this.busy && !this.loading)
                  .onClick(() => this.confirm(action))
              }, (action: string) => action)
          }.width('100%')
        }
        if (info.canComment || info.verdicts.length) {
          TextArea({ text: this.body, placeholder: t('写下评论或评审意见', 'Write a comment or review') })
            .width('100%').constraintSize({ minHeight: 80, maxHeight: 160 }).fontColor(ink)
            .backgroundColor(surfaceAlt).enabled(!this.busy)
            .onChange((value: string) => { this.body = value; })
          if (info.canComment) {
            Button(t('发表评论', 'Comment')).height(38).backgroundColor(accent).fontColor(Color.White)
              .enabled(!this.busy && !!this.body.trim())
              .onClick(() => {
                const text = this.body.trim();
                this.run(() => feedComment(this.stream, this.reference, text), t('评论已发布', 'Comment posted'));
              })
          }
        }
        if (info.url) {
          Hyperlink(info.url, t('在浏览器中查看 ↗', 'Open in browser ↗')).color(accent)
        }
      }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: 28 })
    }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
  }

  build() {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        Text(this.reference.tab === 'issues' ? t('议题详情', 'Issue') : t('拉取请求', 'Pull request'))
          .fontSize(18).fontWeight(FontWeight.Bold).fontColor(ink).layoutWeight(1)
        Button(t('关闭', 'Close')).height(34).fontSize(14).fontColor(accent).backgroundColor(surfaceAlt)
          .onClick(() => { this.done(); })
      }.width('100%')
      if (this.error) {
        Notice({ message: this.error, tone: 'danger' })
      }
      if (this.notice) {
        Notice({ message: this.notice, tone: 'info' })
      }
      if (this.loading) {
        LoadingProgress().width(32).height(32)
      } else if (this.info) {
        this.detailBody(this.info)
      } else if (!this.error) {
        Text(t('暂无详情', 'No details')).fontSize(15).fontColor(muted)
      }
    }.width('100%').height('100%').padding({ left: 20, right: 20, top: 18 }).backgroundColor(bg)
  }
}
