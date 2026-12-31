import { common } from '@kit.AbilityKit';
import { notificationManager } from '@kit.NotificationKit';
import { applyTheme, savePreference } from '../Appearance';
import { accent, bg, muted, surface, text as ink, surfaceAlt } from '../Theme';

@Component
struct ChoiceRow {
  @Prop label: string = '';
  @Prop desc: string = '';
  @Prop selected: boolean = false;
  @Require choose: () => void;

  build() {
    Row({ space: 10 }) {
      Column({ space: 2 }) {
        Text(this.label).fontSize(16).fontColor(ink)
        if (this.desc) {
          Text(this.desc).fontSize(12).fontColor(muted)
        }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      if (this.selected) {
        Text('✓').fontColor(accent).fontWeight(FontWeight.Bold)
      }
    }.width('100%').padding({ left: 16, right: 16, top: 14, bottom: 14 }).borderRadius(18).backgroundColor(surfaceAlt)
    .onClick(() => this.choose())
  }
}

@Component
export struct SettingsPanel {
  @Prop theme: string = 'system';
  @Prop navStyle: string = 'oneui';
  @Prop listStyle: string = 'standard';
  @Prop lang: string = 'zh';
  @StorageLink('alerts') alerts: boolean = false;
  @StorageLink('notifyOnlyNeeded') notifyOnlyNeeded: boolean = false;
  @State private permission: boolean = false;

  private tr(zh: string, en: string): string {
    return this.lang === 'en' ? en : zh;
  }

  private ctx(): common.UIAbilityContext {
    return getContext(this) as common.UIAbilityContext;
  }

  aboutToAppear(): void {
    this.refreshPermission();
  }

  private refreshPermission(): void {
    notificationManager.isNotificationEnabled().then((enabled: boolean) => {
      this.permission = enabled;
    }).catch(() => {});
  }

  private async enableNotifications(): Promise<void> {
    try {
      await notificationManager.requestEnableNotification(this.ctx());
    } catch {
      // The user may dismiss the system prompt.
    }
    this.refreshPermission();
  }

  private setAlerts(enabled: boolean): void {
    this.alerts = enabled;
    savePreference(this.ctx(), 'alerts', enabled ? 'true' : 'false');
  }

  private async toggleAlerts(enabled: boolean): Promise<void> {
    if (!enabled) {
      this.setAlerts(false);
      return;
    }
    this.setAlerts(true);
    try {
      if (!await notificationManager.isNotificationEnabled()) {
        await notificationManager.requestEnableNotification(this.ctx());
      }
      this.permission = await notificationManager.isNotificationEnabled();
    } catch {
      this.permission = false;
    }
    if (!this.permission) {
      this.setAlerts(false);
    }
  }

  private setOnlyNeeded(enabled: boolean): void {
    this.notifyOnlyNeeded = enabled;
    savePreference(this.ctx(), 'notifyOnlyNeeded', enabled ? 'true' : 'false');
  }

  private setTheme(value: string): void {
    AppStorage.setOrCreate('theme', value);
    applyTheme(this.ctx(), value);
    savePreference(this.ctx(), 'theme', value);
  }

  private setNav(value: string): void {
    AppStorage.setOrCreate('navStyle', value);
    savePreference(this.ctx(), 'nav', value);
  }

  private setList(value: string): void {
    AppStorage.setOrCreate('listStyle', value);
    savePreference(this.ctx(), 'list', value);
  }

  private setLang(value: string): void {
    AppStorage.setOrCreate('lang', value);
    savePreference(this.ctx(), 'lang', value);
  }

