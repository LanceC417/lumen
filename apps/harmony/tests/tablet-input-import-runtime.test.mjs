import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import test, { describe } from 'node:test';
import { desktopEditorInputEnabled, editorBrushPressure } from '../entry/src/main/ets/services/editor/EditorInputPolicy.ts';
import { isRawCandidateExtension, rawReleaseReady, RAW_UNAVAILABLE_MESSAGE, RAW_FILE_SUFFIX_FILTER } from '../entry/src/main/ets/services/raw/RawFormatPolicy.ts';
import { isReleasePhotoExtension, matchesReleasePhotoSignature, RELEASE_PHOTO_FILE_SUFFIX_FILTER } from '../entry/src/main/ets/services/import/PhotoImportPolicy.ts';
import { LUMEN_HOME_TRANSLATIONS } from '../entry/src/main/ets/constants/LumenHomeTranslations.ts';

const source = (path) => readFileSync(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');
function loadClass(path, name, dependencies = {}) {
  const code = source(path);
  const body = code.slice(code.indexOf(`export class ${name}`)).replace('export class', 'class');
  return runInNewContext(stripTypeScriptTypes(`${body}\n${name};`), dependencies);
}

describe('tablet-only runtime input and import boundaries', () => {
  test('desktop shortcuts never consume a numeric input key or execute editor commands', () => {
    assert.equal(desktopEditorInputEnabled(), false);
    const Controller = loadClass('pages/EditorCommandPageController.ets', 'EditorCommandPageController', {
      desktopEditorInputEnabled,
      EditorKeyboardController: { resolve() { assert.fail('desktop adapter must remain disconnected'); } }
    });
    const bridge = new Proxy({}, { get() { assert.fail('touch-only keyboard boundary must not inspect or mutate the session'); } });
    for (const keyCode of [0, 8, 13, 27, 48, 49, 83]) {
      assert.equal(new Controller().handleKey({ keyCode, type: 'down' }, bridge), false);
    }
  });

  test('mouse, wheel and modifier state stay inert without changing touch input', () => {
    const Controller = loadClass('services/editor/EditorDesktopInputController.ets', 'EditorDesktopInputController', {
      desktopEditorInputEnabled,
      resolveDesktopAxisMotion() { assert.fail('desktop wheel math must not execute'); }
    });
    const controller = new Controller();
    controller.setModifiers({ control: true, meta: true, shift: true });
    controller.setSpacePressed(true);
    assert.equal(controller.commandPressed(), false);
    assert.equal(controller.shiftPressed(), false);
    assert.equal(controller.layerMoveBlocked(), false);
    const event = new Proxy({}, { get() { assert.fail('unconnected platform events must not be queried'); } });
    assert.equal(controller.resolveAxis(event, false), undefined);
    assert.equal(controller.resolveMouse(event).action, 'none');
    assert.equal(controller.resolveMouse(event).consume, false);
    for (const pressure of [undefined, 0, 0.05, 0.5, 1, -1, NaN, Infinity]) {
      assert.equal(editorBrushPressure(pressure), 1, 'unverified pressure cannot change a touch brush stroke');
    }
    for (const name of ['LocalRepairToolController', 'SourceFrameBrushController', 'SelectionToolController', 'LayerMaskPageController']) {
      const code = source(`pages/${name}.ets`);
      assert.match(code, /editorBrushPressure\(touch\.pressure\)/);
      assert.doesNotMatch(code, /touch\.pressure\s*===|Math\.min\(1, touch\.pressure\)/);
    }
    const panel = source('components/LumenEditorAdjustmentPanel.ets');
    assert.match(panel, /TextInput\(/);
    assert.match(panel, /commitExactEdit\(/);
  });

  test('project actions retain a 44vp touch target around the geometrically centered overflow glyph', () => {
    const home = source('components/LumenHomeComponents.ets');
    const project = home.slice(home.indexOf('export struct LumenHomeProjectTile'), home.indexOf('export struct LumenWorkflowCard'));
    assert.match(project, /LumenOverflowIcon\(\{ iconSize: 20, color: '#FFFFFF' \}\)/);
    assert.match(project, /\.width\(28\)\s*\.height\(28\)/);
    assert.match(project, /\.width\(44\)\s*\.height\(44\)/);
    assert.match(project, /\.position\(\{ x: 200, y: 0 \}\)/);
    assert.doesNotMatch(project, /this\.raw \? 'RAW'/);
    assert.match(project, /\.bindMenu\(this\.projectMenu/);
    assert.match(home, /title: '从图库打开'[\s\S]{0,250}onAction\('gallery'\)/);
    assert.match(home, /title: '从文件打开'[\s\S]{0,250}onAction\('import'\)/);
    assert.match(home, /onOpenSettings: this\.onOpenSettings/);
  });

  test('stylus contact uses touch behavior and canvas mouse callbacks cannot alter a session', () => {
    const Controller = loadClass('pages/EditorCanvasInteractionController.ets', 'EditorCanvasInteractionController', {
      desktopEditorInputEnabled,
      EditorDesktopInputController: class {}
    });
    const controller = new Controller();
    const chrome = { activePanInputType: 'stylus' };
    const unreadable = new Proxy({}, { get() { assert.fail('specialized input must remain disconnected'); } });
    controller.updateInputMode(chrome, unreadable);
    assert.equal(chrome.activePanInputType, 'touch');
    controller.handleMouse(unreadable, unreadable);
    controller.handleAxis(unreadable, unreadable);
    controller.selectFromDesktopContext(unreadable, 'layer-1', unreadable);
  });

  test('mask editing keeps two-finger viewport translation without turning one-finger drawing into pan', () => {
    const updates = [];
    const Controller = loadClass('pages/EditorCanvasInteractionController.ets', 'EditorCanvasInteractionController', {
      desktopEditorInputEnabled,
      EditorDesktopInputController: class {},
      EditorSessionService: {
        updateViewport(session, viewport) { return { ...session, viewport }; }
      },
      FIT_ZOOM: 1,
      EDITOR_CANVAS_WIDTH: 900,
      EDITOR_CANVAS_HEIGHT: 600,
      setTimeout(callback) { callback(); return 1; },
      clearTimeout() {}
    });
    const controller = new Controller();
    let session = { viewport: { zoom: 2, offsetX: 0, offsetY: 0, rotation: 0 } };
    const bridge = {
      chrome: { editorStatusMessage: '' },
      getSession: () => session,
      updateSession(next) { session = next; updates.push(next.viewport); },
      fitScale: () => 1
    };
    controller.startPinch(bridge, { pinchCenterX: 100, pinchCenterY: 100 }, true);
    controller.updatePinch(bridge, { scale: 1, pinchCenterX: 140, pinchCenterY: 120 });
    controller.finishPinch(bridge);
    assert.ok(updates.length > 0);
    assert.equal(session.viewport.zoom, 2);
    assert.equal(session.viewport.offsetX, 20);
    assert.equal(session.viewport.offsetY, 10);
    assert.equal(session.viewport.rotation, 0);

    const canvas = source('components/LumenEditorCanvasLayer.ets');
    assert.match(canvas, /PanGesture\(\{ fingers: 1[\s\S]*?!this\.state\.maskEditing/,
      'one finger must remain reserved for mask drawing');
    assert.match(canvas, /onPinchStart\(event, this\.state\.maskEditing\)/,
      'only the existing two-finger gesture may opt into center translation');
  });

  test('home translations cover the controls but never translate user project names', () => {
    const home = source('components/LumenHomeComponents.ets');
    for (const match of home.matchAll(/lumenText\('([^']+)'/g)) {
      assert.ok(LUMEN_HOME_TRANSLATIONS[match[1]], `missing English home text: ${match[1]}`);
    }
    for (const [key, value] of Object.entries(LUMEN_HOME_TRANSLATIONS)) {
      assert.ok(value.trim().length > 0, key);
      assert.doesNotMatch(value, /[\u4e00-\u9fff]/, key);
    }
    assert.match(home, /Text\(this\.projectName\)/);
    assert.doesNotMatch(home, /lumenText\(this\.projectName/);
    assert.match(home, /@StorageLink\('lumenLanguage'\)/);
    assert.doesNotMatch(home, /开发验证|工程提示|质量门禁|发布门禁/);
  });

  function imports(selectedUri = 'file:///photo.jpg', header = new Uint8Array([0xFF, 0xD8, 0xFF])) {
    const calls = [];
    const photoAccessHelper = {
      PhotoSelectOptions: class {}, PhotoViewMIMETypes: { IMAGE_TYPE: 'image/*' },
      PhotoViewPicker: class { async select() { calls.push('gallery'); return { photoUris: [selectedUri], isOriginalPhoto: true }; } }
    };
    const picker = {
      DocumentSelectOptions: class {},
      DocumentViewPicker: class { async select() { calls.push('file'); return [selectedUri]; } }
    };
    const ImportService = loadClass('services/import/ImportService.ets', 'ImportService', {
      photoAccessHelper, picker, isRawCandidateExtension, rawReleaseReady, RAW_UNAVAILABLE_MESSAGE, RAW_FILE_SUFFIX_FILTER,
      isReleasePhotoExtension, matchesReleasePhotoSignature, RELEASE_PHOTO_FILE_SUFFIX_FILTER,
      toUserFacingErrorMessage: (message) => message
    });
    ImportService.readStat = async () => { calls.push('stat'); return { sizeBytes: 100, modifiedTimeSeconds: 0 }; };
    ImportService.readHeader = async () => { calls.push('signature'); return { bytes: header, length: header.length }; };
    ImportService.readDimensions = async () => { calls.push('dimensions'); return { width: 2, height: 2, orientation: 1 }; };
    ImportService.assertTemporarySpace = async () => { calls.push('space'); };
    ImportService.copyIntoLibrary = async () => { calls.push('copy'); return '/managed/photo.jpg'; };
    ImportService.createOrientedDisplayProxy = async () => { calls.push('preview'); return '/managed/display.png'; };
    return { ImportService, calls };
  }

  test('RAW uses the file engine path without asking ImageKit to decode the original first', async () => {
    assert.equal(rawReleaseReady(), true);
    for (const uri of ['file:///DSC_001.DNG', 'file:///DSC_001.CR3', 'file:///DSC_001.NEF']) {
      const { ImportService, calls } = imports(uri);
      const asset = await ImportService.pickRawFromFile({});
      assert.equal(asset.isRawCandidate, true);
      assert.equal(asset.displayUri, undefined, 'LibRaw preview is produced by the next RAW preparation stage');
      assert.deepEqual(calls, ['file', 'stat', 'space', 'copy']);
      assert.equal(calls.includes('signature'), false);
      assert.equal(calls.includes('dimensions'), false);
      assert.equal(calls.includes('preview'), false);
    }
  });

  test('gallery and file photos still validate real content; renamed RAW cannot import as JPEG', async () => {
    for (const method of ['pickFromPhotoLibrary', 'pickFromFile']) {
      const { ImportService, calls } = imports();
      const asset = await ImportService[method]({});
      assert.equal(asset.isRawCandidate, false);
      assert.equal(asset.displayUri, '/managed/display.png');
      assert.ok(calls.indexOf('signature') < calls.indexOf('copy'));
      assert.ok(calls.includes('preview'));
      const disguised = imports('file:///renamed.jpg', new Uint8Array([0x49, 0x49, 0x2A, 0x00]));
      await assert.rejects(disguised.ImportService[method]({}), /内容与 JPEG|内容与 JPG/);
      assert.equal(disguised.calls.includes('copy'), false);
      assert.equal(disguised.calls.includes('preview'), false);
    }
  });
});
