import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { resourceManager } from '@kit.LocalizationKit';
import { AppPreferences, defaultAppPreferences, normalizeAppPreferences, resolvePreferredDarkMode }
  from '../../models/AppPreferences';

const PREFERENCES_NAME = 'lumen-user-preferences';
const PREFERENCES_KEY = 'appearance-v1';

/**
 * 设置入口只处理轻量本地偏好。一次 flush 成功后才发布 UI 状态，保存失败不让
 * 画面伪装成已经持久化。系统资源管理器读取设备主题，避免应用自身深浅覆盖污染“跟随系统”。
 */
export class AppPreferencesService {
  private static saving: boolean = false;
  static load(context: common.Context): AppPreferences {
    let locale = '';
    // API 20 起新接口才携带当前系统配置；旧 getSystemResourceManager 仅返回默认配置。
    try { locale = resourceManager.getSysResourceManager().getConfigurationSync().locale; } catch (_error) {}
    try {
      const store = preferences.getPreferencesSync(context, { name: PREFERENCES_NAME });
      const serialized = store.getSync(PREFERENCES_KEY, '') as string;
      if (serialized === '') return defaultAppPreferences(locale);
      return normalizeAppPreferences(JSON.parse(serialized) as AppPreferences, locale);
    } catch (_error) {
      // 偏好文件损坏不能阻断打开本地作品；下次成功保存会替换无效记录。
      return defaultAppPreferences(locale);
    }
  }

  static initialize(context: common.Context): void {
    const value = AppPreferencesService.load(context);
    AppPreferencesService.apply(context, value);
    AppStorage.setOrCreate<boolean>('lumenLaunchActive', !value.reduceMotion);
    AppStorage.setOrCreate<boolean>('lumenSettingsSaving', false);
  }

  static async save(context: common.Context, value: AppPreferences): Promise<void> {
    // 页面可能在 flush 期间关闭又重开；跨页面实例串行，不能让旧快照覆盖新选择。
    if (AppPreferencesService.saving) throw new Error('Settings save already in progress');
    AppPreferencesService.saving = true;
    AppStorage.setOrCreate<boolean>('lumenSettingsSaving', true);
    try {
      await AppPreferencesService.persist(context, value);
    } finally {
      AppPreferencesService.saving = false;
      AppStorage.setOrCreate<boolean>('lumenSettingsSaving', false);
    }
  }

  private static async persist(context: common.Context, value: AppPreferences): Promise<void> {
    const next = normalizeAppPreferences(value);
    const store = preferences.getPreferencesSync(context, { name: PREFERENCES_NAME });
    const previous = store.getSync(PREFERENCES_KEY, '') as string;
    store.putSync(PREFERENCES_KEY, JSON.stringify(next));
    try {
      await store.flush();
    } catch (error) {
      // preferences 有进程内缓存；只回退 UI 不够，必须同时回退未成功写盘的缓存值。
      store.putSync(PREFERENCES_KEY, previous);
      throw new Error((error as Error).message);
    }
    AppPreferencesService.apply(context, next);
  }

  static refreshSystemTheme(): void {
    const mode = AppStorage.get<string>('lumenColorMode') ?? 'system';
    let systemDark = AppStorage.get<boolean>('lumenIsDarkMode') ?? false;
    try {
      const systemMode = resourceManager.getSysResourceManager().getConfigurationSync().colorMode;
      if (systemMode === resourceManager.ColorMode.DARK) systemDark = true;
      else if (systemMode === resourceManager.ColorMode.LIGHT) systemDark = false;
    } catch (_error) {}
    AppStorage.setOrCreate<boolean>('lumenIsDarkMode', resolvePreferredDarkMode(
      mode === 'dark' || mode === 'light' ? mode : 'system', systemDark));
  }

  private static apply(context: common.Context, value: AppPreferences): void {
    AppStorage.setOrCreate<string>('lumenLanguage', value.language);
    AppStorage.setOrCreate<string>('lumenColorMode', value.colorMode);
    AppStorage.setOrCreate<boolean>('lumenReduceMotion', value.reduceMotion);
    try {
      context.getApplicationContext().setLanguage(value.language);
    } catch (_error) {
      // 语言接口临时失败不应阻止独立的外观设置生效。
    }
    try {
      context.getApplicationContext().setColorMode(value.colorMode === 'system' ? ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET :
        value.colorMode === 'dark' ? ConfigurationConstant.ColorMode.COLOR_MODE_DARK :
          ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT);
    } catch (_error) {
      // 系统配置 API 的临时失败不阻断启动；产品文案与主题仍按已保存偏好渲染。
    }
    AppPreferencesService.refreshSystemTheme();
  }
}
