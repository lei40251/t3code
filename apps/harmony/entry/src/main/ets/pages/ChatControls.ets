import { Approval, ApprovalChoice, Attachment, CatalogModel, Choice, decisions, Descriptor, effortLabel, modelDescriptors, optionValue, Option, Provider, providerAccount } from '../ChatOptions';
import { Model, T3Client } from '../T3Client';
import { FavoriteChange, ModelPatch, ThreadStream } from '../ThreadStream';
import { accent as primary, accentSoft, muted, surface, surfaceAlt, text as ink, warnBg, optionInk, track } from '../Theme';
import { t } from '../Appearance';

@Component
export struct ChatImage {
  @Require attachment: Attachment;
  @Require stream: ThreadStream;
  @Require client: T3Client;
  @State private src: string = '';
  @State private failed: boolean = false;

  aboutToAppear(): void {
    this.resolve();
  }

  private async resolve(): Promise<void> {
    this.failed = false;
    try {
      this.src = this.client.assetUrl(await this.stream.image(this.attachment));
      this.failed = !this.src;
    } catch {
      this.failed = true;
    }
  }

  build() {
    if (this.failed) {
      Button(t('重新加载图片', 'Reload image')).height(32).fontSize(13).fontColor(primary).backgroundColor(accentSoft)
        .onClick(() => this.resolve())
    } else if (this.src) {
      Image(this.src).width(180).height(144).objectFit(ImageFit.Contain).borderRadius(14)
        .onError(() => { this.failed = true; })
    } else {
      LoadingProgress().width(32).height(32)
    }
  }
}

@Component
export struct ApprovalCard {
  @Require @Prop item: Approval;
  @Require @Prop locked: boolean;
  @Require reply: (id: string, decision: string) => void;

  private choose(option: ApprovalChoice): void {
    if (option.decision === 'acceptAlways' || option.decision === 'acceptForSession' || option.warning ||
      option.scope === 'project') {
      const requestId = this.item.requestId;
      this.getUIContext().showAlertDialog({
        title: option.label,
        message: option.warning ?? '此操作的授权范围可能超过本次请求，请确认后继续。',
        primaryButton: { value: '取消', action: () => {} },
        secondaryButton: { value: '确定', action: () => this.reply(requestId, option.decision) }
      });
    } else {
      this.reply(this.item.requestId, option.decision);
    }
  }

  build() {
    Column({ space: 8 }) {
      Text('权限请求 · ' + (this.item.appName ?? this.item.requestKind)).fontSize(16)
        .fontWeight(FontWeight.Bold).fontColor(ink)
      Scroll() {
        Text([this.item.prompt ?? '', this.item.reason ?? ''].filter((s: string) => !!s).join('\n') ||
          '没有操作详情，请在电脑端确认。').fontSize(14).fontColor(ink).width('100%').copyOption(CopyOptions.LocalDevice)
      }.constraintSize({ maxHeight: 108 }).width('100%').scrollBar(BarState.Off)
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(decisions(this.item), (option: ApprovalChoice) => {
          Button(option.label).fontSize(14).margin({ right: 6, top: 4 }).height(36).fontColor(Color.White)
            .backgroundColor(option.decision.startsWith('accept') ? primary : '#566477')
            .enabled(!this.locked && (!!this.item.prompt || !!this.item.reason || !option.decision.startsWith('accept')))
            .onClick(() => this.choose(option))
        }, (o: ApprovalChoice) => o.decision)
      }.width('100%')
    }.width('100%').padding(14).backgroundColor(warnBg).borderRadius(22).alignItems(HorizontalAlign.Start)
  }
}

@Component
export struct ModelSheet {
  @Require @Prop providers: Provider[];
  @Require @Prop selection: Model;
  @Require choose: (model: Model) => void;
  @Prop loading: boolean = false;
  @Prop runtimeMode: string = '';
  @Prop newTask: boolean = false;
  @Prop ceiling: string = '';
  @Require setRuntime: (mode: string) => void;
  @Require canFavorite: boolean;
  @Require updateModels: (patch: ModelPatch) => Promise<void>;
  @State private managing: boolean = false;
  @State private picking: boolean = false;
  @State private parameter?: Descriptor = undefined;
  @State private query: string = '';
  @State private account: string = '';
  @State private stars: boolean = false;
  @State private saving: boolean = false;
  @State private warning: string = '';

  aboutToAppear(): void {
    if (this.providers.some((p: Provider) => p.instanceId === this.selection.instanceId)) {
      this.account = this.selection.instanceId;
    }
  }

