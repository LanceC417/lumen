import { createHash } from 'node:crypto';
import { readFile, stat } from 'node:fs/promises';

export const REQUIRED_WORKFLOW_KINDS = [
  'raw-development',
  'hdr',
  'focus-stack',
  'stack',
  'panorama',
  'milky-way-star-reduction',
  'timelapse'
];

const QUALITY_RULES = {
  'raw-development': [['sensorLinear', true], ['outputBitDepth', 16, 'min'], ['sourceBitDepth', 10, 'min']],
  hdr: [['dynamicRangeGainEv', 0.8, 'min'], ['alignmentP95Pixels', 3.0, 'max']],
  'focus-stack': [['sharpCoverageGain', 0.05, 'min'], ['alignmentP95Pixels', 3.0, 'max']],
  stack: [['noiseReductionDb', 1.5, 'min']],
  panorama: [['alignmentP95Pixels', 4.0, 'max'], ['seamMeanDelta', 14, 'max']],
  'milky-way-star-reduction': [['starRetentionRatio', 0.72, 'min']],
  timelapse: [['frameCount', 12, 'min'], ['flickerReductionRatio', 0.2, 'min'], ['droppedFrames', 0, 'max']]
};

function finiteNumber(value) {
  return typeof value === 'number' && Number.isFinite(value);
}

function metricError(kind, metrics) {
  const rules = QUALITY_RULES[kind] ?? [];
  for (const rule of rules) {
    const [name, expected, direction] = rule;
    const actual = metrics?.[name];
    if (direction === undefined) {
      if (actual !== expected) return `${kind}.${name} 应为 ${expected}`;
    } else if (!finiteNumber(actual)) {
      return `${kind}.${name} 缺失或不是有限数值`;
    } else if (direction === 'min' && actual < expected) {
      return `${kind}.${name}=${actual} 低于门槛 ${expected}`;
    } else if (direction === 'max' && actual > expected) {
      return `${kind}.${name}=${actual} 超过门槛 ${expected}`;
    }
  }
  return '';
}

async function sha256(path) {
  const bytes = await readFile(path);
  return createHash('sha256').update(bytes).digest('hex');
}

/**
 * 验证从真机导出的标准样片结果。该函数只认输出文件、摘要和量化指标，不能用
 * “按钮可点击”或模拟器成功代替真实像素证据。allowSimulator 仅供自动测试夹具使用。
 */
export async function validateWorkflowRegressionReport(report, options = {}) {
  const errors = [];
  const warnings = [];
  if (report?.schemaVersion !== 1) errors.push('schemaVersion 必须为 1');
  if (!report?.device || typeof report.device.model !== 'string' || report.device.model.trim() === '') {
    errors.push('缺少设备型号');
  }
  if (report?.device?.simulator === true && options.allowSimulator !== true) {
    errors.push('发布验收不能使用模拟器结果');
  }
  if (!Number.isInteger(report?.device?.apiVersion) || report.device.apiVersion < 23) {
    errors.push('设备 API 版本必须为 23 或以上');
  }
  if (!Array.isArray(report?.cases)) {
    return { passed: false, errors: errors.concat(['cases 必须是数组']), warnings };
  }
  const seen = new Set();
  for (const item of report.cases) {
    if (!REQUIRED_WORKFLOW_KINDS.includes(item?.workflow)) {
      errors.push(`未知工作流：${item?.workflow ?? '空'}`);
      continue;
    }
    if (seen.has(item.workflow)) {
      errors.push(`工作流重复：${item.workflow}`);
      continue;
    }
    seen.add(item.workflow);
    if (item.status !== 'passed') errors.push(`${item.workflow} 未通过：${item.failureReason ?? '无原因'}`);
    if (!Number.isInteger(item.inputCount) || item.inputCount < 1) errors.push(`${item.workflow} 输入数量无效`);
    if (!Number.isInteger(item.width) || item.width < 1 || !Number.isInteger(item.height) || item.height < 1) {
      errors.push(`${item.workflow} 输出尺寸无效`);
    }
    if (!finiteNumber(item.durationMs) || item.durationMs <= 0) errors.push(`${item.workflow} 耗时无效`);
    if (!finiteNumber(item.peakRssMb) || item.peakRssMb <= 0 || item.peakRssMb > 1536) {
      errors.push(`${item.workflow} 峰值内存无效或超过 1536 MB`);
    }
    if (item.interruptionResumeVerified !== true) errors.push(`${item.workflow} 未验证中断恢复`);
    const quality = metricError(item.workflow, item.metrics);
    if (quality !== '') errors.push(quality);
    if (typeof item.artifactPath !== 'string' || item.artifactPath.trim() === '') {
      errors.push(`${item.workflow} 缺少导出产物路径`);
    } else {
      try {
        const info = await stat(item.artifactPath);
        if (!info.isFile() || info.size <= 0) errors.push(`${item.workflow} 导出产物为空`);
        const digest = await sha256(item.artifactPath);
        if (typeof item.sha256 !== 'string' || digest !== item.sha256.toLowerCase()) {
          errors.push(`${item.workflow} 产物 SHA-256 不匹配`);
        }
      } catch (error) {
        errors.push(`${item.workflow} 无法读取产物：${error.message}`);
      }
    }
  }
  for (const kind of REQUIRED_WORKFLOW_KINDS) {
    if (!seen.has(kind)) errors.push(`缺少标准样片结果：${kind}`);
  }
  if (report.cases.length > REQUIRED_WORKFLOW_KINDS.length) {
    warnings.push('报告包含额外样片；发布门禁只汇总每类首个标准结果');
  }
  return { passed: errors.length === 0, errors, warnings };
}
