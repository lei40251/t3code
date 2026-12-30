import { t } from '../Appearance';
import { ShellStream } from '../ShellStream';
import { T3Client } from '../T3Client';
import {
  UsageData, UsageExternalLink, UsageLimitPool, UsageLimitWindow, UsageModel, UsagePoint,
  UsagePoolAccount, UsagePoolColumn, UsagePoolWindow, UsageProvider, UsageProviderValue,
  UsageQuotaAccount, UsageQuotaGroup, loadUsage, usageCached
} from '../Tools';
import { accent, bg, danger, muted, surface, surfaceAlt, text as ink, track, warnBg, warnText } from '../Theme';

interface ViewOption {
  id: string;
  label: string;
}

interface WindowOption {
  id: number;
  label: string;
}

interface MetricCellData {
  label: string;
  value: string;
  detail: string;
}

interface Segment {
  label: string;
  value: number;
  color: string;
}

@Component
export struct Usage {
  @Require stream: ShellStream;
  @Require client: T3Client;
  reauth: () => void = () => {};
  @State private view: string = 'cost';
  @State private days: number = 30;
  @State private data?: UsageData = undefined;
  @State private loading: boolean = true;
  @State private updating: boolean = false;
  @State private error: string = '';
  @State private now: number = Date.now();
  @State private showUsed: boolean = false;
  @State private revealed: string[] = [];
  private alive: boolean = true;
  private tick: number = -1;
  private requestId: number = 0;

  aboutToAppear(): void {
    this.now = Date.now();
    this.tick = setInterval(() => {
      this.now = Date.now();
    }, 60000);
    const cached = usageCached(this.stream, this.days);
    if (cached) {
      this.data = cached;
      this.loading = false;
      this.refresh(false);
    } else {
      this.refresh(false);
    }
  }

  aboutToDisappear(): void {
    this.alive = false;
    this.requestId++;
    clearInterval(this.tick);
  }

  private async refresh(force: boolean = false): Promise<void> {
    const id = ++this.requestId;
    this.error = '';
    if (!this.data) {
      this.loading = true;
    } else {
      this.updating = true;
    }
    try {
      const next = await loadUsage(this.stream, this.days, force);
      if (!this.alive || id !== this.requestId) return;
      this.data = next;
    } catch (err) {
      if (!this.alive || id !== this.requestId) return;
      if (!this.data) this.error = (err as Error).message || t('无法加载用量', 'Could not load usage');
    } finally {
      if (this.alive && id === this.requestId) {
        this.loading = false;
        this.updating = false;
      }
    }
  }

  private selectDays(days: number): void {
    if (this.days === days) return;
    this.days = days;
    const cached = usageCached(this.stream, days);
    this.data = cached;
    this.loading = !cached;
    this.refresh(false);
  }

  private views(): ViewOption[] {
    return [
      { id: 'cost', label: t('费用', 'Cost') },
      { id: 'tokens', label: t('Tokens', 'Tokens') },
      { id: 'limits', label: t('额度', 'Limits') }
    ];
  }

  private windows(): WindowOption[] {
    return [
      { id: 1, label: t('24小时', '24h') },
      { id: 7, label: t('7天', '7d') },
      { id: 30, label: t('30天', '30d') },
      { id: 90, label: t('90天', '90d') }
    ];
  }

  private formatUsd(value: number): string {
    return '$' + value.toFixed(2);
  }

  private formatTokens(value: number): string {
    const abs = Math.abs(Math.round(value));
    if (abs < 1000) return String(abs);
    const suffixes: string[] = ['K', 'M', 'B', 'T'];
    let unit = 0;
    while (Math.abs(value) / Math.pow(1000, unit + 1) >= 999.5 && unit < 3) unit++;
    const scaled = Math.abs(value) / Math.pow(1000, unit + 1);
    const digits = scaled >= 100 ? 0 : scaled >= 10 ? 1 : 2;
    const factor = Math.pow(10, 3 * (unit + 1) - digits);
    const rounded = Math.sign(value) * Math.round(Math.abs(value) / factor) / Math.pow(10, digits);
    let text = rounded.toFixed(digits);
    if (text.indexOf('.') >= 0) {
      while (text.endsWith('0')) text = text.slice(0, -1);
      if (text.endsWith('.')) text = text.slice(0, -1);
    }
    return text + suffixes[unit];
  }

  private formatCount(value: number): string {
    const n = Math.round(value);
    const raw = String(n);
    let out = '';
    for (let i = 0; i < raw.length; i++) {
      if (i > 0 && (raw.length - i) % 3 === 0) out += ',';
      out += raw.charAt(i);
    }
    return out;
  }

  private formatShare(share: number): string {
    const pct = share * 100;
    if (pct > 0 && pct < 0.05) return '<0.1%';
    if (pct < 100 && pct > 99.95) return '>99.9%';
    const rounded = Math.round(pct * 10) / 10;
    return (rounded % 1 === 0 ? String(rounded) : rounded.toFixed(1)) + '%';
  }