  private selectedModel(provider: Provider, entry: CatalogModel): boolean {
    if (this.selection.instanceId !== provider.instanceId) return false;
    return entry.slug === this.selection.model || (!!entry.aliases?.includes(this.selection.model) &&
      !provider.models.some((m: CatalogModel) => m.slug === this.selection.model));
  }

  private filtered(provider: Provider): CatalogModel[] {
    const query = this.query.trim().toLowerCase();
    const group = [provider.displayName, provider.instanceId, provider.driver, providerAccount(provider)].join(' ').toLowerCase();
    return provider.models.filter((entry: CatalogModel) => {
      if (!this.managing && entry.hidden && !this.selectedModel(provider, entry)) return false;
      if (!query) return !this.stars || !!entry.favoriteNames?.length;
      return group.includes(query) || entry.slug.toLowerCase().includes(query) ||
        (entry.name || '').toLowerCase().includes(query) ||
        !!entry.aliases?.some((alias: string) => alias.toLowerCase().includes(query));
    });
  }

  private visible(): Provider[] {
    return this.providers.filter((provider: Provider) =>
      (!!this.query.trim() || this.stars || !this.account || provider.instanceId === this.account) &&
      this.filtered(provider).length > 0);
  }

  private async saveModels(patch: ModelPatch): Promise<void> {
    if (this.saving || this.loading || !this.canFavorite) return;
    this.saving = true;
    this.warning = '';
    try {
      await this.updateModels(patch);
    } catch {
      this.warning = t('模型偏好未能同步，请重新打开列表核对。', 'Could not sync preferences. Reopen to check.');
    } finally {
      this.saving = false;
    }
  }

  private toggle(provider: Provider, entry: CatalogModel): void {
    const names = entry.favoriteNames ?? [];
    this.saveModels({ setModelFavorites: (names.length ? names : [entry.slug]).map((model: string): FavoriteChange =>
      ({ provider: provider.instanceId, model, favorite: !names.length })) });
  }

  private moveModel(provider: Provider, slug: string, delta: number): void {
    const order = provider.models.map((model: CatalogModel) => model.slug);
    const index = order.indexOf(slug);
    if (index < 0 || index + delta < 0 || index + delta >= order.length) return;
    order.splice(index, 1);
    order.splice(index + delta, 0, slug);
    this.saveModels({ setProviderModelOrder: { provider: provider.instanceId, modelOrder: order } });
  }

