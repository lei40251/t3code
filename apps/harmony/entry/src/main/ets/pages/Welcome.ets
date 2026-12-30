import { duration, layers, Layer, motion, Frame, contentOpacity } from '../WelcomeMotion';
import { t } from '../Appearance';

const artwork: Record<string, Resource> = {
  'horizon': $r('app.media.welcome_horizon'), 'orbits': $r('app.media.welcome_orbits'),
  'light': $r('app.media.welcome_light'), 'trail': $r('app.media.welcome_trail'),
  'mark': $r('app.media.welcome_mark'), 'spark': $r('app.media.welcome_spark')
};

@Component
struct ArtLayer {
  @Require layer: Layer;
  @Prop ms: number;
  @Prop unit: number;

  private frame(): Frame {
    return motion(this.layer, this.ms);
  }

  build() {
    Image(artwork[this.layer.name]).objectFit(ImageFit.Fill)
      .width(this.layer.width * this.unit).height(this.layer.height * this.unit)
      .position({ x: this.frame().x * this.unit, y: this.frame().y * this.unit })
      .scale({ x: this.frame().scaleX, y: this.frame().scaleY })
      .rotate({ angle: this.frame().rotation * 180 / Math.PI }).opacity(this.frame().opacity)
  }
}

@Component
export struct Welcome {
  @Require login: () => void;
  @Require direct: () => void;
  @Prop saved: boolean;
  @State private ms: number = 0;
  @State private widthVp: number = 0;
  private timer: number = -1;

  aboutToAppear(): void {
    const start = Date.now();
    this.timer = setInterval(() => {
      this.ms = Math.min(duration, Date.now() - start);
      if (this.ms === duration) clearInterval(this.timer);
    }, 32);
  }

  aboutToDisappear(): void {
    clearInterval(this.timer);
  }

  build() {
    Scroll() {
      Column() {
        Stack({ alignContent: Alignment.TopStart }) {
          ForEach(layers, (layer: Layer) => {
            ArtLayer({ layer, ms: this.ms, unit: this.widthVp / 640 })
          }, (layer: Layer) => layer.name + String(layer.index ?? 0))
        }.width(this.widthVp).height(this.widthVp * 380 / 640).clip(true)
        Column() {
          Text(t('欢迎使用 T3 Code', 'Welcome to T3 Code')).fontSize(32).lineHeight(39).letterSpacing(-1.25)
            .fontWeight(FontWeight.Bold).textAlign(TextAlign.Center).fontColor($r('app.color.welcomeInk'))
          Text(t('只需登录一次，即可连接你的所有电脑。', 'Sign in once to connect to all your computers.'))
            .fontSize(17).lineHeight(24).fontColor($r('app.color.welcomeMuted')).textAlign(TextAlign.Center)
            .constraintSize({ maxWidth: 246 }).margin({ top: 12 })
          Button(t('登录 T3 Connect', 'Sign in to T3 Connect') + '  →').fontSize(17).fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.welcome')).backgroundColor($r('app.color.welcomeInk'))
            .width('100%').height(54).borderRadius(18).margin({ top: 36 }).onClick(() => this.login())
          Text(this.saved ? t('本地连接与已保存的电脑', 'Local and saved connections') : t('改用本地连接', 'Connect locally instead'))
            .fontSize(15).fontColor($r('app.color.welcomeMuted')).decoration({ type: TextDecorationType.Underline })
            .height(54).margin({ top: 6 }).onClick(() => this.direct())
        }.width('100%').constraintSize({ maxWidth: 432 }).padding({ left: 24, right: 24, top: 16 })
        .opacity(contentOpacity(this.ms))
      }.width('100%').padding({ bottom: 44 })
    }.width('100%').height('100%').scrollBar(BarState.Off).backgroundColor($r('app.color.welcome'))
    .expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.CUTOUT], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .onAreaChange((_, area: Area) => {
      this.widthVp = Math.min(Number(area.width), 600, Math.max(140, Number(area.height) - 322) * 640 / 380);
    })
  }
}
