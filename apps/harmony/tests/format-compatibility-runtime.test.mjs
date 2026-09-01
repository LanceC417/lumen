import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { describe, test } from 'node:test';
import { isReleasePhotoExtension } from '../entry/src/main/ets/services/import/PhotoImportPolicy.ts';
import { CLIPBOARD_RENDERED_IMAGE_EXTENSIONS } from '../entry/src/main/ets/services/import/ClipboardImageFormatPolicy.ts';
import { isRawCandidateExtension, RAW_CANDIDATE_EXTENSIONS, RAW_DNG_MIME_TYPES, rawReleaseReady, rawReleaseCameraEvidence }
  from '../entry/src/main/ets/services/raw/RawFormatPolicy.ts';
import { workflowInputExtensions } from '../entry/src/main/ets/services/workflow/WorkflowAssetPreflightMath.ts';
import { resolveWorkflowEntryAvailability } from '../entry/src/main/ets/services/workflow/WorkflowAvailabilityMath.ts';
import { describeExportPrecision } from '../entry/src/main/ets/services/render/ExportPrecisionMath.ts';
import { LUMEN_HOME_TRANSLATIONS } from '../entry/src/main/ets/constants/LumenHomeTranslations.ts';
import { LUMEN_SETTINGS_TRANSLATIONS } from '../entry/src/main/ets/constants/LumenSettingsTranslations.ts';
import { LUMEN_EDITOR_TRANSLATIONS } from '../entry/src/main/ets/constants/LumenEditorTranslations.ts';
import { LUMEN_DIALOG_TRANSLATIONS } from '../entry/src/main/ets/constants/LumenDialogTranslations.ts';
import { LUMEN_WORKFLOW_TRANSLATIONS } from '../entry/src/main/ets/constants/LumenWorkflowTranslations.ts';
import { LUMEN_WORKFLOW_ERROR_TRANSLATIONS } from '../entry/src/main/ets/constants/LumenWorkflowErrorTranslations.ts';
import { LUMEN_COMPATIBILITY_TRANSLATIONS } from '../entry/src/main/ets/constants/LumenCompatibilityTranslations.ts';
import { translateLumenDynamic } from '../entry/src/main/ets/constants/LumenDynamicTranslations.ts';

