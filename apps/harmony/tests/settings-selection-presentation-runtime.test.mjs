import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import { describe, test } from 'node:test';

const source = path => readFileSync(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');
const choice = source('components/LumenSettingsChoice.ets');
const page = source('components/LumenSettingsPage.ets');

// 执行真实子组件 build 的属性表达式；仅替换平台 Button/主题边界，不冒充 ArkUI 渲染器。
function choiceRuntime() {
  const styles = [];
  const body = choice.slice(choice.indexOf('export struct')).replace('export struct', 'class').replaceAll('@Prop ', '');
  const Component = runInNewContext(stripTypeScriptTypes(`${body}\nLumenSettingsChoice;`), {
    ButtonType: { Normal: 'normal' }, FontWeight: { Medium: 'medium', Regular: 'regular' },
    resolveLumenTheme: dark => ({ accent: dark ? 'dark-accent' : 'light-accent',
      accentText: 'on-accent', textPrimary: 'primary', control: 'control' }),
    Button(label) {
      const style = { label };
      styles.push(style);
      const chain = new Proxy({}, { get: (_, key) => value => { style[key] = value; return chain; } });
      return chain;
    }
  });
  return { component: new Component(), styles };
}

function choicesFor(state) {
  const configs = [...page.matchAll(/LumenSettingsChoice\((\{[\s\S]*?\})\)\.layoutWeight/g)];
  return configs.map(match => runInNewContext(`(function() { return ${match[1]}; })`).call(state));
}

describe('设置选项的真实展示表达式与响应式绑定合同', () => {
  test('父组件直接把当前语言/主题传给 @Prop，不经按值 Builder 或强制销毁重建', () => {
    assert.match(choice, /@Prop selected: boolean/);
    assert.doesNotMatch(page, /private choice\(|this\.choice\(/);
    assert.doesNotMatch(page, /\.id\(|ForEach\(/);
    assert.equal([...page.matchAll(/selected: this\.language ===/g)].length, 2);
    assert.equal([...page.matchAll(/selected: this\.colorMode ===/g)].length, 3);
    assert.equal([...page.matchAll(/busy: this\.busy, onSelect:/g)].length, 5);
  });

  test('同一组件 props 更新后高亮、文字、可访问选中态和保存中禁用一致', () => {
    const env = choiceRuntime();
    for (const [selected, isDarkMode, busy] of [[false, true, false], [true, true, false],
      [true, false, true], [false, false, false]]) {
      Object.assign(env.component, { label: '选项', selected, isDarkMode, busy });
      env.component.build();
      const style = env.styles.at(-1);
      assert.equal(style.accessibilitySelected, selected);
      assert.equal(style.backgroundColor, selected ? (isDarkMode ? 'dark-accent' : 'light-accent') : 'control');
      assert.equal(style.fontColor, selected ? 'on-accent' : 'primary');
      assert.equal(style.enabled, !busy);
      assert.equal(style.height, 48);
    }
  });

  test('两种语言、三种外观切换后各组选中项唯一，真实回调传递原枚举', () => {
    const calls = [];
    const state = { language: 'zh-Hans', colorMode: 'system', isDarkMode: true, busy: false,
      text: text => text, onLanguage: value => calls.push(['language', value]),
      onColorMode: value => calls.push(['color', value]) };
    for (const language of ['zh-Hans', 'en']) {
      for (const colorMode of ['system', 'dark', 'light']) {
        Object.assign(state, { language, colorMode });
        const configs = choicesFor(state);
        assert.equal(configs.length, 5);
        assert.deepEqual(configs.map(item => item.selected), [language === 'zh-Hans', language === 'en',
          colorMode === 'system', colorMode === 'dark', colorMode === 'light']);
        assert.equal(configs.slice(0, 2).filter(item => item.selected).length, 1);
        assert.equal(configs.slice(2).filter(item => item.selected).length, 1);
        for (const config of configs) {
          const env = choiceRuntime();
          Object.assign(env.component, config);
          env.component.build();
          assert.equal(env.styles.at(-1).accessibilitySelected, config.selected);
          env.styles.at(-1).onClick();
        }
      }
    }
    assert.deepEqual(calls.slice(0, 5), [['language', 'zh-Hans'], ['language', 'en'],
      ['color', 'system'], ['color', 'dark'], ['color', 'light']]);
  });

  test('兼容性页是只读二级设置，模型由编排层提供且不另存一份相机清单', () => {
    const section = source('pages/SettingsPageSection.ets');
    const compatibility = source('components/LumenFormatCompatibilityPage.ets');
    assert.match(section, /FormatCompatibilityService\.snapshot\(\)/);
    assert.match(section, /if \(this\.showCompatibility\)/);
    assert.match(section, /sections: this\.compatibility\.sections, cameras: this\.compatibility\.verifiedCameras/);
    assert.match(section, /onClose: this\.onCloseCompatibility/);
    assert.match(compatibility, /@Prop language:/);
    assert.doesNotMatch(compatibility, /from ['"][^'"]*services\/|Canon|Nikon|Sony/);
    assert.match(page, /this\.linkRow\('格式与相机兼容性'[\s\S]*this\.onCompatibility\)/);
  });
});
