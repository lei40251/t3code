import { preferences } from '@kit.ArkData';
import { common, ConfigurationConstant } from '@kit.AbilityKit';

export interface Appearance {
  theme: string;
  nav: string;
  list: string;
  lang: string;
  alerts: boolean;
  notifyOnlyNeeded: boolean;
}

const defaults: Appearance = {
  theme: 'system', nav: 'oneui', list: 'standard', lang: 'zh', alerts: false, notifyOnlyNeeded: false
};

function store(ctx: common.UIAbilityContext): preferences.Preferences {
  return preferences.getPreferencesSync(ctx, { name: 'appearance' });
}

export function applyTheme(ctx: common.UIAbilityContext, theme: string): void {
  const mode = theme === 'dark' ? ConfigurationConstant.ColorMode.COLOR_MODE_DARK :
    theme === 'light' ? ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT : ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET;
  try {
    ctx.getApplicationContext().setColorMode(mode);
  } catch {
    // Keep the system color mode when the device rejects the override.
  }
}

export function initAppearance(ctx: common.UIAbilityContext): void {
  let saved = defaults;
  try {
    const p = store(ctx);
    AppStorage.setOrCreate('workingExpanded', p.getSync('workingExpanded', 'false') === 'true');
    saved = {
      theme: String(p.getSync('theme', defaults.theme)),
      nav: String(p.getSync('nav', defaults.nav)),
      list: String(p.getSync('list', defaults.list)),
      lang: String(p.getSync('lang', defaults.lang)),
      alerts: String(p.getSync('alerts', 'false')) === 'true',
      notifyOnlyNeeded: String(p.getSync('notifyOnlyNeeded', 'false')) === 'true'
    };
  } catch {
    // First launch uses defaults.
  }
  AppStorage.setOrCreate('theme', saved.theme);
  AppStorage.setOrCreate('navStyle', saved.nav);
  AppStorage.setOrCreate('listStyle', saved.list);
  AppStorage.setOrCreate('lang', saved.lang);
  AppStorage.setOrCreate('alerts', saved.alerts);
  AppStorage.setOrCreate('notifyOnlyNeeded', saved.notifyOnlyNeeded);
  applyTheme(ctx, saved.theme);
}

export function savePreference(ctx: common.UIAbilityContext, key: string, value: string): void {
  try {
    const p = store(ctx);
    p.putSync(key, value);
    p.flush();
  } catch {
    // The change still applies to the current session.
  }
}

export function t(zh: string, en: string): string {
  return AppStorage.get<string>('lang') === 'en' ? en : zh;
}
