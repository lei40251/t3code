import { t } from '../Appearance';
import { accentSoft, muted, optionInk, surface, text as ink } from '../Theme';
import { RefreshButton } from './Loading';

@Component
export struct PanelHeader {
  @Require @Prop title: string;
  @Prop refreshing: boolean = false;
  @Prop busy: boolean = false;
  back?: () => void;
  refresh?: () => void;

  build() {
    Row({ space: 6 }) {
      if (this.back) {
        Button({ type: ButtonType.Circle }) {
          Image($r('app.media.ui_back')).width(20).height(20)
        }.width(40).height(40).padding(0).backgroundColor(Color.Transparent).margin({ left: -10 })
        .accessibilityText(t('返回', 'Back')).enabled(!this.busy).onClick(() => this.back?.())
      }
      Text(this.title).fontSize(this.back ? 20 : 24).fontWeight(FontWeight.Bold).fontColor(ink)
        .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.refresh) {
        RefreshButton({ loading: this.refreshing, disabled: this.busy, tap: () => this.refresh?.() })
      }
    }.width('100%').height(44).padding({ left: 4, right: 44 })
  }
}

@Component
export struct PanelChoice {
  @Require @Prop label: string;
  @Require @Prop values: string[];
  @Require @Prop index: number;
  @Require select: (index: number) => void;
  @State private open: boolean = false;

  @Builder
  choices() {
    Column() {
      Text(this.label).fontSize(19).fontWeight(FontWeight.Bold).fontColor(ink).width('100%')
        .padding({ left: 12, right: 48 }).height(60)
      List() {
        ForEach(this.values, (name: string, i: number) => {
          ListItem() {
            Row({ space: 12 }) {
              Text(name).fontSize(16).layoutWeight(1).fontColor(i === this.index ? optionInk : ink)
              if (i === this.index) {
                Text('✓').fontSize(18).fontWeight(FontWeight.Bold).fontColor(optionInk)
              }
            }.width('100%').constraintSize({ minHeight: 52 }).padding({ left: 14, right: 14, top: 8, bottom: 8 })
            .borderRadius(14).backgroundColor(i === this.index ? accentSoft : Color.Transparent)
          }.onClick(() => { this.open = false; if (i !== this.index) this.select(i); })
        }, (name: string, i: number) => i + ':' + name)
      }.layoutWeight(1).width('100%')
    }.width('100%').height('100%').padding({ left: 12, right: 12, bottom: 12 })
  }

  build() {
    Row({ space: 12 }) {
      Text(this.label).fontSize(15).fontColor(ink)
      Text(this.values[this.index] ?? '—').layoutWeight(1).textAlign(TextAlign.End).fontColor(muted)
        .fontSize(14).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      Image($r('app.media.ui_back')).width(13).height(13).rotate({ angle: 180 }).opacity(0.5)
    }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 15, right: 15 })
    .backgroundColor(surface).borderRadius(14).enabled(this.values.length > 0).onClick(() => { this.open = true; })
    .bindSheet($$this.open, this.choices(), { height: Math.min(420, 84 + this.values.length * 52),
      showClose: true, backgroundColor: surface, maskColor: '#66000000' })
  }
}
