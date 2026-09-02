import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test, { describe } from 'node:test';
import * as structure from '../entry/src/main/ets/services/editor/LayerStructureMath.ts';
import { normalizePhotographicMasterCurve } from
  '../entry/src/main/ets/services/render/PhotographicCurveMath.ts';
import {
  M4_COLOR_MIGRATION_VERSION,
  M4_NEW_PROJECT_F16_DEFAULT_ENABLED,
  assessM4ColorMigration,
  planM4ColorMigration
} from '../entry/src/main/ets/models/DocumentColorMigrationMath.ts';
import {
  LEGACY_SRGB_UNORM8_PIPELINE,
  LINEAR_REC2020_F16_DISPLAY_PIPELINE,
  LINEAR_REC2020_F16_PIPELINE,
  assertScenePixelLayerAdditionAllowed
} from '../entry/src/main/ets/models/DocumentColorPipeline.ts';
import { Editor, History, Pipeline, production } from './helpers/data-safety-production.mjs';

function layer(overrides = {}) {
  return {
    id: 'photo', type: '图片', effectivelyVisible: true, hasPixelAsset: true,
    toneModelVersion: 1, spatialModelVersion: 1, hslModelVersion: 1,
    sceneLinearVerified: false, ...overrides
  };
}

function request(overrides = {}) {
  return {
    currentPipeline: LEGACY_SRGB_UNORM8_PIPELINE,
    inputReference: 'DISPLAY_REFERRED', appearanceAccepted: true,
    layers: [layer()], ...overrides
  };
}

