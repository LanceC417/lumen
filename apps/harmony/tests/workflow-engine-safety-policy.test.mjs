import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { describe, test } from 'node:test';

const source = (name) => readFileSync(new URL(`../entry/src/main/ets/services/workflow/${name}`, import.meta.url), 'utf8');

describe('workflow engine regression wiring', () => {
  test('HDR归一化和延时ROI都接入线性域测光', () => {
    assert.match(source('HdrWorkflowExecutor.ets'), /hdrRelativeExposureScale\(\s*prepared\.thumbnails\[frameIndex\]\.linearMean/);
    assert.doesNotMatch(source('HdrWorkflowExecutor.ets'), /\.mean\s*\/\s*referenceMean/);
    assert.match(source('WorkflowRasterService.ets'), /thumbnail\.linearRoiMean = measureCentralLinearLuminance/);
    assert.match(source('TimelapseWorkflowService.ets'), /luminances\.push\(Math\.max\(0\.0001, thumbnail\.linearRoiMean\)\)/);
    assert.match(source('TimelapseWorkflowService.ets'), /corrections\.push\(timelapseExposureCorrection/);
  });

  test('全景先校验解码峰值，融合只写带halo条带的核心行', () => {
    const panorama = source('PanoramaWorkflowService.ets');
    const budget = panorama.indexOf("assertStripedDecodeBudget(fullWidths[frameIndex]");
    const decode = panorama.indexOf('await WorkflowRasterService.decodePanoramaFrame(');
    assert.ok(budget >= 0 && budget < decode);
    const blend = source('PanoramaBlendService.ets');
    assert.match(blend, /planMultiBandStripes\(/);
    assert.match(blend, /coreStartRow - plan\.haloRows/);
    assert.match(blend, /composite\.subarray\(coreByteStart, coreByteEnd\)/);
  });

  test('PNG完整验证在原子提交之前，错误路径不删除已有完成帧', () => {
    const raster = source('WorkflowPngService.ets');
    const body = raster.slice(raster.indexOf('static async writePng('), raster.indexOf('static canReuseCompletedPng('));
    assert.match(body, /fileIo\.openSync\(\s*temporaryPath/);
    assert.ok(body.indexOf('verifyEncodedFile(temporaryPath') < body.indexOf('moveFileSync(temporaryPath, path'));
    assert.match(body, /canReuseCompletedPng\(temporaryPath, width, height\)/);
    assert.doesNotMatch(body, /unlinkSync\(path\)/);
    assert.match(source('TimelapseWorkflowService.ets'), /canReuseCompletedPng\(framePath, crop\.width, crop\.height\)/);
  });

  test('MP4恢复水位来自checkpoint，旧算法checkpoint不复用旧帧', () => {
    const timelapse = source('TimelapseWorkflowService.ets');
    assert.match(timelapse, /lastReportedProgress = timelapseVideoProgressWatermark\(/);
    assert.match(timelapse, /currentCheckpoint\?\.completedUnits/);
    const runtime = source('WorkflowExecutionRuntimeService.ets');
    assert.match(runtime, /local-raster-v6-file-position/);
    assert.match(runtime, /restored\.detail === LOCAL_RASTER_CHECKPOINT_VERSION/);
    assert.match(runtime, /envelope\.job\.jobId\}-attempt-/);
  });
});