  private hasDiagnostics(): boolean {
    return this.client.hasScope('diagnostics:read');
  }

  private summarySub(): string {
    const d = this.data;
    if (!d) return '';
    const sessions = this.formatCount(d.sessions) + (d.sessions === 1 ? t(' 个会话', ' session') : t(' 个会话', ' sessions'));
    if (this.view === 'tokens') {
      return sessions + ' · ' + this.formatCount(d.totalTokens) + t(' tokens', ' tokens');
    }
    return sessions + ' · ' + t('API 估算', 'API estimate');
  }

  private providerRows(): UsageProvider[] {
    const d = this.data;
    if (!d) return [];
    const tokens = this.view === 'tokens';
    return d.providers.slice().sort((a: UsageProvider, b: UsageProvider) =>
      tokens ? b.totalTokens - a.totalTokens || b.costUsd - a.costUsd : b.costUsd - a.costUsd || b.totalTokens - a.totalTokens);
  }

  private modelRows(): UsageModel[] {
    const d = this.data;
    if (!d) return [];
    const tokens = this.view === 'tokens';
    return d.models.slice().sort((a: UsageModel, b: UsageModel) =>
      tokens ? b.totalTokens - a.totalTokens || b.costUsd - a.costUsd : b.costUsd - a.costUsd || b.totalTokens - a.totalTokens);
  }

  private metricValue(value: UsageProviderValue): number {
    return this.view === 'tokens' ? value.totalTokens : value.costUsd;
  }

  private maxMetric(): number {
    const d = this.data;
    if (!d) return 0;
    let max = 0;
    for (const point of d.points) {
      const total = this.view === 'tokens' ? point.totalTokens : point.costUsd;
      if (total > max) max = total;
    }
    return max;
  }

  private barHeight(value: UsageProviderValue): number {
    const max = this.maxMetric();
    if (max <= 0) return 0;
    const v = this.metricValue(value);
    if (v <= 0) return 0;
    return Math.max(1, (v / max) * 126);
  }

  private segmentsFor(point: UsagePoint): UsageProviderValue[] {
    return point.values.filter((v: UsageProviderValue) => this.metricValue(v) > 0);
  }

  private hasActivity(): boolean {
    const d = this.data;
    return !!d && (d.totalTokens > 0 || d.costUsd > 0);
  }

  private periodLabel(): string {
    const d = this.data;
    if (!d) return '';
    if (this.view === 'cost') {
      return d.isHourly ? t('每小时费用', 'Hourly cost') : t('每日费用', 'Daily cost');
    }
    return d.isHourly ? t('每小时处理 tokens', 'Hourly processed tokens') : t('每日处理 tokens', 'Daily processed tokens');
  }

  private axisLabel(key: string, hourly: boolean): string {
    if (!key) return '';
    if (hourly) {
      const date = new Date(key);
      const h = date.getHours();
      return (h < 10 ? '0' : '') + h + ':00';
    }
    return key.slice(5).replace('-', '/');
  }

  private axisStart(): string {
    const d = this.data;
    if (!d || !d.points.length) return '';
    return this.axisLabel(d.points[0].key, d.isHourly);
  }

  private axisEnd(): string {
    const d = this.data;
    if (!d || !d.points.length) return '';
    return this.axisLabel(d.points[d.points.length - 1].key, d.isHourly);
  }

  private metrics(): MetricCellData[] {
    const d = this.data;
    if (!d) return [];
    const tot = d.totals;
    const active = tot.activePeriods;
    const avg = active > 0 ? tot.totalTokens / active : 0;
    const avgDetail = active > 0 ?
      this.formatTokens(avg) + (d.isHourly ? t(' / 活跃小时', ' / active hour') : t(' / 活跃天', ' / active day')) :
      t('无活动', 'No activity');
    let savings = '—';
    if (tot.cacheSavingsStatus === 'complete') savings = this.formatUsd(tot.cacheSavingsUsd);
    else if (tot.cacheSavingsStatus === 'partial') savings = '≥ ' + this.formatUsd(tot.cacheSavingsUsd);
    const savingsDetail = tot.cacheSavingsStatus === 'complete' && tot.costUsd > 0 ?
      (tot.cacheSavingsUsd / tot.costUsd).toFixed(1) + t('x 原始成本', 'x raw cost') :
      t('对比完整输入价格', 'vs full input rates');
    const observed = tot.uncachedInputTokens + tot.cachedInputTokens;
    const cachedShare = observed === 0 ? 0 : tot.cachedInputTokens / observed;
    const thinking = Math.min(tot.outputTokens, tot.reasoningTokens);
    const reasoningDetail = thinking > 0 ?
      t('含 ', 'incl. ') + this.formatTokens(thinking) + t(' 推理', ' reasoning') :
      t('输出 tokens', 'Output tokens');
    const out: MetricCellData[] = [
      { label: t('处理 tokens', 'Processed tokens'), value: this.formatTokens(tot.totalTokens), detail: avgDetail },
      { label: t('缓存节省', 'Cache savings'), value: savings, detail: savingsDetail },
      {
        label: t('缓存输入', 'Cached input'), value: this.formatTokens(tot.cachedInputTokens),
        detail: this.formatShare(cachedShare) + t(' 的已观测输入', ' of observed input')
      },
      {
        label: t('未缓存输入', 'Uncached input'), value: this.formatTokens(tot.uncachedInputTokens),
        detail: this.formatTokens(tot.cacheCreationTokens) + t(' tokens 写入缓存', ' tokens written to cache')
      },
      { label: t('输出', 'Output'), value: this.formatTokens(tot.outputTokens), detail: reasoningDetail },
      {
        label: t('未定价', 'Unpriced'), value: this.formatShare(tot.unpricedShare),
        detail: t('记录，不计入费用', 'of records, excluded from cost')
      }
    ];
    return out;
  }

