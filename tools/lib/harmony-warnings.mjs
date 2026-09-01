import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { relative, resolve } from 'node:path';

export function stripAnsi(value) {
  return value.replace(/\u001b\[[0-9;]*m/g, '');
}

/** clean 成功不能掩盖随后 assemble 失败；离线日志也必须是最后一次构建成功。 */
export function hasSuccessfulHarmonyBuild(output) {
  const clean = stripAnsi(output);
  const results = [...clean.matchAll(/BUILD (SUCCESSFUL|FAILED)/g)];
  return results.at(-1)?.[1] === 'SUCCESSFUL' && !clean.includes('ArkTS:ERROR');
}

/** 构建与离线证据复核共用解析器；SDK 输出形态变化不能误判成零警告。 */
export function parseArkTsWarnings(output, repositoryRoot) {
  const clean = stripAnsi(output);
  const matches = [...clean.matchAll(/ArkTS:WARN File: (.+?):(\d+):(\d+)/g)];
  const markers = [...clean.matchAll(/ArkTS:WARN/g)];
  if (markers.length !== matches.length) throw new Error('ArkTS 告警格式变化，无法完整核验');
  return matches.map((match, index) => {
    const nextIndex = matches[index + 1]?.index ?? clean.length;
    const message = clean.slice(match.index + match[0].length, nextIndex)
      .split(/\r?\n/).map((line) => line.trim()).find((line) => line !== '') ?? '';
    return {
      file: relative(repositoryRoot, match[1].trim()).replaceAll('\\', '/'),
      line: Number(match[2]), column: Number(match[3]), message
    };
  });
}

/**
 * 对当前警告的“文件 + 警告类别 + 源码语句”做稳定的多集合摘要。
 *
 * 不把行号写进摘要：在文件前面增加注释不应迫使基线漂移；同一语句出现多次时仍会
 * 保留重复项，所以删除一个旧警告、再在同文件加入另一个警告，不能靠总数相抵。
 */
export function fingerprintArkTsWarnings(warnings, repositoryRoot) {
  const entries = warnings.map((warning) => {
    const sourceLine = warning.sourceLine ?? readWarningSourceLine(repositoryRoot, warning);
    const normalizedSource = sourceLine.trim().replace(/\s+/g, ' ');
    return `${warning.file}\u0000${warning.message}\u0000${normalizedSource}`;
  }).sort();
  return createHash('sha256').update(JSON.stringify(entries)).digest('hex');
}

/** 只接受登记的准确类别和逐文件上限，减少项不能给另一文件抵扣新增警告。 */
export function evaluateArkTsWarnings(warnings, baseline, repositoryRoot) {
  const failures = [];
  const counts = new Map();
  const ceilings = Object.values(baseline.maximumByFile);
  if (!Number.isSafeInteger(baseline.maximumTotal) || baseline.maximumTotal < 0 ||
    ceilings.some((value) => !Number.isSafeInteger(value) || value < 0) ||
    ceilings.reduce((sum, value) => sum + value, 0) !== baseline.maximumTotal) {
    failures.push('告警基线的总数与逐文件上限不一致');
  }
  for (const warning of warnings) {
    if (warning.message !== baseline.message) {
      failures.push(`${warning.file}:${warning.line} 出现未登记 ArkTS 告警：${warning.message}`);
    }
    counts.set(warning.file, (counts.get(warning.file) ?? 0) + 1);
  }
  if (baseline.schemaVersion >= 2 && warnings.length !== baseline.maximumTotal) {
    failures.push(
      `ArkTS 告警总数 ${warnings.length} 与已审核基线 ${baseline.maximumTotal} 不一致；`
      + '减少项也必须立即收紧基线，禁止保留可被新警告占用的余额'
    );
  } else if (warnings.length > baseline.maximumTotal) {
    failures.push(`ArkTS 告警总数 ${warnings.length} 超过基线 ${baseline.maximumTotal}`);
  }
  for (const [file, count] of counts) {
    const maximum = baseline.maximumByFile[file];
    if (!Number.isSafeInteger(maximum)) {
      failures.push(`${file} 新增 ${count} 条未登记告警`);
    } else if (count > maximum) {
      failures.push(`${file} 告警 ${count} 条，超过文件基线 ${maximum}`);
    }
  }
  if (baseline.schemaVersion >= 2) {
    for (const [file, expected] of Object.entries(baseline.maximumByFile)) {
      const actual = counts.get(file) ?? 0;
      if (actual !== expected) {
        failures.push(`${file} 告警 ${actual} 条，与已审核文件基线 ${expected} 不一致`);
      }
    }
    if (!/^[a-f0-9]{64}$/.test(baseline.warningFingerprintSha256 ?? '')) {
      failures.push('ArkTS 告警基线缺少有效的源码指纹摘要');
    } else if (typeof repositoryRoot !== 'string' || repositoryRoot.length === 0) {
      failures.push('ArkTS 告警源码指纹核验缺少仓库根目录');
    } else {
      const actualFingerprint = fingerprintArkTsWarnings(warnings, repositoryRoot);
      if (actualFingerprint !== baseline.warningFingerprintSha256) {
        failures.push(
          `ArkTS 告警源码指纹 ${actualFingerprint} 与已审核摘要不一致；`
          + '同文件、同数量的警告替换也必须重新复核'
        );
      }
    }
  }
  return { failures, counts };
}

function readWarningSourceLine(repositoryRoot, warning) {
  try {
    return readFileSync(resolve(repositoryRoot, warning.file), 'utf8')
      .split(/\r?\n/)[warning.line - 1] ?? '';
  } catch {
    // 源文件不可读时保留明确占位；真实门禁会因摘要变化失败，而不是默认为已审核。
    return '<SOURCE_UNAVAILABLE>';
  }
}
