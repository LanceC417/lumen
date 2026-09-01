import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import test, { describe } from 'node:test';

function source(relativePath) {
  return readFileSync(new URL(relativePath, import.meta.url), 'utf8');
}

describe('RAW release gate and cleanup policy', () => {
test('generic entry points share the installed RAW engine gate and clipboard preserves original-file semantics', () => {
  const clipboard = source('../entry/src/main/ets/services/import/ClipboardImageImportService.ets');
  const external = source('../entry/src/main/ets/services/import/ExternalImportMath.ts');
  assert.match(clipboard, /isRawCandidateExtension\(normalized\)[\s\S]*RAW 原片请使用“从文件打开”/);
  assert.doesNotMatch(clipboard, /'dng', 'raw', 'cr2', 'cr3'/,
    'clipboard must not carry a second RAW candidate list');
  assert.match(external, /isRawCandidateExtension\(normalized\) && rawReleaseReady\(\)/);
  assert.doesNotMatch(external, /'dng', 'raw', 'cr2', 'cr3'/,
    'external share must consume the central RAW policy');
});

test('neutral previews reuse the base render and native failures remain distinguishable', () => {
  const coordinator = source('../entry/src/main/ets/services/raw/RawPreviewCoordinator.ets');
  const nativeEngine = source('../entry/src/main/ets/services/raw/NativeRawEngineService.ets');
  const neutralDefaults = coordinator.match(/highlightProtection:\s*0/g) ?? [];
  assert.ok(neutralDefaults.length >= 2);
  assert.match(nativeEngine, /code === 'RAW_CORRUPT'[\s\S]*'CORRUPT_RAW'/);
  assert.match(nativeEngine, /code === 'RAW_PRECISION_UNKNOWN'[\s\S]*'PRECISION_UNKNOWN'/);
  assert.match(nativeEngine, /cleanupAbandonedOutputs/);
});

test('legacy inspector and duplicate export effects cannot be revived accidentally', () => {
  const root = new URL('../entry/src/main/ets/', import.meta.url);
  assert.equal(existsSync(new URL('components/LumenEditorInspectorShell.ets', root)), false);
  assert.equal(existsSync(new URL('components/LumenEditorInspectorPanels.ets', root)), false);
  const exportService = source('../entry/src/main/ets/services/render/CanvasExportService.ets');
  assert.doesNotMatch(exportService, /private static async apply(?:GradientSmoothing|HighlightBloom|SoftGlow)/);
});
});
