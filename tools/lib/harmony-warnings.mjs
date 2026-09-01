import { relative } from 'node:path';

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

/** 只接受登记的准确类别和逐文件上限，减少项不能给另一文件抵扣新增警告。 */
export function evaluateArkTsWarnings(warnings, baseline) {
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
  if (warnings.length > baseline.maximumTotal) {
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
  return { failures, counts };
}
