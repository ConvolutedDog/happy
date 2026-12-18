@Component
export struct AboutPage {
  build() {
    Column({ space: 16 }) {
      Text($r('app.string.settings_title')).fontSize(26).fontWeight(FontWeight.Bold);
      Text('Happy 0.1.0').fontSize(16);
      Text($r('app.string.about_only_configured_server')).fontSize(14).opacity(0.7);
    }
    .width('100%').padding(24).alignItems(HorizontalAlign.Start)
  }
}
