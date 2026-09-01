import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import test, { describe } from 'node:test';
import { defaultAppPreferences, normalizeAppPreferences, resolvePreferredDarkMode }
  from '../entry/src/main/ets/models/AppPreferences.ts';

function preferencesRuntime(serialized = '', device = { locale: 'zh-CN', colorMode: 1 }) {
  const data = new Map([['appearance-v1', serialized]]);
  const published = new Map();
  const calls = [];
  const store = { getSync: (key, fallback) => data.get(key) ?? fallback,
    putSync: (key, value) => data.set(key, value), flush: async () => {} };
  const app = { setLanguage: (value) => calls.push(['language', value]),
    setColorMode: (value) => calls.push(['color', value]) };
  const context = { getApplicationContext: () => app };
  const preferences = { getPreferencesSync: () => store };
  const source = readFileSync(new URL('../entry/src/main/ets/services/settings/AppPreferencesService.ets', import.meta.url), 'utf8');
  const body = source.slice(source.indexOf('export class AppPreferencesService')).replace('export class', 'class');
  const Service = runInNewContext(stripTypeScriptTypes(`${body}\nAppPreferencesService;`), {
    PREFERENCES_NAME: 'lumen-user-preferences', PREFERENCES_KEY: 'appearance-v1',
    normalizeAppPreferences, defaultAppPreferences, resolvePreferredDarkMode,
    preferences,
    resourceManager: {
      ColorMode: { DARK: 0, LIGHT: 1 },
      getSystemResourceManager: () => { throw new Error('旧接口只包含默认配置，不能用来读取当前系统状态'); },
      getSysResourceManager: () => ({ getConfigurationSync: () => device })
    },
    AppStorage: { get: (key) => published.get(key), setOrCreate: (key, value) => published.set(key, value) },
    ConfigurationConstant: { ColorMode: { COLOR_MODE_NOT_SET: -1, COLOR_MODE_DARK: 0, COLOR_MODE_LIGHT: 1 } }
  });
  return { Service, context, data, published, calls, store, app, device, preferences };
}

