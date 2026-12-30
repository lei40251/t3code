import { t } from '../Appearance';
import { ShellStream } from '../ShellStream';
import { FeedItem, FeedRef, feedCached, workspaceFeed } from '../Tools';
import { FeedDetailView } from './FeedDetail';
import { EmptyState } from '../Notice';
import { accent, muted, surfaceAlt, text as ink, track, warnBg, warnText } from '../Theme';

@Component
export struct Feed {
  @Require stream: ShellStream;
  @Require @Prop @Watch('tabChanged') tab: string;
  @State private state: string = 'open';
  @State private query: string = '';
  @State private rows: FeedItem[] = [];
  @State private loading: boolean = false;
  @State private error: string = '';
  @State private detailOpen: boolean = false;
  @State private reference?: FeedRef = undefined;
  private version: number = 0;

  aboutToAppear(): void { this.refresh(); }
  aboutToDisappear(): void { this.version++; }

  private tabChanged(): void {
    this.query = '';
    this.rows = feedCached(this.stream, this.tab, this.state) ?? [];
    this.refresh();
  }

  private filtered(): FeedItem[] {
    const query = this.query.trim().toLowerCase();
    return this.rows.filter((v: FeedItem) => this.tab === 'usage' || !query ||
      (v.title + v.detail).toLowerCase().includes(query));
  }

  private async refresh(force: boolean = false): Promise<void> {
    const version = ++this.version;
    const cached = feedCached(this.stream, this.tab, this.state);
    if (cached) {
      this.rows = cached;
    }
    this.loading = true;
    this.error = '';
    try {
      const rows = await workspaceFeed(this.stream, this.tab, this.state, force);
      if (this.version === version) this.rows = rows;
    } catch (err) {
      if (this.version === version && !this.rows.length) this.error = (err as Error).message;
    } finally {
      if (this.version === version) this.loading = false;
    }
  }

  @Builder
  detailSheet() {
    if (this.reference) {
      FeedDetailView({ stream: this.stream, reference: this.reference, done: () => {
        this.detailOpen = false;
        this.refresh(true);
      } })
    }
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        if (this.tab !== 'usage') {
          Search({ value: this.query, placeholder: t('搜索当前列表', 'Search this list') })
            .height(40).layoutWeight(1).backgroundColor(surfaceAlt).onChange((s: string) => { this.query = s; })
          Button(this.state === 'open' ? t('开放中', 'Open') : t('全部', 'All')).fontSize(14)
            .backgroundColor(surfaceAlt).fontColor(ink).onClick(() => {
              this.state = this.state === 'open' ? 'all' : 'open';
              this.rows = feedCached(this.stream, this.tab, this.state) ?? [];
              this.refresh();
            })
        } else {
          Text(t('订阅额度', 'Subscription limits')).fontSize(16).fontColor(muted).layoutWeight(1)
        }
        if (this.loading && this.rows.length) {
          LoadingProgress().width(20).height(20).color(accent)
        }
        Button({ type: ButtonType.Circle }) {
          Image($r('app.media.ui_refresh')).width(20).height(20)
        }.width(40).height(40).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText(t('刷新', 'Refresh')).onClick(() => this.refresh(true))
      }.width('100%')
      if (this.loading && !this.rows.length) {
        Column() {
          LoadingProgress().width(32).height(32)
        }.width('100%').padding({ top: 48 })
      } else if (!this.loading && this.error && !this.rows.length) {
        EmptyState({ title: t('加载失败', 'Could not load'), detail: this.error,
          actionLabel: t('重试', 'Retry'), onAction: () => { this.refresh(true); } })
      } else if (!this.rows.length) {
        EmptyState({ title: this.tab === 'issues' ? t('暂无议题', 'No issues') :
          this.tab === 'usage' ? t('暂无额度信息', 'No limits yet') : t('暂无拉取请求', 'No pull requests'),
          detail: t('这里会显示与当前项目关联的内容。', 'Items linked to this project will appear here.') })
      } else if (!this.filtered().length) {
        EmptyState({ title: t('没有匹配的结果', 'No matches'),
          detail: t('换个关键词试试。', 'Try a different keyword.') })
      }
      List({ space: 8 }) {
        ForEach(this.filtered(), (item: FeedItem) => {
          ListItem() {
            if (item.error) {
              Row({ space: 10 }) {
                Column().width(7).height(7).borderRadius(4).backgroundColor(warnText).margin({ top: 7 })
                Column({ space: 3 }) {
                  Text(item.title).fontSize(14).fontWeight(FontWeight.Medium).fontColor(warnText)
                  Text(item.detail).fontSize(13).lineHeight(18).fontColor(warnText).maxLines(3)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              }.width('100%').alignItems(VerticalAlign.Top).padding(14).borderRadius(18).backgroundColor(warnBg)
            } else {
              Column({ space: 8 }) {
                Text(item.title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(ink)
                if (item.percent !== undefined) {
                  Progress({ value: item.percent, total: 100 }).width('100%').color(accent).backgroundColor(track)
                }
                Text(item.detail).fontSize(13).fontColor(muted)
                if (item.url) {
                  Hyperlink(item.url, t('查看详情 ↗', 'View details ↗')).color(accent)
                }
              }.width('100%').alignItems(HorizontalAlign.Start).padding(16).borderRadius(22).backgroundColor(surfaceAlt)
              .onClick(() => {
                if (item.ref) {
                  this.reference = item.ref;
                  this.detailOpen = true;
                }
              })
            }
          }
        }, (v: FeedItem, i: number) => String(i) + v.title + v.detail)
      }.width('100%').layoutWeight(1).scrollBar(BarState.Off)
    }.width('100%').layoutWeight(1)
    .bindSheet($$this.detailOpen, this.detailSheet(), { height: '92%' })
  }
}
