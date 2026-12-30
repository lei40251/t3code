
@Component
export struct Icon {
  @Require src: Resource;
  @Require label: string;
  @Require tap: () => void;
  @Prop glyphSize: number = 23;

  build() {
    Button({ type: ButtonType.Circle }) {
      Image(this.src).width(this.glyphSize).height(this.glyphSize)
    }.width(42).height(42).padding(0).backgroundColor(Color.Transparent).accessibilityText(this.label)
    .onClick(() => this.tap())
  }
}