describe('用户设置的持久化、主题与语言边界', () => {
  test('首次默认跟随设备外观，只支持中文与英文；无效单字段不破坏其余设置', () => {
    assert.deepEqual(defaultAppPreferences('en-US'), { language: 'en', colorMode: 'system', reduceMotion: false });
    assert.equal(defaultAppPreferences('ja-JP').language, 'zh-Hans');
    assert.deepEqual(normalizeAppPreferences({ language: 'fr', colorMode: 'dark', reduceMotion: true }),
      { language: 'zh-Hans', colorMode: 'dark', reduceMotion: true });
    assert.equal(resolvePreferredDarkMode('dark', false), true);
    assert.equal(resolvePreferredDarkMode('light', true), false);
  });

  test('初始化恢复设置并调用真实语言/颜色接口，系统变化不覆盖显式选择', () => {
    const env = preferencesRuntime(JSON.stringify({ language: 'en', colorMode: 'dark', reduceMotion: true }));
    env.Service.initialize(env.context);
    assert.deepEqual(env.calls, [['language', 'en'], ['color', 0]]);
    assert.equal(env.published.get('lumenIsDarkMode'), true);
    assert.equal(env.published.get('lumenLaunchActive'), false);
    env.device.colorMode = 1;
    env.Service.refreshSystemTheme();
    assert.equal(env.published.get('lumenIsDarkMode'), true);
  });

  test('跟随系统支持运行中深浅变化；切回系统不沿用应用自己覆盖的主题', async () => {
    const env = preferencesRuntime();
    env.Service.initialize(env.context);
    assert.equal(env.published.get('lumenIsDarkMode'), false);
    env.device.colorMode = 0;
    env.Service.refreshSystemTheme();
    assert.equal(env.published.get('lumenIsDarkMode'), true);
    await env.Service.save(env.context, { language: 'zh-Hans', colorMode: 'light', reduceMotion: false });
    assert.equal(env.published.get('lumenIsDarkMode'), false);
    await env.Service.save(env.context, { language: 'zh-Hans', colorMode: 'system', reduceMotion: false });
    assert.equal(env.published.get('lumenIsDarkMode'), true);
    assert.deepEqual(env.calls.at(-1), ['color', -1]);
  });

  test('首次语言与主题读取 API23 当前系统配置，不取旧接口默认值', () => {
    const env = preferencesRuntime('', { locale: 'en-US', colorMode: 0 });
    env.Service.initialize(env.context);
    assert.equal(env.published.get('lumenLanguage'), 'en');
    assert.equal(env.published.get('lumenIsDarkMode'), true);
    env.device.colorMode = -1;
    env.Service.refreshSystemTheme();
    assert.equal(env.published.get('lumenIsDarkMode'), true, '未知系统主题不能把已有深色误判为浅色');
  });

  test('系统语言 API 失败不阻止外观 API，已保存项目不参与设置写入', async () => {
    const env = preferencesRuntime();
    env.app.setLanguage = () => { throw new Error('language unavailable'); };
    await env.Service.save(env.context, { language: 'en', colorMode: 'dark', reduceMotion: true });
    assert.deepEqual(env.calls, [['color', 0]]);
    assert.equal(env.published.get('lumenIsDarkMode'), true);
    assert.deepEqual([...env.data.keys()], ['appearance-v1']);
  });

  test('写盘期间离开页面导致宿主失效，不把已保存偏好误报成写盘失败', async () => {
    const env = preferencesRuntime();
    env.store.flush = async () => { env.context.getApplicationContext = () => { throw new Error('context destroyed'); }; };
    await env.Service.save(env.context, { language: 'en', colorMode: 'dark', reduceMotion: true });
    assert.equal(JSON.parse(env.data.get('appearance-v1')).language, 'en');
    assert.equal(env.published.get('lumenLanguage'), 'en');
    assert.equal(env.published.get('lumenIsDarkMode'), true);
    assert.equal(env.published.get('lumenSettingsSaving'), false);
  });

  test('写盘失败回退偏好缓存，不改变已发布语言和主题；重试可成功', async () => {
    const env = preferencesRuntime();
    env.Service.initialize(env.context);
    env.store.flush = async () => { throw new Error('disk full'); };
    await assert.rejects(env.Service.save(env.context, { language: 'en', colorMode: 'dark', reduceMotion: true }), /disk full/);
    assert.equal(env.data.get('appearance-v1'), '');
    assert.equal(env.published.get('lumenLanguage'), 'zh-Hans');
    assert.equal(env.published.get('lumenSettingsSaving'), false);
    env.store.flush = async () => {};
    await env.Service.save(env.context, { language: 'en', colorMode: 'dark', reduceMotion: true });
    assert.equal(env.published.get('lumenLanguage'), 'en');
  });

  for (const operation of ['getPreferencesSync', 'getSync', 'putSync']) {
    test(`${operation}失败如实拒绝保存、释放串行锁且不发布未保存偏好`, async () => {
      const env = preferencesRuntime();
      env.Service.initialize(env.context);
      const target = operation === 'getPreferencesSync' ? env.preferences : env.store;
      const actual = target[operation];
      target[operation] = () => { throw new Error(`injected ${operation}`); };
      await assert.rejects(env.Service.save(env.context, { language: 'en', colorMode: 'dark', reduceMotion: true }),
        new RegExp(`injected ${operation}`));
      assert.equal(env.published.get('lumenSettingsSaving'), false);
      assert.equal(env.published.get('lumenLanguage'), 'zh-Hans');
      assert.equal(env.data.get('appearance-v1'), '');
      target[operation] = actual;
      await env.Service.save(env.context, { language: 'en', colorMode: 'dark', reduceMotion: true });
      assert.equal(env.published.get('lumenLanguage'), 'en');
    });
  }

  test('设置页关闭重开时，未完成写盘不会允许另一旧快照并发覆盖', async () => {
    const env = preferencesRuntime();
    env.Service.initialize(env.context);
    let release;
    env.store.flush = () => new Promise(resolve => { release = resolve; });
    const first = env.Service.save(env.context, { language: 'en', colorMode: 'dark', reduceMotion: false });
    assert.equal(env.published.get('lumenSettingsSaving'), true);
    await assert.rejects(env.Service.save(env.context, { language: 'zh-Hans', colorMode: 'light', reduceMotion: false }), /in progress/);
    release();
    await first;
    assert.equal(JSON.parse(env.data.get('appearance-v1')).language, 'en');
    assert.equal(env.published.get('lumenSettingsSaving'), false);
  });

  test('偏好损坏及系统接口异常不阻断打开作品', () => {
    const env = preferencesRuntime('{broken');
    env.app.setColorMode = () => { throw new Error('temporarily unavailable'); };
    env.Service.initialize(env.context);
    assert.equal(env.published.get('lumenLanguage'), 'zh-Hans');
    assert.equal(env.published.get('lumenColorMode'), 'system');
  });
});
