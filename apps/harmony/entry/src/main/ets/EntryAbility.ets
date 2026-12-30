import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { KeyboardAvoidMode, window } from '@kit.ArkUI';
import { initAppearance } from './Appearance';

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    this.handleWant(want);
  }

  onNewWant(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    this.handleWant(want);
  }

  private handleWant(want: Want): void {
    AppStorage.setOrCreate('bundleName', 'dev.local.harmonyclient');
    AppStorage.setOrCreate('abilityName', 'EntryAbility');
    const params = want.parameters;
    if (params) {
      const action = params['action'] ?? params['shortcutId'];
      if (action !== undefined) {
        AppStorage.setOrCreate('launchAction', String(action));
      }
      const threadId = params['threadId'];
      if (threadId !== undefined) {
        AppStorage.setOrCreate('pendingThread', String(threadId));
      }
      const text = params['ohos.extra.param.key.content'] ?? params['ability.params.content'] ??
        params['text'] ?? params['shareText'];
      if (text !== undefined) {
        AppStorage.setOrCreate('shareText', String(text));
      }
      const stream = params['ability.params.stream'] ?? params['ohos.extra.param.key.stream'] ?? params['uris'];
      let images: string[] = [];
      if (Array.isArray(stream)) {
        images = stream.map((value: Object) => String(value));
      } else if (typeof stream === 'string' && stream) {
        images = [stream];
      }
      if (images.length) {
        AppStorage.setOrCreate('shareImagesJson', JSON.stringify(images));
      }
      if (text !== undefined || images.length) {
        const seq = AppStorage.get<number>('shareSeq') ?? 0;
        AppStorage.setOrCreate('shareSeq', seq + 1);
      }
    }
    if (want.uri) {
      AppStorage.setOrCreate('pendingLink', want.uri);
    }
  }

  async onWindowStageCreate(stage: window.WindowStage): Promise<void> {
    try {
      initAppearance(this.context);
      await stage.loadContent('pages/Index');
      stage.getMainWindowSync().getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
    } catch {
      console.error('无法加载项目首页');
    }
  }
}
