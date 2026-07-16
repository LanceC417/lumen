const PNG_EXTENSION = '.png';
const FRAME_ROLE_PREFIX = 'timelapse-frame-';
const DEFAULT_SEQUENCE_STEM = 'Lumen-延时序列';
const MAX_SEQUENCE_NUMBER = 999999;

export interface TimelapseFrameArtifactLike {
  artifactId: string;
  role: string;
  uri: string;
  mimeType: string;
  sizeBytes: number;
}

export interface TimelapseSequenceFramePlan {
  artifactId: string;
  role: string;
  sequence: number;
  sourceUri: string;
  mimeType: string;
  recordedSizeBytes: number;
  targetName: string;
}

/**
 * 工作流帧角色使用固定的十进制序号。拒绝 0、超大数和带额外字符的角色，
 * 避免字符串排序把 frame-10 排到 frame-2 前面。
 */
export function parseTimelapseFrameSequence(role: string): number | undefined {
  if (!role.startsWith(FRAME_ROLE_PREFIX)) {
    return undefined;
  }
  const digits = role.substring(FRAME_ROLE_PREFIX.length);
  if (digits === '' || !/^\d+$/.test(digits)) {
    return undefined;
  }
  const sequence = Number(digits);
  if (!Number.isSafeInteger(sequence) || sequence <= 0 || sequence > MAX_SEQUENCE_NUMBER) {
    return undefined;
  }
  return sequence;
}

/** 清理系统文件名非法字符，并确保调用方不能通过建议名改变 PNG 扩展名。 */
export function normalizeTimelapseSequenceStem(suggestedStem?: string): string {
  const input = suggestedStem === undefined ? '' : suggestedStem.trim();
  let stem = input === '' ? DEFAULT_SEQUENCE_STEM : input;
  if (stem.toLowerCase().endsWith(PNG_EXTENSION)) {
    stem = stem.substring(0, stem.length - PNG_EXTENSION.length);
  }
  stem = stem.replace(/[\\/:*?"<>|]/g, '-').trim();
  while (stem.endsWith('.') || stem.endsWith(' ')) {
    stem = stem.substring(0, stem.length - 1);
  }
  if (stem === '') {
    stem = DEFAULT_SEQUENCE_STEM;
  }
  return stem.substring(0, 72);
}

/**
 * 只选择真实 PNG 帧输出，按角色里的数值序号稳定排序，并生成互不重复的文件名。
 * artifactId 仅用作相同序号时的确定性诊断顺序；相同序号最终会被拒绝。
 */
export function buildTimelapseSequencePlans(
  artifacts: TimelapseFrameArtifactLike[],
  suggestedStem?: string
): TimelapseSequenceFramePlan[] {
  const frames: TimelapseSequenceFramePlan[] = [];
  const stem = normalizeTimelapseSequenceStem(suggestedStem);
  for (let index = 0; index < artifacts.length; index += 1) {
    const artifact = artifacts[index];
    const sequence = parseTimelapseFrameSequence(artifact.role);
    if (sequence === undefined) {
      continue;
    }
    frames.push({
      artifactId: artifact.artifactId,
      role: artifact.role,
      sequence,
      sourceUri: artifact.uri,
      mimeType: artifact.mimeType,
      recordedSizeBytes: artifact.sizeBytes,
      targetName: `${stem}-${padSequence(sequence)}${PNG_EXTENSION}`
    });
  }
  frames.sort((left: TimelapseSequenceFramePlan, right: TimelapseSequenceFramePlan): number => {
    if (left.sequence !== right.sequence) {
      return left.sequence - right.sequence;
    }
    return left.artifactId.localeCompare(right.artifactId);
  });
  for (let index = 1; index < frames.length; index += 1) {
    if (frames[index - 1].sequence === frames[index].sequence) {
      throw new Error(`延时序列存在重复帧序号 ${frames[index].sequence}`);
    }
  }
  return frames;
}

/** PNG 的固定 8 字节签名。 */
export function isPngSignature(bytes: Uint8Array, validLength: number = bytes.length): boolean {
  const signature: number[] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  if (validLength < signature.length || bytes.length < signature.length) {
    return false;
  }
  for (let index = 0; index < signature.length; index += 1) {
    if (bytes[index] !== signature[index]) {
      return false;
    }
  }
  return true;
}

function padSequence(sequence: number): string {
  let value = `${sequence}`;
  while (value.length < 6) {
    value = `0${value}`;
  }
  return value;
}
