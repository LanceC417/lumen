/** 用户设置只保存稳定枚举，不把系统当前主题写成用户选择。 */
export type LumenLanguage = 'zh-Hans' | 'en';
export type LumenColorMode = 'system' | 'dark' | 'light';

export interface AppPreferences {
  language: LumenLanguage;
  colorMode: LumenColorMode;
  reduceMotion: boolean;
}

export function defaultAppPreferences(systemLanguage: string = ''): AppPreferences {
  return { language: systemLanguage.toLowerCase().startsWith('en') ? 'en' : 'zh-Hans',
    colorMode: 'system', reduceMotion: false };
}

/** 逐字段恢复损坏或旧版设置；未知值回退，不影响其余有效选项。 */
export function normalizeAppPreferences(value: Partial<AppPreferences> | undefined,
  systemLanguage: string = ''): AppPreferences {
  const fallback = defaultAppPreferences(systemLanguage);
  if (value === undefined || value === null) return fallback;
  return {
    language: value.language === 'en' || value.language === 'zh-Hans' ? value.language : fallback.language,
    colorMode: value.colorMode === 'dark' || value.colorMode === 'light' ? value.colorMode : 'system',
    reduceMotion: value.reduceMotion === true
  };
}

export function resolvePreferredDarkMode(mode: LumenColorMode, systemDark: boolean): boolean {
  return mode === 'system' ? systemDark : mode === 'dark';
}