describe('M4 explicit whole-project color migration', () => {
  test('new-project F16 default remains closed until device and sample evidence exists', () => {
    assert.equal(M4_NEW_PROJECT_F16_DEFAULT_ENABLED, false);
    assert.equal(M4_COLOR_MIGRATION_VERSION, 'M4_EXPLICIT_PROJECT_MIGRATION_V1');
  });

  test('appearance-changing migration cannot be planned without explicit confirmation', () => {
    assert.throws(() => planM4ColorMigration(request({ appearanceAccepted: false })),
      /需要用户明确确认可能的外观变化/);
    assert.throws(() => planM4ColorMigration(request({
      currentPipeline: LINEAR_REC2020_F16_PIPELINE, appearanceAccepted: false
    })), /需要用户明确确认可能的外观变化/);
  });

  test('UI assessment shares the formal planner and explains unavailable scene migration', () => {
    const display = assessM4ColorMigration({
      currentPipeline: LEGACY_SRGB_UNORM8_PIPELINE,
      inputReference: 'DISPLAY_REFERRED', layers: [layer()]
    });
    const scene = assessM4ColorMigration({
      currentPipeline: LEGACY_SRGB_UNORM8_PIPELINE,
      inputReference: 'SCENE_REFERRED', layers: [layer()]
    });
    assert.equal(display.available, true);
    assert.equal(display.recipeLayerCount, 1);
    assert.equal(scene.available, false);
    assert.match(scene.blocker, /没有可信 scene-linear 证据/);
    assert.deepEqual(scene.disclosures, display.disclosures);
  });

  test('scene documents reject ordinary pixels before mutation and allow verified linear RAW pixels', () => {
    assert.throws(() => assertScenePixelLayerAdditionAllowed(
      { ...LINEAR_REC2020_F16_PIPELINE, version: 2, inputReference: 'SCENE_REFERRED' }, false
    ), /不能直接加入普通显示编码素材/);
    assert.doesNotThrow(() => assertScenePixelLayerAdditionAllowed(
      { ...LINEAR_REC2020_F16_PIPELINE, version: 2, inputReference: 'SCENE_REFERRED' }, true
    ));
    assert.doesNotThrow(() => assertScenePixelLayerAdditionAllowed(LEGACY_SRGB_UNORM8_PIPELINE, false));
    const scene = Editor.createBlankSession(640, 480);
    scene.document.colorPipeline = { ...LINEAR_REC2020_F16_PIPELINE, version: 2,
      inputReference: 'SCENE_REFERRED' };
    assert.throws(() => Editor.addBlankLayer(scene, '/app/files/blank.png'), /不能直接加入未验证/);
    assert.throws(() => Editor.addTextLayer(scene, {
      assetUri: '/app/files/text.png', width: 2, height: 2, content: 'x', fontSize: 12,
      color: '#fff', fontWeight: 'regular', alignment: 'left', letterSpacing: 0, lineHeight: 1,
      shadowEnabled: false, shadowColor: '#000', shadowBlur: 0, shadowOffsetX: 0, shadowOffsetY: 0
    }), /只能包含已验证/);
  });

  test('display-referred migration upgrades every recipe in one versioned plan and copies the target', () => {
    const plan = planM4ColorMigration(request({
      layers: [
        layer({ id: 'bottom' }),
        layer({ id: 'already-v2', toneModelVersion: 2, spatialModelVersion: 2, hslModelVersion: 2 }),
        layer({ id: 'adjustment', type: '调整图层', hasPixelAsset: false })
      ]
    }));
    assert.equal(plan.version, M4_COLOR_MIGRATION_VERSION);
    assert.deepEqual(plan.targetPipeline, LINEAR_REC2020_F16_DISPLAY_PIPELINE);
    assert.deepEqual(plan.recipeLayerIds, ['bottom', 'adjustment']);
    assert.equal(plan.changesAppearance, true);
    assert.ok(plan.disclosures.some(value => value.includes('Orton')));
    assert.ok(plan.disclosures.some(value => value.includes('撤销')));
    plan.targetPipeline.version = 99;
    assert.equal(LINEAR_REC2020_F16_DISPLAY_PIPELINE.version, 2,
      'a caller cannot mutate the repository color contract through a migration plan');
  });

  test('scene-referred is fail-closed for every pixel layer, including currently hidden layers', () => {
    assert.throws(() => planM4ColorMigration(request({
      inputReference: 'SCENE_REFERRED',
      layers: [layer({ id: 'raw-result', type: 'RAW 显影', sceneLinearVerified: true }),
        layer({ id: 'hidden-jpeg', effectivelyVisible: false })]
    })), /hidden-jpeg.*没有可信 scene-linear 证据/);
    assert.throws(() => planM4ColorMigration(request({
      inputReference: 'SCENE_REFERRED', layers: [layer({ hasPixelAsset: false })]
    })), /至少需要一个已验证的像素图层/);
    const plan = planM4ColorMigration(request({
      inputReference: 'SCENE_REFERRED',
      layers: [layer({ type: 'RAW 显影', sceneLinearVerified: true })]
    }));
    assert.equal(plan.targetPipeline.inputReference, 'SCENE_REFERRED');
  });

  test('visible undeveloped RAW, duplicate evidence and malformed current contracts are rejected', () => {
    assert.throws(() => planM4ColorMigration(request({ layers: [layer({ type: 'RAW' })] })),
      /尚未显影的 RAW/);
    assert.doesNotThrow(() => planM4ColorMigration(request({
      layers: [layer({ type: 'RAW', effectivelyVisible: false })]
    })));
    assert.throws(() => planM4ColorMigration(request({
      layers: [layer(), layer()]
    })), /证据无效或重复/);
    assert.throws(() => planM4ColorMigration(request({
      currentPipeline: { ...LEGACY_SRGB_UNORM8_PIPELINE, sampleType: 'F16' }
    })), /工作域合同无效/);
  });

  test('an already migrated document is a no-op and needs no second appearance confirmation', () => {
    const plan = planM4ColorMigration(request({
      currentPipeline: LINEAR_REC2020_F16_DISPLAY_PIPELINE,
      appearanceAccepted: false,
      layers: [layer({ toneModelVersion: 2, spatialModelVersion: 2, hslModelVersion: 2 })]
    }));
    assert.equal(plan.changesAppearance, false);
    assert.deepEqual(plan.recipeLayerIds, []);
  });

  test('production migration is one immutable, undoable whole-project history transition', () => {
    const Service = production('services/editor/F16ProjectMigrationService.ets',
      'F16ProjectMigrationService', {
        planM4ColorMigration, AdjustmentPipelineService: Pipeline,
        normalizePhotographicMasterCurve, EditorSessionService: Editor, ...structure
      });
    let original = Editor.createSessionFromAsset({
      source: '文件', uri: '/app/files/photo.jpg', fileName: 'photo.jpg', extension: 'jpg',
      isRawCandidate: false, sizeText: '1 MB', sizeBytes: 1_000_000, modifiedTimeText: '',
      isOriginalPhoto: true, pixelWidth: 640, pixelHeight: 480
    });
    const legacy = Editor.getLayerAdjustments(original, original.selectedLayerId);
    legacy.toneModelVersion = 1;
    legacy.spatialModelVersion = 1;
    legacy.hslModelVersion = 1;
    original = Editor.setLayerAdjustments(original, original.selectedLayerId, legacy);
    original.dirty = false;
    const migrated = Service.migrate(original, 'DISPLAY_REFERRED', true);
    const migratedLayer = Editor.getLayerAdjustments(migrated.session, migrated.session.selectedLayerId);
    assert.equal(original.document.colorPipeline, undefined);
    assert.equal(Editor.getLayerAdjustments(original, original.selectedLayerId).toneModelVersion, 1);
    assert.equal(migrated.session.document.colorPipeline.inputReference, 'DISPLAY_REFERRED');
    assert.deepEqual([
      migratedLayer.toneModelVersion, migratedLayer.spatialModelVersion, migratedLayer.hslModelVersion
    ], [2, 2, 2]);
    assert.equal(migrated.session.dirty, true);

    const history = new History(10);
    history.reset(original);
    history.push(migrated.session);
    const restored = history.undo().session;
    assert.equal(restored.document.colorPipeline, undefined);
    assert.equal(Editor.getLayerAdjustments(restored, restored.selectedLayerId).toneModelVersion, 1);
  });

  test('production migration and preview routing retain the audited invariants', () => {
    const migration = readFileSync(new URL(
      '../entry/src/main/ets/services/editor/F16ProjectMigrationService.ets', import.meta.url), 'utf8');
    const coordinator = readFileSync(new URL(
      '../entry/src/main/ets/services/render/EditorPreviewCoordinator.ets', import.meta.url), 'utf8');
    const page = readFileSync(new URL(
      '../entry/src/main/ets/pages/EditorDocumentPageController.ets', import.meta.url), 'utf8');
    const controller = readFileSync(new URL(
      '../entry/src/main/ets/pages/EditorColorMigrationPageController.ets', import.meta.url), 'utf8');
    const dialog = readFileSync(new URL(
      '../entry/src/main/ets/components/LumenColorMigrationDialog.ets', import.meta.url), 'utf8');
    const index = readFileSync(new URL(
      '../entry/src/main/ets/pages/Index.ets', import.meta.url), 'utf8');
    const sessions = readFileSync(new URL(
      '../entry/src/main/ets/services/editor/EditorSessionService.ets', import.meta.url), 'utf8');
    assert.match(migration, /EditorSessionService\.cloneSession\(session\)/);
    assert.match(migration, /toneModelVersion\s*=\s*2/);
    assert.match(migration, /spatialModelVersion\s*=\s*2/);
    assert.match(migration, /hslModelVersion\s*=\s*2/);
    assert.match(coordinator, /colorPipeline:\s*session\.document\.colorPipeline/);
    assert.match(coordinator, /requiresCompositeCanvas\(session[\s\S]*LINEAR_REC2020_F16/);
    assert.match(page, /if \(this\.requiresCompositeCanvas\(session\)\)[\s\S]*requestCanvasPreview/);
    assert.match(controller, /F16ProjectMigrationService\.migrate\([\s\S]*true\)/);
    assert.match(controller, /bridge\.updateSession\(result\.session, true\)/);
    assert.doesNotMatch(controller, /pushHistory/);
    assert.match(dialog, /我已阅读并接受上述外观变化/);
    assert.match(dialog, /this\.appearanceAccepted &&/);
    assert.match(index, /showProjectColorMigration:/);
    assert.match(sessions, /inputReference === 'SCENE_REFERRED'/);
    assert.doesNotMatch(page,
      /if \(rasterDraft\) this\.requestInteractivePreview\(bridge\);\s*if \(this\.requiresCompositeCanvas/,
      'F16 interaction must not start the legacy per-layer raster path beside the full canvas');
  });
});
