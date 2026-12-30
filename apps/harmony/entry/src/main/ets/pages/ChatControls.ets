import { Approval, ApprovalChoice, Attachment, CatalogModel, Choice, decisions, Descriptor, effortFor, effortName, Option, Provider, providerAccount } from '../ChatOptions';
import { Model, T3Client } from '../T3Client';
import { ThreadStream } from '../ThreadStream';
import { accent as primary, accentSoft, muted, surface, surfaceAlt, text as ink, warnBg } from '../Theme';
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
  @State private query: string = '';

  private filtered(provider: Provider): CatalogModel[] {
    const query = this.query.trim().toLowerCase();
    if (!query) {
      return provider.models;
    }
    const providerName = (provider.displayName || provider.instanceId).toLowerCase();
    const account = providerAccount(provider).toLowerCase();
    return provider.models.filter((entry: CatalogModel) => entry.slug.toLowerCase().includes(query) ||
      (entry.name || '').toLowerCase().includes(query) || providerName.includes(query) ||
      account.includes(query));
  }

  private visible(): Provider[] {
    return this.providers.filter((provider: Provider) => this.filtered(provider).length > 0);
  }

  private selectModel(provider: Provider, entry: CatalogModel): void {
    const next: Model = { instanceId: provider.instanceId, model: entry.slug };
    if (provider.instanceId !== this.selection.instanceId) {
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

  private effort(): Descriptor | undefined {
    return effortFor(this.providers, this.selection);
  }

  private effortTitle(): string {
    const descriptor = this.effort();
    if (!descriptor) {
      return '';
    }
    if (descriptor.label) {
      return descriptor.label;
    }
    return t('思考强度', 'Reasoning effort');
  }

  private effortValueText(): string {
    const descriptor = this.effort();
    return descriptor ? effortName(this.selection, descriptor) : '';
  }

  private chosen(descriptor: Descriptor, option: Choice): boolean {
    const saved = this.selection.options?.find((o: Option) => o.id === descriptor.id)?.value;
    const value = saved ?? descriptor.currentValue ?? descriptor.options?.find((c: Choice) => c.isDefault)?.id;
    return value === option.id;
  }

  private optionChosen(option: Choice): boolean {
    const descriptor = this.effort();
    return !!descriptor && this.chosen(descriptor, option);
  }

  private setEffort(descriptor: Descriptor, value: string): void {
    const options = (this.selection.options ?? []).filter((o: Option) => o.id !== descriptor.id);
    options.push({ id: descriptor.id, value });
    this.choose({ instanceId: this.selection.instanceId, model: this.selection.model, options });
  }

  @Builder
  groupHeader(provider: Provider) {
    Row({ space: 8 }) {
      Text(provider.displayName || provider.driver || provider.instanceId).fontSize(14)
        .fontWeight(FontWeight.Medium).fontColor(ink)
      Text('· ' + provider.models.length).fontSize(12).fontColor(muted)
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
          .fontColor(this.selection.instanceId === provider.instanceId && this.selection.model === entry.slug ? primary : ink)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (entry.name && entry.name !== entry.slug) {
          Text(entry.slug).fontSize(12).fontColor(muted).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      if (this.selection.instanceId === provider.instanceId && this.selection.model === entry.slug) {
        Text('✓').fontColor(primary).fontWeight(FontWeight.Bold).fontSize(18).margin({ left: 8 })
      }
    }.width('100%').padding({ left: 16, right: 16, top: 11, bottom: 11 }).borderRadius(16)
    .backgroundColor(this.selection.instanceId === provider.instanceId && this.selection.model === entry.slug ?
      accentSoft : surface)
    .onClick(() => this.selectModel(provider, entry))
  }

  @Builder
  effortPanel() {
    Column({ space: 8 }) {
      Row() {
        Text(this.effortTitle() + ' · ' + this.effortValueText()).fontSize(14)
          .fontWeight(FontWeight.Medium).fontColor(ink).layoutWeight(1)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.width('100%')
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(this.effort()?.options ?? [], (option: Choice) => {
          Button(option.label).height(34).fontSize(14).padding({ left: 12, right: 12 })
            .margin({ right: 8, bottom: 6 })
            .fontColor(this.optionChosen(option) ? primary : ink)
            .backgroundColor(this.optionChosen(option) ? accentSoft : surface)
            .onClick(() => {
              const descriptor = this.effort();
              if (descriptor) {
                this.setEffort(descriptor, option.id);
              }
            })
        }, (c: Choice) => c.id)
      }.width('100%')
    }.width('100%').padding(12).borderRadius(18).backgroundColor(surfaceAlt)
  }

  build() {
    Column({ space: 10 }) {
      Text(t('选择模型', 'Choose model')).fontWeight(FontWeight.Bold).fontSize(22).fontColor(ink)
        .width('100%')
      Search({ value: this.query, placeholder: t('搜索模型、提供商或账号', 'Search models, providers or accounts') })
        .height(42).backgroundColor(surfaceAlt).onChange((value: string) => { this.query = value; })
      if (!this.visible().length) {
        Text(t('没有匹配的模型', 'No matching models')).fontSize(15).fontColor(muted).margin({ top: 40 })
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
                this.modelRow(provider, entry)
              }
            }, (entry: CatalogModel) => provider.instanceId + ':' + entry.slug)
          }, (provider: Provider) => provider.instanceId)
        }.width('100%').layoutWeight(1).scrollBar(BarState.Off)
      }
      if (this.effort()) {
        this.effortPanel()
      }
    }.padding(20).width('100%').height('100%').alignItems(HorizontalAlign.Start)
  }
}
