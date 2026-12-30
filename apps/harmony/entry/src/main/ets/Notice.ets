import { accent, accentSoft, danger, dangerSoft, muted, surface, surfaceAlt, text as ink, warnBg, warnText } from './Theme';

@Component
export struct Notice {
  @Require @Prop message: string;
  @Prop tone: string = 'danger';
  @Prop actionLabel: string = '';
  onAction?: () => void;

  private textColor(): ResourceColor {
    if (this.tone === 'danger') {
      return danger;
    }
    if (this.tone === 'warning') {
      return warnText;
    }
    if (this.tone === 'info') {
      return accent;
    }
    return muted;
  }

  private fill(): ResourceColor {
    if (this.tone === 'danger') {
      return dangerSoft;
    }
    if (this.tone === 'warning') {
      return warnBg;
    }
    if (this.tone === 'info') {
      return accentSoft;
    }
    return surfaceAlt;
  }

  build() {
    Row({ space: 8 }) {
      Column().width(7).height(7).borderRadius(4).backgroundColor(this.textColor()).margin({ top: 6 })
      Text(this.message).fontSize(13).lineHeight(19).fontColor(this.textColor()).layoutWeight(1)
        .copyOption(CopyOptions.LocalDevice)
      if (this.actionLabel && this.onAction) {
        Button(this.actionLabel).height(30).fontSize(13).padding({ left: 10, right: 10 })
          .fontColor(this.textColor()).backgroundColor(surface)
          .onClick(() => {
            if (this.onAction) {
              this.onAction();
            }
          })
      }
    }.width('100%').alignItems(VerticalAlign.Top).padding({ left: 14, right: 12, top: 11, bottom: 11 })
    .borderRadius(16).backgroundColor(this.fill())
  }
}

@Component
export struct EmptyState {
  @Require @Prop title: string;
  @Prop detail: string = '';
  @Prop actionLabel: string = '';
  onAction?: () => void;

  build() {
    Column({ space: 6 }) {
      Text(this.title).fontSize(16).fontWeight(FontWeight.Bold).fontColor(ink).width('100%')
      if (this.detail) {
        Text(this.detail).fontSize(13).lineHeight(19).fontColor(muted).width('100%')
      }
      if (this.actionLabel && this.onAction) {
        Button(this.actionLabel).height(34).fontSize(13).fontColor(accent).backgroundColor(surface)
          .margin({ top: 4 }).onClick(() => {
            if (this.onAction) {
              this.onAction();
            }
          })
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding(18).borderRadius(20).backgroundColor(surfaceAlt)
  }
}
