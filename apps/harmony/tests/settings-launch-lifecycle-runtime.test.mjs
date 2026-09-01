import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import { describe, test } from 'node:test';
import { resolveEditorBackAction } from '../entry/src/main/ets/services/editor/EditorBackNavigationMath.ts';

const source = (path) => readFileSync(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');

function launchRuntime({ active = true, reduceMotion = false, screenReader = false, homeVisible = true } = {}) {
  const code = source('components/LumenLaunchTransition.ets');
  const methods = code.slice(code.indexOf('  private finish()'), code.indexOf('  build()'));
  const timers = new Map();
  const animations = [];
  let timerId = 0;
  const Runtime = runInNewContext(stripTypeScriptTypes(`class Subject { ${methods} }\nSubject;`), {
    accessibility: { isScreenReaderOpenSync: () => screenReader }, Curve: { Friction: 'friction' },
    setTimeout: (callback) => { timers.set(++timerId, callback); return timerId; },
    clearTimeout: (id) => timers.delete(id)
  });
  const component = Object.assign(new Runtime(), { active, reduceMotion, homeVisible, progress: 0,
    viewportWidth: 1280, viewportHeight: 800, timer: -1, scheduled: false,
    getUIContext: () => ({ animateTo: (options, update) => { animations.push(options); update(); } }) });
  const tick = () => { for (const [id, callback] of [...timers]) { timers.delete(id); callback(); } };
  return { component, timers, animations, tick };
}

describe('设置返回与启动过渡的真实生命周期', () => {
  test('兼容性是设置内二级页，反馈先关闭，随后逐级返回且保留编辑会话', () => {
    const code = source('pages/Index.ets');
    const method = code.slice(code.indexOf('  onBackPress()'), code.indexOf('  private activeGlobalDialog()'));
    const back = runInNewContext(stripTypeScriptTypes(`(function ${method.trim()})`), { resolveEditorBackAction });
    const session = { document: { projectId: 'working' }, dirty: true };
    const page = { currentView: 'editor', editorSession: session,
      shellState: { showSettings: true, showFormatCompatibility: true, showOnboardingGuide: false },
      feedbackState: { showFeedbackDialog: true }, rawState: {}, exportState: {},
      projectState: { pendingDeleteProjectId: '' }, batchState: {},
      maskState: {}, selectionState: {}, repairState: {}, sourceFrameState: {}, chromeState: {},
      workflowState: { selectedWorkflowKind: '', workflowWorkbenchJobId: '' }, layerCreationState: { generalLayerDialogMode: '' } };
    assert.equal(back.call(page), true);
    assert.equal(page.feedbackState.showFeedbackDialog, false);
    assert.equal(page.shellState.showFormatCompatibility, true);
    assert.equal(back.call(page), true);
    assert.equal(page.shellState.showFormatCompatibility, false);
    assert.equal(page.shellState.showSettings, true);
    assert.equal(back.call(page), true);
    assert.equal(page.shellState.showSettings, false);
    assert.equal(page.currentView, 'editor');
    assert.equal(page.editorSession, session);
  });

  test('关闭指南、反馈和设置逐层返回，不卸载编辑项目或触发返回首页', () => {
    const code = source('pages/Index.ets');
    const method = code.slice(code.indexOf('  onBackPress()'), code.indexOf('  private activeGlobalDialog()'));
    const back = runInNewContext(stripTypeScriptTypes(`(function ${method.trim()})`), { resolveEditorBackAction });
    const document = { id: 'working-project', layers: [{ id: 'layer', exposure: 1.2 }] };
    const session = { document, dirty: true };
    let exits = 0;
    const page = { currentView: 'editor', editorSession: session,
      shellState: { showSettings: true, showOnboardingGuide: true },
      feedbackState: { showFeedbackDialog: false }, rawState: {}, exportState: {}, projectState: {}, batchState: {},
      maskState: {}, selectionState: {}, repairState: {}, sourceFrameState: {}, chromeState: {},
      workflowState: { selectedWorkflowKind: '', workflowWorkbenchJobId: '' },
      layerCreationState: { generalLayerDialogMode: '' },
      completeOnboardingGuide() { this.shellState.showOnboardingGuide = false; },
      cancelCropDraft() { exits++; }, editorProjectLifecycleController: { openHome: () => exits++ } };
    assert.equal(back.call(page), true);
    assert.equal(page.shellState.showSettings, true);
    page.feedbackState.showFeedbackDialog = true;
    assert.equal(back.call(page), true);
    assert.equal(page.feedbackState.showFeedbackDialog, false);
    assert.equal(page.shellState.showSettings, true);
    assert.equal(back.call(page), true);
    assert.equal(page.shellState.showSettings, false);
    assert.equal(page.currentView, 'editor');
    assert.equal(page.editorSession, session);
    assert.equal(page.editorSession.document, document);
    assert.equal(page.editorSession.dirty, true);
    assert.equal(exits, 0);
  });

  test('冷启动等有效布局后只播一次，完成后暖返回不会重新遮盖页面', () => {
    const env = launchRuntime();
    env.component.viewportWidth = NaN;
    env.component.start();
    assert.equal(env.timers.size, 0);
    env.component.viewportWidth = 1280;
    env.component.start();
    env.component.start();
    assert.equal(env.timers.size, 1);
    env.tick();
    assert.equal(env.animations.length, 1);
    assert.equal(env.animations[0].duration, 520);
    assert.equal(env.component.progress, 1);
    env.animations[0].onFinish();
    assert.equal(env.component.active, false);
    env.component.start();
    assert.equal(env.timers.size, 0);
    assert.equal(env.animations.length, 1);
  });

  test('减少动态、读屏与非首页启动不进入动画；布局后的状态变化取消尚未启动的过渡', () => {
    for (const options of [{ reduceMotion: true }, { screenReader: true }, { homeVisible: false }, { active: false }]) {
      const env = launchRuntime(options);
      env.component.start();
      assert.equal(env.timers.size, 0);
      assert.equal(env.component.active, false);
    }
    for (const field of ['reduceMotion', 'homeVisible']) {
      const env = launchRuntime();
      env.component.start();
      env.component[field] = field === 'reduceMotion';
      env.component.onPresentationChanged();
      env.tick();
      assert.equal(env.animations.length, 0);
      assert.equal(env.component.active, false);
    }
  });

  test('失效 UIContext、页面卸载及动画中途打开项目都不会留下全屏遮罩', () => {
    const env = launchRuntime();
    env.component.getUIContext = () => { throw new Error('context destroyed'); };
    env.component.start();
    env.tick();
    assert.equal(env.component.active, false);
    const disappearing = launchRuntime();
    disappearing.component.start();
    disappearing.component.aboutToDisappear();
    disappearing.tick();
    assert.equal(disappearing.animations.length, 0);
    assert.equal(disappearing.component.active, false);
    const openingProject = launchRuntime();
    openingProject.component.start();
    openingProject.tick();
    openingProject.component.homeVisible = false;
    openingProject.component.onPresentationChanged();
    assert.equal(openingProject.component.active, false);
    openingProject.animations[0].onFinish();
    assert.equal(openingProject.component.active, false);
  });

  test('首页标志落点与大小一致，过渡不接管触摸或读屏焦点', () => {
    const launch = source('components/LumenLaunchTransition.ets');
    const home = source('components/LumenHomeComponents.ets');
    assert.match(launch, /markSize: 96/);
    assert.match(launch, /1 - this\.progress \* 0\.5625/);
    assert.equal(96 * (1 - 0.5625), 42);
    assert.match(home, /markSize: 42/);
    assert.match(launch, /45 - this\.viewportWidth \/ 2/);
    assert.match(launch, /36 - this\.viewportHeight \/ 2/);
    assert.match(launch, /hitTestBehavior\(HitTestMode\.None\)/);
    assert.match(launch, /accessibilityLevel\('no-hide-descendants'\)/);
    assert.match(home, /\.opacity\(this\.launchActive \? 0 : 1\)/);
  });
});
