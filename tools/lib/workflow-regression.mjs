import { createHash } from 'node:crypto';
import { open, stat } from 'node:fs/promises';
import { resolve } from 'node:path';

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
  // 32F TIFF 与视频可能达到数 GB，校验摘要不能再次把整份导出结果装入 Node 内存。
  const digest = createHash('sha256');
  const file = await open(path, 'r');
  const buffer = Buffer.allocUnsafe(1024 * 1024);
  try {
    while (true) {
      const { bytesRead } = await file.read(buffer, 0, buffer.length, null);
      if (bytesRead === 0) break;
      digest.update(buffer.subarray(0, bytesRead));
    }
    return digest.digest('hex');
  } finally {
    await file.close();
  }
}

/** 生成不会被误判为已通过的七类工作流草稿，所有实测字段都必须由真机运行补齐。 */
export function createWorkflowRegressionDraft() {
  return {
    schemaVersion: 1,
    capturedAt: '',
    device: {
      model: '',
      systemVersion: '',
      apiVersion: 23,
      appVersion: '',
      simulator: false
    },
    cases: REQUIRED_WORKFLOW_KINDS.map((workflow) => ({
      workflow,
      status: 'pending',
      failureReason: '尚未执行真机标准样片',
      inputCount: 0,
      width: 0,
      height: 0,
      durationMs: 0,
      peakRssMb: 0,
      interruptionResumeVerified: false,
      artifactPath: '',
      metrics: createMetricDraft(workflow)
    }))
  };
}

/**
 * 将人工记录的真机草稿转换为可审计报告。产物路径相对草稿文件解析，字节数与摘要由
 * 工具重新计算，不能接受手填值，以免移动目录或替换文件后报告仍被误认为有效。
 */
export async function buildWorkflowRegressionReport(draft, draftDirectory) {
  if (!draft || typeof draft !== 'object' || !Array.isArray(draft.cases)) {
    throw new Error('回归草稿格式无效');
  }
  const cases = [];
  for (const item of draft.cases) {
    if (!item || typeof item !== 'object') throw new Error('回归草稿包含无效用例');
    if (typeof item.artifactPath !== 'string' || item.artifactPath.trim() === '') {
      throw new Error(`${item.workflow ?? '未知工作流'} 缺少导出产物路径`);
    }
    const artifactPath = resolve(draftDirectory, item.artifactPath);
    const info = await stat(artifactPath);
    if (!info.isFile() || info.size <= 0) {
      throw new Error(`${item.workflow ?? '未知工作流'} 导出产物为空`);
    }
    cases.push({
      ...item,
      artifactPath,
      artifactByteLength: info.size,
      sha256: await sha256(artifactPath)
    });
  }
  return { ...draft, cases };
}

/**
 * 验证从真机导出的标准样片结果。该函数只认输出文件、摘要和量化指标，不能用
 * “按钮可点击”或模拟器成功代替真实像素证据。allowSimulator 仅供自动测试夹具使用。
 */
export async function validateWorkflowRegressionReport(report, options = {}) {
  const errors = [];
  const warnings = [];
  if (report?.schemaVersion !== 1) errors.push('schemaVersion 必须为 1');
  if (!validIsoDate(report?.capturedAt)) errors.push('缺少有效的 capturedAt 真机采集时间');
  if (!report?.device || typeof report.device.model !== 'string' || report.device.model.trim() === '') {
    errors.push('缺少设备型号');
  }
  if (typeof report?.device?.systemVersion !== 'string' || report.device.systemVersion.trim() === '') {
    errors.push('缺少设备系统版本');
  }
  if (typeof report?.device?.appVersion !== 'string' || report.device.appVersion.trim() === '') {
    errors.push('缺少应用版本');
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
        if (!Number.isSafeInteger(item.artifactByteLength) || item.artifactByteLength !== info.size) {
          errors.push(`${item.workflow} 产物字节数不匹配`);
        }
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

function createMetricDraft(workflow) {
  if (workflow === 'raw-development') {
    return { sensorLinear: false, outputBitDepth: 0, sourceBitDepth: 0 };
  }
  if (workflow === 'hdr') return { dynamicRangeGainEv: 0, alignmentP95Pixels: 0 };
  if (workflow === 'focus-stack') return { sharpCoverageGain: 0, alignmentP95Pixels: 0 };
  if (workflow === 'stack') return { noiseReductionDb: 0 };
  if (workflow === 'panorama') return { alignmentP95Pixels: 0, seamMeanDelta: 0 };
  if (workflow === 'milky-way-star-reduction') return { starRetentionRatio: 0 };
  return { frameCount: 0, flickerReductionRatio: 0, droppedFrames: 0 };
}

function validIsoDate(value) {
  if (typeof value !== 'string' || value.trim() === '') return false;
  const isoWithTimeZone = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,3})?(?:Z|[+-]\d{2}:\d{2})$/;
  return isoWithTimeZone.test(value) && Number.isFinite(Date.parse(value));
}