  build() {
    Column({ space: 8 }) {
      Scroll() {
        Column({ space: 8 }) {
        Text(this.tr('外观', 'Appearance')).fontSize(14).fontWeight(FontWeight.Bold).fontColor(muted)
        ChoiceRow({ label: this.tr('跟随系统', 'System'), desc: this.tr('随系统自动切换深色模式', 'Follow the system color mode'),
          selected: this.theme === 'system', choose: () => this.setTheme('system') })
        ChoiceRow({ label: this.tr('浅色', 'Light'), desc: '', selected: this.theme === 'light',
          choose: () => this.setTheme('light') })
        ChoiceRow({ label: this.tr('深色', 'Dark'), desc: '', selected: this.theme === 'dark',
          choose: () => this.setTheme('dark') })
        Text(this.tr('导航栏', 'Navigation')).fontSize(14).fontWeight(FontWeight.Bold).fontColor(muted).padding({ top: 6 })
        ChoiceRow({ label: 'One UI', desc: this.tr('悬浮导航和独立新建按钮', 'Floating navigation with a separate compose button'),
          selected: this.navStyle === 'oneui', choose: () => this.setNav('oneui') })
        ChoiceRow({ label: this.tr('经典', 'Classic'), desc: this.tr('固定底栏和方形新建按钮', 'Fixed bottom bar with a square compose button'),
          selected: this.navStyle === 'classic', choose: () => this.setNav('classic') })
        Text(this.tr('会话列表', 'Thread list')).fontSize(14).fontWeight(FontWeight.Bold).fontColor(muted).padding({ top: 6 })
        ChoiceRow({ label: this.tr('标准', 'Comfortable'), desc: this.tr('卡片间距更宽松', 'Roomier cards'),
          selected: this.listStyle === 'standard', choose: () => this.setList('standard') })
        ChoiceRow({ label: this.tr('紧凑', 'Compact'), desc: this.tr('单行标题，一屏显示更多会话', 'Single-line titles, more threads per screen'),
          selected: this.listStyle === 'compact', choose: () => this.setList('compact') })
        Text(this.tr('语言', 'Language')).fontSize(14).fontWeight(FontWeight.Bold).fontColor(muted).padding({ top: 6 })
        ChoiceRow({ label: '简体中文', desc: '', selected: this.lang !== 'en', choose: () => this.setLang('zh') })
        ChoiceRow({ label: 'English', desc: this.tr('主要界面', 'Main screens'), selected: this.lang === 'en',
          choose: () => this.setLang('en') })
        Text(this.tr('语言正在逐步覆盖，未翻译的页面仍显示中文。',
          'Translation covers the main screens; other pages stay in Chinese for now.'))
          .fontSize(12).fontColor(muted).padding({ top: 4 })
        Text(this.tr('通知与输入', 'Notifications & input')).fontSize(14).fontWeight(FontWeight.Bold).fontColor(muted).padding({ top: 6 })
        Row({ space: 10 }) {
          Column({ space: 2 }) {
            Text(this.tr('任务通知', 'Task notifications')).fontSize(16).fontColor(ink)
            Text(this.tr('会话完成、失败或需要处理时推送提醒', 'Alert when a thread finishes, fails or needs input'))
              .fontSize(12).fontColor(muted)
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.alerts }).selectedColor(accent)
            .onChange((on: boolean) => { this.toggleAlerts(on); })
        }.width('100%').padding({ left: 16, right: 16, top: 14, bottom: 14 }).borderRadius(18).backgroundColor(surfaceAlt)
        .alignItems(VerticalAlign.Center)
        Row({ space: 10 }) {
          Column({ space: 2 }) {
            Text(this.tr('仅在需要时通知', 'Only when a thread needs you')).fontSize(16).fontColor(ink)
            Text(this.tr('审批、问题和失败时提醒，完成时保持安静', 'Approvals, questions and failures. Finished turns stay quiet.'))
              .fontSize(12).fontColor(muted)
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.notifyOnlyNeeded }).selectedColor(accent)
            .onChange((on: boolean) => { this.setOnlyNeeded(on); })
        }.width('100%').padding({ left: 16, right: 16, top: 14, bottom: 14 }).borderRadius(18).backgroundColor(surfaceAlt)
        .alignItems(VerticalAlign.Center)
        if (this.alerts && !this.permission) {
          Row({ space: 10 }) {
            Column({ space: 2 }) {
              Text(this.tr('系统通知权限未开启', 'System notification permission is off')).fontSize(14).fontColor(ink)
              Text(this.tr('请在系统设置中允许 T3 Code 发送通知，否则无法收到提醒。',
                'Allow notifications for T3 Code in system settings to receive alerts.'))
                .fontSize(12).fontColor(muted)
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
            Button(this.tr('去开启', 'Enable')).height(34).fontSize(13).fontColor(accent).backgroundColor(surface)
              .onClick(() => { this.enableNotifications(); })
          }.width('100%').padding({ left: 16, right: 16, top: 14, bottom: 14 }).borderRadius(18).backgroundColor(surfaceAlt)
          .alignItems(VerticalAlign.Center)
        }
        Row({ space: 10 }) {
          Column({ space: 2 }) {
            Text(this.tr('语音输入', 'Voice input')).fontSize(16).fontColor(ink)
            Text(this.tr('输入框语音按钮使用系统离线中文语音识别，首次使用需授予麦克风权限。',
              'The voice button uses on-device Chinese speech recognition and asks for microphone access.'))
              .fontSize(12).lineHeight(17).fontColor(muted)
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        }.width('100%').padding({ left: 16, right: 16, top: 14, bottom: 14 }).borderRadius(18).backgroundColor(surfaceAlt)
        .alignItems(VerticalAlign.Center)
        Text(this.tr('键盘快捷键', 'Keyboard shortcuts')).fontSize(14).fontWeight(FontWeight.Bold).fontColor(muted).padding({ top: 6 })
        Text(this.tr('外接键盘：Ctrl+N 新建会话 · Ctrl+F 搜索 · Ctrl+1/2/3 切换项目/会话/归档 · Ctrl+, 设置 · Esc 返回',
          'External keyboard: Ctrl+N new thread · Ctrl+F search · Ctrl+1/2/3 switch tabs · Ctrl+, settings · Esc back'))
          .fontSize(12).fontColor(muted).lineHeight(18)
        }.width('100%').padding({ bottom: 28 }).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).scrollBar(BarState.Off)
    }.width('100%').layoutWeight(1).backgroundColor(bg)
  }
}