  private typeSegments(): Segment[] {
    const d = this.data;
    if (!d) return [];
    const tokens = this.view === 'tokens';
    const tot = d.totals;
    const thinking = Math.min(tot.outputTokens, tot.reasoningTokens);
    const otherOutput = tot.outputTokens - thinking;
    const segments: Segment[] = [
      { label: t('输入', 'Input'), value: tokens ? tot.uncachedInputTokens : tot.category.input, color: '#3B82F6' },
      { label: t('缓存读取', 'Cache read'), value: tokens ? tot.cachedInputTokens : tot.category.cacheRead, color: '#22C55E' },
      { label: t('缓存写入', 'Cache write'), value: tokens ? tot.cacheCreationTokens : tot.category.cacheWrite, color: '#EAB308' },
      { label: t('思考', 'Thinking'), value: tokens ? thinking : 0, color: '#A855F7' },
      {
        label: tokens && thinking > 0 ? t('其他输出', 'Other output') : t('输出', 'Output'),
        value: tokens ? otherOutput : tot.category.output, color: '#F97316'
      },
      {
        label: t('其他', 'Other'),
        value: !tokens && tot.category.unsplit >= 0.005 ? tot.category.unsplit : 0, color: '#94A3B8'
      }
    ];
    return segments.filter((seg: Segment) => seg.value > 0);
  }

  private speedSegments(): Segment[] {
    const d = this.data;
    if (!d) return [];
    const speed = d.totals.speed;
    const segments: Segment[] = [
      { label: t('标准', 'Standard'), value: speed.standard, color: '#64748B' },
      { label: t('快速', 'Fast'), value: speed.fast, color: '#F59E0B' },
      { label: t('极速', 'Ultrafast'), value: speed.ultrafast, color: '#EF4444' }
    ];
    return segments.filter((seg: Segment) => seg.value > 0);
  }

  private speedAside(): string {
    const d = this.data;
    if (!d) return '';
    return this.formatUsd(d.totals.speed.premium) + t(' 溢价', ' premium');
  }

  private shareText(share: number): string {
    return this.formatShare(share);
  }

  private maskedEmail(key: string, email: string): string {
    return this.revealed.includes(key) ? email : '••••••@••••••';
  }

  private toggleReveal(key: string): void {
    if (this.revealed.includes(key)) {
      this.revealed = this.revealed.filter((item: string) => item !== key);
    } else {
      this.revealed = this.revealed.concat(key);
    }
  }

  private limitColor(color: string, remaining: number): string {
    if (remaining <= 10) return '#EF4444';
    if (remaining <= 30) return '#F59E0B';
    return color || '#3B82F6';
  }

  private quotaText(usedPercent: number, remainingPercent: number): string {
    const pct = this.showUsed ? usedPercent : remainingPercent;
    return pct + (this.showUsed ? t('% 已用', '% used') : t('% 剩余', '% left'));
  }

  private windowQuotaText(window: UsagePoolWindow): string {
    return this.quotaText(window.usedPercent, window.remainingPercent);
  }

  private columnQuotaText(column: UsagePoolColumn): string {
    return this.quotaText(column.usedPercent, column.remainingPercent);
  }

  private quotaWindowText(window: UsageLimitWindow): string {
    const used = Math.max(0, Math.min(100, Math.round(window.usedPercent)));
    const base = this.quotaText(used, 100 - used);
    const reset = this.resetText(window);
    return reset ? base + ' · ' + reset : base;
  }

  private windowFill(window: UsagePoolWindow): string {
    return (this.showUsed ? window.usedPercent : window.remainingPercent) + '%';
  }

  private columnFill(column: UsagePoolColumn): string {
    return (this.showUsed ? column.usedPercent : column.remainingPercent) + '%';
  }

  private tickPercent(window: UsagePoolWindow): number {
    if (window.paceRemainingPercent < 0) return -1;
    const pct = this.showUsed ? 100 - window.paceRemainingPercent : window.paceRemainingPercent;
    return Math.max(0, Math.min(100, pct));
  }

  private paceLabel(pace: string): string {
    if (pace === 'ahead') return t('快于时间进度', 'Ahead of pace');
    if (pace === 'under') return t('慢于时间进度', 'Under pace');
    if (pace === 'on') return t('与时间进度持平', 'On pace');
    return '';
  }