  @Builder
  preferenceRow(provider: Provider, entry: CatalogModel) {
    Row({ space: 4 }) {
      Column({ space: 3 }) {
        Text(entry.name || entry.slug).fontSize(15).fontColor(ink).maxLines(2)
        if (entry.name && entry.name !== entry.slug) {
          Text(entry.slug).fontSize(12).fontColor(muted).maxLines(1)
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      if (!this.query.trim() && !this.stars) {
        Button('↑').height(40).width(36).padding(0).fontSize(18).fontColor(ink).backgroundColor(Color.Transparent)
          .accessibilityText(t('上移', 'Move up')).enabled(provider.models[0]?.slug !== entry.slug)
          .onClick(() => this.moveModel(provider, entry.slug, -1))
        Button('↓').height(40).width(36).padding(0).fontSize(18).fontColor(ink).backgroundColor(Color.Transparent)
          .accessibilityText(t('下移', 'Move down')).enabled(provider.models[provider.models.length - 1]?.slug !== entry.slug)
          .onClick(() => this.moveModel(provider, entry.slug, 1))
      }
      if (!entry.isCustom) {
        Button(entry.hidden ? t('显示', 'Show') : t('隐藏', 'Hide')).fontSize(13).height(36)
          .fontColor(optionInk).backgroundColor(accentSoft)
          .onClick(() => this.saveModels({ setModelsHidden: [
            { provider: provider.instanceId, model: entry.slug, hidden: !entry.hidden }] }))
      }
    }.width('100%').padding(10).borderRadius(14).backgroundColor(surface).enabled(!this.saving && !this.loading)
  }

  @Builder
  tab(label: string, id: string, stars: boolean) {
    Button(label).height(34).fontSize(13).padding({ left: 12, right: 12 })
      .fontColor(this.account === id && this.stars === stars ? primary : ink)
      .backgroundColor(this.account === id && this.stars === stars ? accentSoft : surfaceAlt)
      .onClick(() => { this.account = id; this.stars = stars; })
  }

  private accounts(): Provider[] {
    return this.providers.slice().sort((a: Provider, b: Provider) =>
      Number(b.instanceId === this.selection.instanceId) - Number(a.instanceId === this.selection.instanceId));
  }

  private accountTitle(provider: Provider): string {
    const label = provider.displayName || provider.driver || provider.instanceId;
    const same = this.providers.filter((p: Provider) => (p.displayName || p.driver || p.instanceId) === label);
    return same.length > 1 ? label + ' · ' + providerAccount(provider) : label;
  }

  private selectModel(provider: Provider, entry: CatalogModel): void {
    const next: Model = { instanceId: provider.instanceId, model: entry.slug };
    if (!this.newTask && provider.instanceId !== this.selection.instanceId) {
      const account = providerAccount(provider);
      const name = (provider.displayName || provider.instanceId) +
        (account && account !== provider.instanceId ? ' · ' + account : '');
      this.getUIContext().showAlertDialog({
        title: t('切换到 ', 'Switch to ') + name + '？',
        message: t('后续对话可能将当前会话历史交给新的提供商处理。',
          'Later turns may send this thread history to the new provider.'),
        primaryButton: { value: t('取消', 'Cancel'), action: () => {} },
        secondaryButton: { value: t('切换', 'Switch'), action: () => this.choose(next) }
      });
    } else {
      this.choose(entry.slug === this.selection.model ? this.selection : next);
    }
  }

  private descriptors(): Descriptor[] {
    return modelDescriptors(this.providers, this.selection).filter((d: Descriptor) =>
      d.type === 'boolean' || (d.type === 'select' && this.choices(d).length > 0));
  }

  private choices(d: Descriptor): Choice[] {
    return (d.options ?? []).filter((c: Choice) => !d.promptInjectedValues?.includes(c.id));
  }

  private valueLabel(d: Descriptor): string {
    const value = optionValue(this.selection, d);
    return effortLabel(d.options?.find((c: Choice) => c.id === value)?.label || String(value || 'Default'));
  }

  private setOption(d: Descriptor, value: string | boolean): void {
    if (optionValue(this.selection, d) === value) return;
    const options = (this.selection.options ?? []).filter((o: Option) => o.id !== d.id);
    options.push({ id: d.id, value });
    this.choose({ instanceId: this.selection.instanceId, model: this.selection.model, options });
  }

  private modes(): string[] {
    const supported = this.providers.find((p: Provider) => p.instanceId === this.selection.instanceId)?.supportedRuntimeModes;
    const modes = ['approval-required', 'auto-accept-edits', 'auto', 'full-access'];
    return modes.filter((mode: string, index: number) => (!supported || supported.includes(mode)) &&
      (!this.ceiling || index <= modes.indexOf(this.ceiling)));
  }

  private modeLabel(mode: string): string {
    if (mode === 'approval-required') return t('需要审批', 'Supervised');
    if (mode === 'auto-accept-edits') return t('自动接受编辑', 'Auto-accept edits');
    if (mode === 'auto') return t('自动', 'Auto');
    return mode === 'full-access' ? t('完全访问', 'Full access') : mode;
  }

  private changeMode(mode: string): void {
    if (mode === this.runtimeMode || !this.modes().includes(mode)) return;
    if (mode === 'approval-required') {
      this.setRuntime(mode);
      return;
    }
    this.getUIContext().showAlertDialog({
      title: t('切换运行权限', 'Change runtime permissions'),
      message: this.modeLabel(mode) + t('可能允许代理在未经逐次确认的情况下修改文件或执行命令。', ' may allow edits or commands without individual approval.'),
      primaryButton: { value: t('取消', 'Cancel'), action: () => {} },
      secondaryButton: { value: t('切换', 'Switch'), action: () => this.setRuntime(mode) }
    });
  }

  @Builder
  groupHeader(provider: Provider) {
    Row({ space: 8 }) {
      Text(provider.displayName || provider.driver || provider.instanceId).fontSize(14)
        .fontWeight(FontWeight.Medium).fontColor(ink)
      Text('· ' + this.filtered(provider).length).fontSize(12).fontColor(muted)
    }.width('100%').padding({ left: 6, right: 6, top: 14, bottom: 2 })
  }

  @Builder
  groupAccount(provider: Provider) {
    Text(providerAccount(provider)).fontSize(12).fontColor(muted).maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      .width('100%').padding({ left: 6, right: 6, bottom: 6 })
  }

  @Builder
  modelRow(provider: Provider, entry: CatalogModel) {
    Row() {
      Column({ space: 2 }) {
        Text(entry.name || entry.slug).fontSize(16).fontWeight(FontWeight.Medium)
          .fontColor(this.selectedModel(provider, entry) ? primary : ink)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (entry.name && entry.name !== entry.slug) {
          Text(entry.slug).fontSize(12).fontColor(muted).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1).constraintSize({ minHeight: 40 })
      .justifyContent(FlexAlign.Center).onClick(() => this.selectModel(provider, entry))
      if (this.selectedModel(provider, entry)) {
        Text('✓').fontColor(primary).fontWeight(FontWeight.Bold).fontSize(18).margin({ left: 8 })
      }
      if (this.canFavorite || entry.favoriteNames?.length) {
        Button(entry.favoriteNames?.length ? '★' : '☆').width(40).height(40).padding(0)
          .fontSize(21).fontColor(entry.favoriteNames?.length ? primary : muted).backgroundColor(Color.Transparent)
          .accessibilityText(entry.favoriteNames?.length ? t('取消收藏', 'Remove favorite') : t('收藏模型', 'Favorite model'))
          .enabled(this.canFavorite && !this.saving && !this.loading)
          .onClick(() => this.toggle(provider, entry))
      }
    }.width('100%').padding({ left: 16, right: 16, top: 11, bottom: 11 }).borderRadius(16)
    .backgroundColor(this.selectedModel(provider, entry) ?
      accentSoft : surface)

  }

  private parameterChoices(): Choice[] {
    if (this.parameter) return this.choices(this.parameter);
    return this.modes().map((mode: string): Choice => ({ id: mode, label: this.modeLabel(mode) }));
  }

  private currentChoice(): string | boolean | undefined {
    return this.parameter ? optionValue(this.selection, this.parameter) : this.runtimeMode;
  }

  @Builder
  parameterSheet() {
    Column() {
      Text(this.parameter ? effortLabel(this.parameter.label || this.parameter.id) : t('运行权限', 'Runtime'))
        .fontSize(19).fontWeight(FontWeight.Bold).fontColor(ink).width('100%')
        .padding({ left: 12, right: 48 }).height(60).maxLines(2)
      Scroll() {
        Column() {
          ForEach(this.parameterChoices(), (choice: Choice) => {
            Row({ space: 12 }) {
              Text(effortLabel(choice.label)).fontSize(16).layoutWeight(1)
                .fontColor(this.currentChoice() === choice.id ? optionInk : ink)
                .fontWeight(this.currentChoice() === choice.id ? FontWeight.Medium : FontWeight.Regular)
              if (this.currentChoice() === choice.id) {
                Text('✓').fontSize(18).fontWeight(FontWeight.Bold).fontColor(optionInk)
              }
            }.width('100%').constraintSize({ minHeight: 52 }).padding({ left: 14, right: 14, top: 8, bottom: 8 })
            .borderRadius(14).backgroundColor(this.currentChoice() === choice.id ? accentSoft : Color.Transparent)
            .onClick(() => {
              this.picking = false;
              if (this.parameter) this.setOption(this.parameter, choice.id);
              else this.changeMode(choice.id);
            })
          }, (choice: Choice) => choice.id)
        }.width('100%')
      }.width('100%').layoutWeight(1).align(Alignment.Top)
    }.width('100%').height('100%').padding({ left: 12, right: 12, bottom: 12 })
  }

  @Builder
  parameterRow(label: string, value: string, descriptor?: Descriptor) {
    Row({ space: 8 }) {
      Text(label).fontSize(14).fontColor(ink).layoutWeight(1)
      Text(value).fontSize(14).fontColor(muted).constraintSize({ maxWidth: '58%' })
        .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).textAlign(TextAlign.End)
      Image($r('app.media.ui_back')).width(13).height(13).rotate({ angle: 180 }).opacity(0.45)
    }.width('100%').constraintSize({ minHeight: 44 })
    .onClick(() => { this.parameter = descriptor; this.picking = true; })
  }

  @Builder
  optionsPanel() {
    Scroll() {
      Column() {
        ForEach(this.descriptors(), (d: Descriptor, index: number) => {
          if (index > 0) {
            Divider().color(track).strokeWidth(0.5)
          }
          if (d.type === 'boolean') {
            Row({ space: 8 }) {
              Text(effortLabel(d.label || d.id)).fontSize(14).fontColor(ink).layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: optionValue(this.selection, d) === true })
                .selectedColor(primary).accessibilityText(d.label || d.id)
                .onChange((value: boolean) => this.setOption(d, value))
            }.width('100%').constraintSize({ minHeight: 44 })
          } else {
            this.parameterRow(effortLabel(d.label || d.id), this.valueLabel(d), d)
          }
        }, (d: Descriptor, index: number) => JSON.stringify([index, d, optionValue(this.selection, d)]))
        if (this.runtimeMode && this.modes().length) {
          if (this.descriptors().length) {
            Divider().color(track).strokeWidth(0.5)
          }
          this.parameterRow(t('运行权限', 'Runtime'), this.modeLabel(this.runtimeMode))
        }
      }.width('100%').padding({ left: 16, right: 14, top: 3, bottom: 3 })
    }.width('100%').constraintSize({ maxHeight: '45%' }).backgroundColor(surface)
    .scrollBar(BarState.Auto).borderRadius(16)
    .bindSheet($$this.picking, this.parameterSheet(), {
      height: Math.min(420, 84 + this.parameterChoices().length * 52), showClose: true,
      backgroundColor: surface, maskColor: '#66000000'
    })
  }

