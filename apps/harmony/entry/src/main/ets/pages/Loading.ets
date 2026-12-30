import { t } from '../Appearance';
import { accent, surfaceAlt } from '../Theme';

@Builder
export function CenteredLoading() {
  Column() {
    LoadingProgress().width(32).height(32).color(accent)
  }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
}

@Component
export struct RefreshButton {
  @Require @Prop loading: boolean;
  @Prop disabled: boolean = false;
  @Require tap: () => void;

  build() {
    Button({ type: ButtonType.Circle }) {
      if (this.loading) {
        LoadingProgress().width(20).height(20).color(accent)
      } else {
        Image($r('app.media.ui_refresh')).width(19).height(19)
      }
    }.width(40).height(40).padding(0).backgroundColor(surfaceAlt)
    .accessibilityText(this.loading ? t('正在刷新', 'Refreshing') : t('刷新', 'Refresh'))
    .enabled(this.loading || !this.disabled).stateEffect(!this.loading)
    .onClick(() => {
      if (!this.loading && !this.disabled) this.tap();
    })
  }
}