  private resetTextAt(resetsAt: string): string {
    if (!resetsAt) return '';
    const at = Date.parse(resetsAt);
    if (Number.isNaN(at)) return '';
    const ms = at - this.now;
    if (ms <= 0) return t('即将重置', 'Resets now');
    if (ms < 60000) return t('不到 1 分钟重置', 'Resets in <1m');
    const minutes = Math.round(ms / 60000);
    if (minutes < 60) return minutes + t(' 分钟后重置', 'm until reset');
    const totalHours = Math.floor(minutes / 60);
    const mins = minutes % 60;
    if (totalHours < 24) {
      return totalHours + t(' 小时 ', 'h ') + mins + t(' 分后重置', 'm until reset');
    }
    const days = Math.floor(totalHours / 24);
    const hours = totalHours % 24;
    return days + t(' 天 ', 'd ') + hours + t(' 小时后重置', 'h until reset');
  }

  private resetText(window: UsageLimitWindow): string {
    return this.resetTextAt(window.resetsAt);
  }

  private poolInitial(pool: UsageLimitPool): string {
    return pool.label ? pool.label.charAt(0).toUpperCase() : '';
  }

  private accountSubtitle(pool: UsageLimitPool, account: UsagePoolAccount): string {
    if (account.displayName && account.displayName !== pool.label) return account.displayName;
    if (account.email) return this.maskedEmail(account.key, account.email);
    return '';
  }

  private columnTitle(pool: UsageLimitPool, column: UsagePoolColumn): string {
    if (column.displayName && column.displayName !== pool.label) return column.displayName;
    if (column.email) return this.maskedEmail(column.key, column.email);
    return pool.label;
  }

  @Builder
  sectionLabel(title: string) {
    Text(title).fontSize(13).fontWeight(FontWeight.Medium).fontColor(muted)
      .width('100%').padding({ left: 4 })
  }

  @Builder
  topBar() {
    Row({ space: 8 }) {
      Row() {
        ForEach(this.views(), (option: ViewOption) => {
          Button(option.label).layoutWeight(1).height(34).fontSize(14).padding(0)
            .fontColor(this.view === option.id ? Color.White : ink)
            .backgroundColor(this.view === option.id ? accent : Color.Transparent)
            .borderRadius(17).onClick(() => { this.view = option.id; })
        }, (option: ViewOption) => option.id)
      }.layoutWeight(1).height(40).padding(3).backgroundColor(surfaceAlt).borderRadius(20)
      if (this.updating) {
        LoadingProgress().width(20).height(20).color(accent)
      }
      Button({ type: ButtonType.Circle }) {
        Image($r('app.media.ui_refresh')).width(19).height(19)
      }.width(40).height(40).padding(0).backgroundColor(surfaceAlt)
        .accessibilityText(t('刷新', 'Refresh')).enabled(!this.updating && !this.loading)
        .onClick(() => this.refresh(true))
    }.width('100%')
  }

  @Builder
  windowBar() {
    Row({ space: 6 }) {
      ForEach(this.windows(), (option: WindowOption) => {
        Button(option.label).layoutWeight(1).height(30).fontSize(12).padding(0)
          .fontColor(this.days === option.id ? ink : muted)
          .backgroundColor(this.days === option.id ? surface : Color.Transparent)
          .border({ color: this.days === option.id ? track : Color.Transparent, width: 1 })
          .borderRadius(15).onClick(() => this.selectDays(option.id))
      }, (option: WindowOption) => String(option.id))
    }.width('100%').padding(3).borderRadius(17).backgroundColor(surfaceAlt)
  }

  @Builder
  chart() {
    Row({ space: this.data && this.data.points.length > 60 ? 0 : 1 }) {
      ForEach(this.data ? this.data.points : [], (point: UsagePoint) => {
        Column() {
          ForEach(this.segmentsFor(point), (value: UsageProviderValue) => {
            Column().width('100%').height(this.barHeight(value)).backgroundColor(value.color)
          }, (value: UsageProviderValue) => value.provider)
        }.layoutWeight(1).height(126).justifyContent(FlexAlign.End).clip(true)
        .borderRadius({ topLeft: 3, topRight: 3 })
      }, (point: UsagePoint) => point.key)
    }.width('100%').height(126).alignItems(VerticalAlign.Bottom)
  }

