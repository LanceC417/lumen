/**
 * 跨设备接续的纯逻辑边界。这里不复制 RAW/像素资产，只处理轻量现场的
 * 完整性摘要、冲突决策和中文缺失提示，便于在 Node 中做回归。
 */

export const LUMEN_CONTINUATION_SCHEMA_VERSION: number = 1;
export const LUMEN_CONTINUATION_KIND: string = 'lumen-continuation-snapshot';
export const LUMEN_CONTINUATION_WANT_KEY: string = 'lumen.continuation.envelope';
export const LUMEN_CONTINUATION_EVENT: string = 'lumen.continuation.restored';
export const LUMEN_CONTINUATION_ACTIVE_SESSION_KEY: string = 'lumenContinuationActiveSession';
export const LUMEN_CONTINUATION_PENDING_NOTICE_KEY: string = 'lumenContinuationPendingNotice';

export type ContinuationConflictResolution = 'unchanged' | 'incoming-primary' | 'local-primary';

export interface ContinuationReferenceLike {
  uri: string;
  label: string;
  sizeBytes: number;
  modifiedTimeMs: number;
}

/**
 * Want 与 distributedFilesDir 都跨设备传递字符串，因此摘要按 UTF-16 code unit
 * 稳定计算。它用来发现截断/损坏，不作为密码学签名。
 */
export function continuationChecksum(content: string): string {
  let hash = 0x811c9dc5;
  for (let index = 0; index < content.length; index += 1) {
    const code = content.charCodeAt(index);
    hash ^= code & 0xff;
    hash = Math.imul(hash, 0x01000193) >>> 0;
    hash ^= (code >>> 8) & 0xff;
    hash = Math.imul(hash, 0x01000193) >>> 0;
  }
  return `fnv1a32-${hash.toString(16).padStart(8, '0')}`;
}

export function isSafeContinuationFileName(name: string): boolean {
  if (name.length < 1 || name.length > 180 || name === '.' || name === '..' || !name.endsWith('.json')) {
    return false;
  }
  for (let index = 0; index < name.length; index += 1) {
    const code = name.charCodeAt(index);
    const isDigit = code >= 48 && code <= 57;
    const isUppercase = code >= 65 && code <= 90;
    const isLowercase = code >= 97 && code <= 122;
    const isSafePunctuation = code === 45 || code === 46 || code === 95;
    if (!isDigit && !isUppercase && !isLowercase && !isSafePunctuation) {
      return false;
    }
  }
  return true;
}

/** 同一 URI 只保留一份完整性事实，但合并用户可识别的来源名。 */
export function uniqueContinuationReferences(
  references: ContinuationReferenceLike[]
): ContinuationReferenceLike[] {
  const result: ContinuationReferenceLike[] = [];
  for (let index = 0; index < references.length; index += 1) {
    const current = references[index];
    const uri = current.uri.trim();
    if (uri === '') {
      continue;
    }
    let existingIndex = -1;
    for (let compared = 0; compared < result.length; compared += 1) {
      if (result[compared].uri === uri) {
        existingIndex = compared;
        break;
      }
    }
    if (existingIndex < 0) {
      result.push({
        uri,
        label: current.label.trim() === '' ? '未命名素材' : current.label.trim(),
        sizeBytes: Math.max(0, Math.round(current.sizeBytes)),
        modifiedTimeMs: Math.max(0, Math.round(current.modifiedTimeMs))
      });
      continue;
    }
    const label = current.label.trim();
    if (label !== '' && result[existingIndex].label.indexOf(label) < 0) {
      result[existingIndex].label = `${result[existingIndex].label} / ${label}`;
    }
  }
  return result;
}

/** V1 采用“最后保存 + 冲突副本”，时间相同时优先接收端本地副本。 */
export function resolveContinuationConflict(
  contentUnchanged: boolean,
  incomingSavedAt: string,
  localUpdatedAt: string
): ContinuationConflictResolution {
  if (contentUnchanged) {
    return 'unchanged';
  }
  const incomingTime = Date.parse(incomingSavedAt);
  const localTime = Date.parse(localUpdatedAt);
  if (!Number.isFinite(incomingTime) || !Number.isFinite(localTime)) {
    return 'local-primary';
  }
  return incomingTime > localTime ? 'incoming-primary' : 'local-primary';
}

export function buildContinuationMissingMessage(labels: string[], workflowSummary: string): string {
  const uniqueLabels: string[] = [];
  for (let index = 0; index < labels.length; index += 1) {
    const label = labels[index].trim();
    if (label !== '' && uniqueLabels.indexOf(label) < 0) {
      uniqueLabels.push(label);
    }
  }
  const workflowPart = workflowSummary.trim() === '' ? '' : `；${workflowSummary.trim()}`;
  if (uniqueLabels.length === 0) {
    return `已恢复跨设备编辑现场，本机素材完整${workflowPart}`;
  }
  const preview = uniqueLabels.slice(0, 3).join('、');
  const remainder = uniqueLabels.length > 3 ? `等 ${uniqueLabels.length} 项` : '';
  return `已恢复项目结构，但本机缺少 ${preview}${remainder}；请重新定位原片或等待同步${workflowPart}`;
}