  build() {
    Column({ space: 10 }) {
      Row() {
        Text(this.managing ? t('模型偏好', 'Models') : t('选择模型', 'Choose model'))
          .fontWeight(FontWeight.Bold).fontSize(22).fontColor(ink).layoutWeight(1)
        if (this.canFavorite) {
          Button(this.managing ? t('完成', 'Done') : t('管理', 'Manage')).height(36).fontSize(14)
            .backgroundColor(Color.Transparent).fontColor(optionInk).enabled(!this.saving)
            .onClick(() => { this.managing = !this.managing; this.stars = false; })
        }
      }.width('100%').padding({ right: 40 })
      Search({ value: this.query, placeholder: t('搜索模型、提供商或账号', 'Search models, providers or accounts') })
        .height(42).backgroundColor(surfaceAlt).onChange((value: string) => { this.query = value; })
      if (!this.query.trim()) {
        Scroll() {
          Row({ space: 6 }) {
            this.tab(t('全部', 'All'), '', false)
            this.tab(t('★ 收藏', '★ Favorites'), '', true)
            ForEach(this.accounts(), (provider: Provider) => {
              this.tab(this.accountTitle(provider), provider.instanceId, false)
            }, (provider: Provider) => provider.instanceId + ':' + this.accountTitle(provider))
          }
        }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%').align(Alignment.Start)
      }
      if (this.warning) {
        Text(this.warning).fontSize(13).fontColor(ink).backgroundColor(warnBg).padding(10).borderRadius(12)
      }
      if (this.loading && !this.providers.length) {
        LoadingProgress().width(30).height(30).alignSelf(ItemAlign.Center)
      } else if (!this.providers.length) {
        Text(t('此项目暂无可用模型，请检查账号与项目设置。', 'No models available. Check accounts and project settings.'))
          .fontSize(15).fontColor(muted).margin({ top: 28 })
      } else if (!this.visible().length) {
        Text(this.stars && !this.query.trim() ? (this.canFavorite ? t('点模型旁的星标，即可收藏到这里。', 'Tap a star beside a model to add it here.') :
          t('暂无可用的收藏模型', 'No available favorites')) :
          t('没有匹配的模型', 'No matching models')).fontSize(15).fontColor(muted).margin({ top: 40 })
      } else {
        List({ space: 4 }) {
          ForEach(this.visible(), (provider: Provider) => {
            ListItem() {
              Column() {
                this.groupHeader(provider)
                this.groupAccount(provider)
              }.width('100%').alignItems(HorizontalAlign.Start)
            }
            ForEach(this.filtered(provider), (entry: CatalogModel) => {
              ListItem() {
                if (this.managing) {
                  this.preferenceRow(provider, entry)
                } else {
                  this.modelRow(provider, entry)
                }
              }
            }, (entry: CatalogModel) => JSON.stringify([provider.instanceId, entry.slug, entry.favoriteNames, entry.name]))
          }, (provider: Provider) => JSON.stringify([provider.instanceId, providerAccount(provider), this.managing,
            this.filtered(provider).map((m: CatalogModel) => [m.slug, m.name, m.hidden, m.favoriteNames?.length])]))
        }.width('100%').layoutWeight(1).scrollBar(BarState.Off)
      }
      if (!this.managing && (this.descriptors().length || this.runtimeMode) && !this.query.trim() && !this.stars &&
        (!this.account || this.account === this.selection.instanceId)) {
        this.optionsPanel()
      }
    }.padding(20).width('100%').height('100%').alignItems(HorizontalAlign.Start)
  }
}