function body(path) {
  return readFileSync(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8')
    .replace(/^import[\s\S]*?;\n/gm, '').replace(/export /g, '');
}
function load(path, name, dependencies) {
  return new Function(...Object.keys(dependencies), `${stripTypeScriptTypes(body(path))};return ${name};`)
    (...Object.values(dependencies));
}
function compatibility(debug, overrides = {}) {
  return load('services/settings/FormatCompatibilityService.ets', 'FormatCompatibilityService', {
    isReleasePhotoExtension, CLIPBOARD_RENDERED_IMAGE_EXTENSIONS,
    RAW_CANDIDATE_EXTENSIONS, rawReleaseReady, rawReleaseCameraEvidence,
    workflowInputExtensions, describeExportPrecision,
    WorkflowAvailabilityService: { entry: () => resolveWorkflowEntryAvailability(undefined, debug) },
    ...overrides
  }).snapshot();
}
const item = (model, id) => model.sections.flatMap((section) => section.items).find((entry) => entry.id === id);

describe('设置兼容性模型来源于当前真实格式合同', () => {
  test('普通导入、剪贴板与工作流按各自的真实解码合同陈述', () => {
    const model = compatibility(true);
    assert.equal(item(model, 'photo-jpeg-png').status, 'available');
    assert.equal(item(model, 'photo-tiff-heif').status, 'conditional');
    assert.equal(item(model, 'photo-webp-gif-bmp').status, 'conditional');
    assert.equal(item(model, 'clipboard-uri').status, 'conditional');
    assert.match(item(model, 'clipboard-uri').label, /WebP/);
    assert.equal(item(model, 'workflow-input').status, 'conditional');
    assert.match(item(model, 'workflow-input').label, /TIFF/);
    assert.match(item(model, 'workflow-input').label, /HEIF/);
    assert.match(item(model, 'workflow-input').label, /WebP/);
    assert.match(item(model, 'workflow-input').label, /DNG/);
    assert.equal(item(model, 'workflow-webp').status, 'conditional');
  });

  test('发行工作流状态来自真实编译可用性边界，不由设置声明覆盖', () => {
    const model = compatibility(false);
    assert.equal(item(model, 'workflow-input').status, 'unavailable');
    assert.equal(item(model, 'export-workflow').status, 'unavailable');
    const text = model.sections.map((section) => [section.title, section.note, ...section.items.map((value) => value.detail)].join(' ')).join(' ');
    assert.doesNotMatch(text, /DEBUG|调试|开发验证|门禁|白名单/);
    assert.equal(item(model, 'photo-jpeg-png').status, 'available');
  });

  test('RAW引擎已开放但没有虚填机型或要求Adobe插件', () => {
    const model = compatibility(true);
    assert.equal(model.rawReleaseReady, true);
    assert.deepEqual(model.verifiedCameras, []);
    assert.equal(model.requiresAdobeCameraRaw, false);
    assert.equal(item(model, 'raw-development').status, 'unverified');
    assert.match(item(model, 'raw-development').detail, /LibRaw 0\.22\.2/);
    assert.match(item(model, 'raw-development').detail, /待验证/);
    assert.match(item(model, 'raw-candidates').label, /DNG/);
    assert.match(item(model, 'raw-candidates').detail, /扩展名只代表会进入显影/);
    assert.equal(item(model, 'raw-cameras').status, 'unverified');
    assert.equal(item(model, 'export-other').status, 'unavailable');
  });

  test('TIFF明确容器16位与有效8位；系统图库兼容不能假设全支持或全禁用', () => {
    const model = compatibility(true), precision = describeExportPrecision('TIFF', 8);
    assert.equal(item(model, 'export-tiff').status, 'available');
    assert.match(item(model, 'export-tiff').detail, new RegExp(`${precision.containerBitsPerChannel} 位容器`));
    assert.match(item(model, 'export-tiff').detail, new RegExp(`有效精度 ${precision.effectiveBitsPerChannel} 位`));
    assert.equal(item(model, 'export-gallery').status, 'conditional');
    assert.match(item(model, 'export-gallery').detail, /TIFF.*尚未完成验证/);
    assert.equal(item(model, 'gallery-in-place').status, 'unavailable');
    assert.match(item(model, 'gallery-in-place').detail, /Lumen 项目.*新建副本.*尚不支持更新图库原照片/);
    model.sections[0].items.length = 0;
    assert.ok(compatibility(true).sections[0].items.length > 0, '展示快照修改不能污染后续模型');
  });

  test('相机列表只包含完整证据且以副本返回，不泄露可修改的原策略表', () => {
    const fixture = [
      { normalizedMake: 'fixture', normalizedModel: 'complete', sampleSetId: 'samples', colorBaselineId: 'color', deviceMatrixId: 'pad' },
      { normalizedMake: 'fixture', normalizedModel: 'missing-color', sampleSetId: 'samples', colorBaselineId: '', deviceMatrixId: 'pad' },
      { normalizedMake: '', normalizedModel: 'missing-make', sampleSetId: 'samples', colorBaselineId: 'color', deviceMatrixId: 'pad' }
    ];
    const source = body('services/raw/RawFormatPolicy.ts').replace(
      /const RELEASE_CAMERA_EVIDENCE: readonly RawCameraReleaseEvidence\[\] = \[\];/,
      `const RELEASE_CAMERA_EVIDENCE: readonly RawCameraReleaseEvidence[] = ${JSON.stringify(fixture)};`);
    const evidence = new Function(`${stripTypeScriptTypes(source)};return rawReleaseCameraEvidence;`)();
    const result = evidence();
    assert.equal(result.length, 1); assert.equal(result[0].normalizedModel, 'complete');
    result[0].normalizedModel = 'modified';
    assert.equal(evidence()[0].normalizedModel, 'complete');
    assert.deepEqual(rawReleaseCameraEvidence(), [], '测试机型只在内存替身中，不写入产品发布表');
  });
});

describe('兼容性详情中英文来自同一真实模型', () => {
  const lumenText = load('constants/LumenI18n.ts', 'lumenText', {
    LUMEN_HOME_TRANSLATIONS, LUMEN_SETTINGS_TRANSLATIONS, LUMEN_EDITOR_TRANSLATIONS,
    LUMEN_DIALOG_TRANSLATIONS, LUMEN_WORKFLOW_TRANSLATIONS, LUMEN_WORKFLOW_ERROR_TRANSLATIONS,
    LUMEN_COMPATIBILITY_TRANSLATIONS, translateLumenDynamic
  });

  test('当前两种工作流可用性快照每个展示字段都有英文，切回中文不改变型号或能力', () => {
    for (const debug of [false, true]) {
      const model = compatibility(debug), before = structuredClone(model);
      for (const section of model.sections) {
        const fields = [section.title, section.note,
          ...section.items.flatMap((entry) => [entry.label, entry.detail])];
        for (const value of fields) {
          const english = lumenText(value, 'en-US');
          assert.doesNotMatch(english, /[\u3400-\u9fff]/u, `${section.id}: ${value}`);
          assert.equal(lumenText(value, 'zh-Hans'), value);
          assert.equal(lumenText(value, 'zh-Hant'), value);
        }
      }
      assert.deepEqual(model, before);
      assert.deepEqual(model.verifiedCameras, []);
      assert.equal(model.rawReleaseReady, true);
    }
  });

  test('显影释义区分引擎可用与机型标定，完整证据分支同样可翻译', () => {
    const development = item(compatibility(false), 'raw-development');
    assert.match(development.detail, /LibRaw 0\.22\.2/);
    assert.match(development.detail, /还没有机型完成.*标定/);
    assert.match(development.detail, /传感器数据.*颜色与亮度.*JPEG 或 PNG.*原始 RAW 文件保持不变/);
    const english = lumenText(development.detail, 'en');
    assert.match(english, /real LibRaw 0\.22\.2/);
    assert.match(english, /sensor data.*color and light.*JPEG or PNG.*RAW file remains unchanged/);
    const futureFixture = compatibility(true, {
      rawReleaseReady: () => true,
      rawReleaseCameraEvidence: () => [{ normalizedMake: 'Fixture', normalizedModel: 'Fixture camera' }]
    });
    const raw = futureFixture.sections.find((section) => section.id === 'raw');
    for (const entry of raw.items) {
      assert.doesNotMatch(lumenText(entry.label, 'en'), /[\u3400-\u9fff]/u);
      assert.doesNotMatch(lumenText(entry.detail, 'en'), /[\u3400-\u9fff]/u);
    }
    assert.deepEqual(rawReleaseCameraEvidence(), [], '内存替身不能向实际产品添加相机');
  });

  test('TIFF翻译保留容器和有效精度，完整模板以外的用户文本不被套用', () => {
    const current = item(compatibility(false), 'export-tiff').detail;
    assert.equal(lumenText(current, 'en'),
      '16-bit container with 8-bit effective precision; embedded sRGB. Lost tonal levels cannot be recovered.');
    const future = '16 位容器，当前有效精度 16 位；内嵌 sRGB，不会恢复已丢失的色阶。';
    assert.equal(lumenText(future, 'en'),
      '16-bit container with 16-bit effective precision; embedded sRGB. Lost tonal levels cannot be recovered.');
    assert.equal(lumenText(`我的记录：${current}`, 'en'), `我的记录：${current}`);
    for (const format of ['JPEG / PNG', 'DNG / RAW / CR3', 'TIFF', 'WebP']) {
      assert.equal(lumenText(format, 'en'), format);
    }
    assert.equal(lumenText('RAW 原片请使用“从文件打开”；剪贴板只接收系统已解码的图片。', 'en'),
      'Open original RAW files from Files; Clipboard accepts only system-decoded images.');
  });
});

function clipboardFixture(mimeType) {
  const opened = [], closed = [], copies = [];
  let sourcesReleased = 0;
  const ErrorType = load('models/ClipboardImageImportContracts.ets', 'ClipboardImageImportError', {});
  const Subject = load('services/import/ClipboardImageImportService.ets', 'ClipboardImageImportService', {
    pasteboard: { MIMETYPE_TEXT_URI: 'text/uri-list' },
    isRawCandidateExtension, RAW_DNG_MIME_TYPES, CLIPBOARD_RENDERED_IMAGE_EXTENSIONS,
    ClipboardImageImportError: ErrorType,
    fileIo: { OpenMode: { READ_ONLY: 1, READ_WRITE: 2, CREATE: 4, TRUNC: 8 },
      openSync: (path, mode) => { opened.push({ path, mode }); return { fd: 123 }; },
      closeSync: (fd) => { closed.push(fd); }, statSync: () => ({ size: 100 }),
      copyFile: async (...args) => { copies.push(args); } },
    image: { PropertyKey: { ORIENTATION: 'orientation' }, createImageSource: () => ({
      getImageInfo: async () => ({ size: { width: 100, height: 70 }, mimeType }),
      getImageProperty: async () => '1', release: async () => { sourcesReleased++; }
    }) }
  });
  return { Subject, opened, closed, copies, get sourcesReleased() { return sourcesReleased; } };
}

describe('剪贴板最终MIME与扩展名共同把RAW引导到文件入口', () => {
  test('DNG三种MIME配合无后缀、未知后缀或伪jpg，都在复制前拒绝并释放探测资源', async () => {
    for (const mimeType of RAW_DNG_MIME_TYPES) {
      for (const file of ['original', 'original.bin', 'original.jpg', 'original.dng']) {
        const f = clipboardFixture(mimeType);
        await assert.rejects(f.Subject.persistUriImage({ filesDir: '/private-assets' }, `/incoming/${file}`),
          (error) => error.code === 'INVALID_IMAGE' && /从文件打开/.test(error.message));
        assert.equal(f.opened.length, 1); assert.equal(f.opened[0].mode, 1);
        assert.equal(f.closed.length, 1); assert.equal(f.sourcesReleased, 1); assert.equal(f.copies.length, 0);
      }
    }
  });

  test('原片后缀不能被已解码预览MIME洗成照片，普通候选解析不改变', () => {
    const f = clipboardFixture('image/png');
    for (const extension of RAW_CANDIDATE_EXTENSIONS) {
      assert.throws(() => f.Subject.resolveExtension(extension, 'image/png'), /从文件打开/);
    }
    for (const extension of CLIPBOARD_RENDERED_IMAGE_EXTENSIONS) {
      assert.equal(f.Subject.resolveExtension(extension, `image/${extension}`), extension === 'jpeg' ? 'jpg' : extension);
    }
    assert.throws(() => f.Subject.resolveExtension('jpg', ' IMAGE/X-ADOBE-DNG '), /从文件打开/);
    assert.equal(f.Subject.resolveExtension('', 'image/webp'), 'webp');
    assert.equal(f.Subject.resolveExtension('', 'image/png'), 'png');
  });
});