  @Builder
  providerRow(item: UsageProvider) {
    Row({ space: 10 }) {
      Column().width(10).height(10).borderRadius(5).backgroundColor(item.color)
      Column({ space: 2 }) {
        Text(item.label).fontSize(15).fontWeight(FontWeight.Medium).fontColor(ink).maxLines(1)
        Text(this.shareText(this.view === 'tokens' ? item.tokenShare : item.costShare) + ' · ' +
          this.formatCount(item.sessions) + t(' 个会话', ' sessions'))
          .fontSize(12).fontColor(muted).maxLines(1)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Column({ space: 2 }) {
        Text(this.view === 'cost' ? this.formatUsd(item.costUsd) : this.formatTokens(item.totalTokens))
          .fontSize(15).fontWeight(FontWeight.Medium).fontColor(ink)
        Text(this.view === 'cost' ? this.formatTokens(item.totalTokens) + ' tokens' : this.formatUsd(item.costUsd))
          .fontSize(12).fontColor(muted)
      }.alignItems(HorizontalAlign.End)
    }.width('100%')
  }

  @Builder
  summaryCard() {
    Column({ space: 12 }) {
      Column({ space: 2 }) {
        Text(this.view === 'cost' ? this.formatUsd(this.data ? this.data.costUsd : 0) :
          this.formatTokens(this.data ? this.data.totalTokens : 0))
          .fontSize(34).fontWeight(FontWeight.Bold).fontColor(ink)
        Text(this.summarySub()).fontSize(13).fontColor(muted)
      }.width('100%').alignItems(HorizontalAlign.Start)
      Row() {
        Text(this.periodLabel()).fontSize(13).fontWeight(FontWeight.Medium).fontColor(ink).layoutWeight(1)
      }.width('100%')
      if (this.hasActivity()) {
        this.chart()
      } else {
        Column() {
          Text(t('所选时间范围内没有活动。', 'No activity in this window.')).fontSize(14).fontColor(muted)
        }.width('100%').height(126).justifyContent(FlexAlign.Center)
      }
      Row() {
        Text(this.axisStart()).fontSize(11).fontColor(muted).layoutWeight(1)
        Text(this.axisEnd()).fontSize(11).fontColor(muted)
      }.width('100%')
      if (this.providerRows().length) {
        Column({ space: 12 }) {
          ForEach(this.providerRows(), (item: UsageProvider) => {
            this.providerRow(item)
          }, (item: UsageProvider) => item.provider)
        }.width('100%')
      }
    }.width('100%').padding(16).borderRadius(24).backgroundColor(surfaceAlt)
  }

  @Builder
  totalsCard() {
    Column({ space: 8 }) {
      this.sectionLabel(t('总计', 'Totals'))
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(this.metrics(), (cell: MetricCellData) => {
          Column({ space: 3 }) {
            Text(cell.label).fontSize(12).fontColor(muted)
            Text(cell.value).fontSize(20).fontWeight(FontWeight.Medium).fontColor(ink)
            Text(cell.detail).fontSize(11).fontColor(muted).maxLines(2)
          }.width('50%').padding({ left: 8, right: 8, top: 6, bottom: 10 }).alignItems(HorizontalAlign.Start)
        }, (cell: MetricCellData) => cell.label)
      }.width('100%').padding({ left: 8, right: 8, top: 6, bottom: 6 })
      .borderRadius(24).backgroundColor(surfaceAlt)
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  shareBar(label: string, aside: string, segments: Segment[], money: boolean) {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text(label).fontSize(13).fontColor(muted).layoutWeight(1)
        if (aside) {
          Text(aside).fontSize(12).fontColor(muted)
        }
      }.width('100%')
      Row() {
        ForEach(segments, (seg: Segment) => {
          Column().height(8).layoutWeight(seg.value).backgroundColor(seg.color)
        }, (seg: Segment) => seg.label)
      }.width('100%').height(8).borderRadius(4).clip(true)
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(segments, (seg: Segment) => {
          Row({ space: 5 }) {
            Column().width(8).height(8).borderRadius(4).backgroundColor(seg.color)
            Text(seg.label).fontSize(12).fontColor(muted)
            Text(money ? this.formatUsd(seg.value) : this.formatTokens(seg.value))
              .fontSize(12).fontColor(ink).fontWeight(FontWeight.Medium)
          }.margin({ right: 12, bottom: 6 })
        }, (seg: Segment) => seg.label)
      }.width('100%')
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  breakdownCard() {
    Column({ space: 8 }) {
      if (this.view === 'tokens') {
        this.sectionLabel(t('Tokens', 'Tokens'))
        Column({ space: 16 }) {
          if (this.typeSegments().length) {
            this.shareBar(t('按类型', 'By type'), '', this.typeSegments(), false)
          }
        }.width('100%').padding(16).borderRadius(24).backgroundColor(surfaceAlt)
      } else {
        this.sectionLabel(t('费用', 'Cost'))
        Column({ space: 16 }) {
          if (this.typeSegments().length) {
            this.shareBar(t('按类型', 'By type'), '', this.typeSegments(), true)
          }
          if (this.speedSegments().length) {
            this.shareBar(t('按速度', 'By speed'), this.speedAside(), this.speedSegments(), true)
          }
        }.width('100%').padding(16).borderRadius(24).backgroundColor(surfaceAlt)
      }
    }.width('100%')
  }

  @Builder
  modelRow(item: UsageModel) {
    Row({ space: 10 }) {
      Column().width(10).height(10).borderRadius(5).backgroundColor(item.color)
      Column({ space: 2 }) {
        Text(item.model).fontSize(14).fontWeight(FontWeight.Medium).fontColor(ink).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(item.providerLabel + ' · ' +
          this.shareText(this.view === 'tokens' ? item.tokenShare : item.costShare))
          .fontSize(12).fontColor(muted).maxLines(1)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Column({ space: 2 }) {
        Text(item.unpriced && this.view === 'cost' ? t('未定价', 'Unpriced') :
          (this.view === 'cost' ? this.formatUsd(item.costUsd) : this.formatTokens(item.totalTokens)))
          .fontSize(14).fontWeight(FontWeight.Medium).fontColor(ink)
        Text(this.view === 'cost' ? this.formatTokens(item.totalTokens) + ' tokens' :
          (item.unpriced ? t('未定价', 'Unpriced') : this.formatUsd(item.costUsd)))
          .fontSize(12).fontColor(muted)
      }.alignItems(HorizontalAlign.End)
    }.width('100%')
  }

  @Builder
  modelsCard() {
    Column({ space: 8 }) {
      this.sectionLabel(t('按模型', 'By model'))
      Column({ space: 12 }) {
        ForEach(this.modelRows(), (item: UsageModel) => {
          this.modelRow(item)
        }, (item: UsageModel) => item.provider + ':' + item.model)
      }.width('100%').padding(16).borderRadius(24).backgroundColor(surfaceAlt)
    }.width('100%')
  }

  @Builder
  usageView() {
    if (this.data && this.data.usageError) {
      if (this.hasDiagnostics()) {
        Text(t('无法读取用量：', 'Could not read usage: ') + this.data.usageError)
          .fontSize(13).fontColor(danger).width('100%')
      } else {
        Column({ space: 10 }) {
          Text(t('当前登录会话缺少“查看诊断和用量”的权限，无法读取费用和 Tokens。重新登录并连接这台电脑即可更新授权；额度不受影响。',
            'This session lacks permission to read diagnostics and usage. Sign in and connect this computer again to update the grant. Limits still work.'))
            .fontSize(13).lineHeight(19).fontColor(muted).width('100%')
          Button(t('重新登录授权', 'Authorize again')).height(34).fontSize(13).fontColor(Color.White)
            .backgroundColor(accent).padding({ left: 14, right: 14 })
            .onClick(() => { this.reauth(); })
        }.width('100%').padding(14).borderRadius(24).backgroundColor(surfaceAlt).alignItems(HorizontalAlign.Start)
      }
    }
    if (this.error) {
      Text(this.error).fontSize(13).fontColor(danger).width('100%')
    }
    this.summaryCard()
    this.totalsCard()
    if (this.hasActivity()) {
      this.breakdownCard()
    }
    if (this.modelRows().length) {
      this.modelsCard()
    }
    if (this.data && this.data.warnings.length) {
      Column({ space: 4 }) {
        ForEach(this.data.warnings, (warning: string) => {
          Text(warning).fontSize(12).fontColor(muted)
        }, (warning: string, index: number) => String(index) + warning)
      }.width('100%')
    }
  }

  @Builder
  singleAccountLine(pool: UsageLimitPool, account: UsagePoolAccount) {
    if (account.displayName && account.displayName !== pool.label) {
      Row({ space: 8 }) {
        Text(account.displayName).fontSize(13).fontColor(muted).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (account.email) {
          Text(this.maskedEmail(account.key, account.email)).fontSize(12).fontColor(muted)
            .onClick(() => this.toggleReveal(account.key))
        }
      }.width('100%')
    } else if (account.email) {
      Text(this.maskedEmail(account.key, account.email)).fontSize(12).fontColor(muted)
        .onClick(() => this.toggleReveal(account.key))
    }
  }

  @Builder
  limitBar(pool: UsageLimitPool, window: UsagePoolWindow) {
    Stack({ alignContent: Alignment.Center }) {
      Row() {
        Row().width(this.windowFill(window)).height(8).borderRadius(4)
          .backgroundColor(this.limitColor(pool.color, window.remainingPercent))
      }.width('100%').height(8).backgroundColor(track).borderRadius(4)
      if (this.tickPercent(window) >= 0) {
        Row() {
          Blank().layoutWeight(Math.max(0.02, this.tickPercent(window)))
          Column().width(2).height(14).backgroundColor(ink).borderRadius(1)
          Blank().layoutWeight(Math.max(0.02, 100 - this.tickPercent(window)))
        }.width('100%').height(14)
      }
    }.width('100%').height(14)
  }

  @Builder
  singleWindow(pool: UsageLimitPool, window: UsagePoolWindow) {
    Column({ space: 6 }) {
      Row({ space: 6 }) {
        Text(window.label).fontSize(14).fontColor(ink).layoutWeight(1).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.windowQuotaText(window)).fontSize(14).fontWeight(FontWeight.Medium).fontColor(ink)
      }.width('100%')
      this.limitBar(pool, window)
      if (this.paceLabel(window.pace) || this.resetTextAt(window.resetsAt)) {
        Row({ space: 8 }) {
          Text(this.paceLabel(window.pace)).fontSize(11).fontColor(muted).layoutWeight(1)
          Text(this.resetTextAt(window.resetsAt)).fontSize(11).fontColor(muted)
        }.width('100%')
      }
    }.width('100%')
  }

  @Builder
  legendRow(pool: UsageLimitPool, column: UsagePoolColumn, index: number) {
    Row({ space: 8 }) {
      Column() {
        Text(String(index + 1)).fontSize(11).fontWeight(FontWeight.Medium).fontColor(ink)
      }.width(20).height(20).borderRadius(6).backgroundColor(surface)
      .border({ width: 1, color: this.limitColor(column.color || pool.color, column.remainingPercent) })
      .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
      Column({ space: 2 }) {
        Text(this.columnTitle(pool, column)).fontSize(14).fontColor(ink).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .onClick(() => this.toggleReveal(column.key))
        if (this.resetTextAt(column.resetsAt)) {
          Text(this.resetTextAt(column.resetsAt)).fontSize(11).fontColor(muted)
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Column({ space: 2 }) {
        Text(this.columnQuotaText(column)).fontSize(14).fontWeight(FontWeight.Medium).fontColor(ink)
        if (column.credits > 0) {
          Text(t('重置 ×', 'Reset ×') + column.credits).fontSize(11).fontColor(muted)
        }
      }.alignItems(HorizontalAlign.End)
    }.width('100%')
  }

  @Builder
  pooledWindow(pool: UsageLimitPool, window: UsagePoolWindow) {
    Column({ space: 8 }) {
      Row({ space: 6 }) {
        Text(window.label).fontSize(14).fontColor(ink).layoutWeight(1).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.windowQuotaText(window)).fontSize(14).fontWeight(FontWeight.Medium).fontColor(ink)
      }.width('100%')
      Row({ space: 4 }) {
        ForEach(window.columns, (column: UsagePoolColumn) => {
          Row() {
            if (column.hasWindow) {
              Row().width(this.columnFill(column)).height(8).borderRadius(3)
                .backgroundColor(this.limitColor(column.color || pool.color, column.remainingPercent))
            }
          }.layoutWeight(1).height(8).backgroundColor(track).borderRadius(4)
        }, (column: UsagePoolColumn) => column.key)
      }.width('100%').height(8)
      if (this.paceLabel(window.pace)) {
        Text(this.paceLabel(window.pace)).fontSize(11).fontColor(muted).width('100%')
      }
      Column({ space: 10 }) {
        ForEach(window.columns, (column: UsagePoolColumn, index: number) => {
          if (column.hasWindow) {
            this.legendRow(pool, column, index)
          }
        }, (column: UsagePoolColumn) => column.key)
      }.width('100%')
    }.width('100%')
  }

  @Builder
  poolCard(pool: UsageLimitPool) {
    Column({ space: 14 }) {
      Row({ space: 10 }) {
        Column() {
          Text(this.poolInitial(pool)).fontSize(13).fontWeight(FontWeight.Bold).fontColor(Color.White)
        }.width(28).height(28).borderRadius(8).backgroundColor(pool.color)
        .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
        Column({ space: 3 }) {
          Row({ space: 6 }) {
            Text(pool.label).fontSize(16).fontWeight(FontWeight.Medium).fontColor(ink)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            if (pool.accounts.length === 1 && pool.accounts[0].plan) {
              Text(pool.accounts[0].plan).fontSize(11).fontColor(ink)
                .padding({ left: 8, right: 8, top: 2, bottom: 2 })
                .backgroundColor(track).borderRadius(10)
            }
          }.width('100%')
          if (pool.accounts.length === 1) {
            this.singleAccountLine(pool, pool.accounts[0])
          } else {
            Text(pool.accounts.length + t(' 个账号', ' accounts')).fontSize(12).fontColor(muted)
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (pool.accounts.length === 1 && pool.accounts[0].credits > 0) {
          Text(t('重置 ×', 'Reset ×') + pool.accounts[0].credits).fontSize(12).fontColor(ink)
            .padding({ left: 8, right: 8, top: 4, bottom: 4 }).backgroundColor(surface).borderRadius(10)
        }
      }.width('100%')
      Column({ space: 14 }) {
        ForEach(pool.windows, (window: UsagePoolWindow) => {
          if (window.columns.length > 1) {
            this.pooledWindow(pool, window)
          } else {
            this.singleWindow(pool, window)
          }
        }, (window: UsagePoolWindow) => pool.driver + ':' + window.kind + ':' + window.id)
      }.width('100%')
    }.width('100%').padding(16).borderRadius(24).backgroundColor(surfaceAlt)
  }

  @Builder
  quotaGroupCard(group: UsageQuotaGroup) {
    Column({ space: 12 }) {
      Text(group.label).fontSize(16).fontWeight(FontWeight.Medium).fontColor(ink).width('100%')
      ForEach(group.accounts, (account: UsageQuotaAccount) => {
        Column({ space: 6 }) {
          Text(account.label).fontSize(14).fontWeight(FontWeight.Medium).fontColor(ink).width('100%')
          ForEach(account.windows, (window: UsageLimitWindow) => {
            Row({ space: 8 }) {
              Text(window.label).fontSize(13).fontColor(muted).layoutWeight(1)
              Text(this.quotaWindowText(window)).fontSize(13).fontColor(ink)
            }.width('100%')
          }, (window: UsageLimitWindow) => account.id + ':' + window.id)
        }.width('100%').alignItems(HorizontalAlign.Start)
      }, (account: UsageQuotaAccount) => account.id)
    }.width('100%').padding(16).borderRadius(24).backgroundColor(surfaceAlt).alignItems(HorizontalAlign.Start)
  }

  @Builder
  externalCard(link: UsageExternalLink) {
    Column({ space: 6 }) {
      Text(link.label).fontSize(15).fontWeight(FontWeight.Medium).fontColor(ink).width('100%')
      if (link.accounts.length) {
        Text(link.accounts.join(' · ')).fontSize(12).fontColor(muted).width('100%')
      }
      if (link.message) {
        Text(link.message).fontSize(13).fontColor(muted).width('100%')
      }
      Hyperlink(link.url, t('管理用量', 'Manage usage') + ' ↗').color(accent)
    }.width('100%').padding(16).borderRadius(24).backgroundColor(surfaceAlt).alignItems(HorizontalAlign.Start)
  }

  @Builder
  noticesCard() {
    if (this.data) {
      Column({ space: 4 }) {
        ForEach(this.data.limitNotices, (notice: string) => {
          Text(notice).fontSize(13).lineHeight(18).fontColor(warnText).width('100%')
        }, (notice: string, index: number) => String(index) + notice)
      }.width('100%').padding({ left: 14, right: 14, top: 12, bottom: 12 })
      .borderRadius(18).backgroundColor(warnBg).alignItems(HorizontalAlign.Start)
    }
  }

  @Builder
  limitsView() {
    if (this.error) {
      Text(this.error).fontSize(13).fontColor(danger).width('100%')
    }
    Row({ space: 8 }) {
      Text(this.data && this.data.readAt ?
        t('更新于 ', 'Updated ') + new Date(this.data.readAt).toLocaleTimeString() : '')
        .fontSize(12).fontColor(muted).layoutWeight(1)
      Button(this.showUsed ? t('显示剩余', 'Show left') : t('显示已用', 'Show used'))
        .height(30).fontSize(12).fontColor(accent).backgroundColor(surfaceAlt).padding({ left: 12, right: 12 })
        .onClick(() => { this.showUsed = !this.showUsed; })
    }.width('100%')
    if (this.data) {
      if (this.data.pools.length === 0 && this.data.quotaGroups.length === 0 &&
        this.data.externalLinks.length === 0 && this.data.limitNotices.length === 0) {
        Column() {
          Text(t('没有账号报告订阅额度。', 'No account reports subscription limits.'))
            .fontSize(14).fontColor(muted).textAlign(TextAlign.Center)
        }.width('100%').padding({ top: 40 })
      }
      if (this.data.quotaGroups.length) {
        ForEach(this.data.quotaGroups, (group: UsageQuotaGroup) => {
          this.quotaGroupCard(group)
        }, (group: UsageQuotaGroup) => group.key)
      }
      ForEach(this.data.pools, (pool: UsageLimitPool) => {
        this.poolCard(pool)
      }, (pool: UsageLimitPool) => pool.driver)
      if (this.data.externalLinks.length) {
        ForEach(this.data.externalLinks, (link: UsageExternalLink) => {
          this.externalCard(link)
        }, (link: UsageExternalLink) => link.key)
      }
      if (this.data.limitNotices.length) {
        this.noticesCard()
      }
    }
  }

  build() {
    Column() {
      if (this.loading && !this.data) {
        Column({ space: 10 }) {
          this.topBar()
          Column() {
            LoadingProgress().width(32).height(32)
          }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
        }.width('100%').layoutWeight(1)
      } else if (this.error && !this.data) {
        Column({ space: 10 }) {
          this.topBar()
          Column({ space: 10 }) {
            Text(this.error).fontSize(14).fontColor(muted).textAlign(TextAlign.Center)
            Button(t('重试', 'Retry')).height(34).fontSize(14).backgroundColor(accent)
              .onClick(() => this.refresh(true))
          }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
        }.width('100%').layoutWeight(1)
      } else if (this.data) {
        Scroll() {
          Column({ space: 14 }) {
            this.topBar()
            if (this.view !== 'limits') {
              this.windowBar()
            }
            if (this.view === 'limits') {
              this.limitsView()
            } else {
              this.usageView()
            }
          }.width('100%').padding({ bottom: 28 }).alignItems(HorizontalAlign.Start)
        }.width('100%').layoutWeight(1).align(Alignment.Top)
        .scrollBar(BarState.Off).edgeEffect(EdgeEffect.Spring)
      }
    }.width('100%').layoutWeight(1)
  }
}
