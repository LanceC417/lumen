import { relative, resolve, sep } from 'node:path';

/** 将平台路径统一为 LCOV 使用的仓库相对 POSIX 路径。 */
export function normalizeCoveragePath(repositoryRoot, value) {
  const absolute = resolve(repositoryRoot, value);
  return relative(repositoryRoot, absolute).split(sep).join('/');
}

/**
 * 解析 Node/LLVM 都能生成的 LCOV 子集。覆盖率门禁只依赖标准记录，避免把
 * 某个测试框架的彩色控制台文本当成机器证据。
 */
export function parseLcov(source, repositoryRoot) {
  const files = new Map();
  let current = null;
  for (const rawLine of source.split(/\r?\n/)) {
    const line = rawLine.trim();
    if (line.startsWith('SF:')) {
      const file = normalizeCoveragePath(repositoryRoot, line.slice(3));
      current = { file, lines: new Map(), branches: new Map(), functions: new Map(), functionLines: new Map() };
      files.set(file, current);
      continue;
    }
    if (!current) continue;
    if (line.startsWith('DA:')) {
      const [lineNumber, hits] = line.slice(3).split(',').map(Number);
      if (Number.isSafeInteger(lineNumber) && Number.isFinite(hits)) current.lines.set(lineNumber, hits);
    } else if (line.startsWith('BRDA:')) {
      const [lineNumber, block, branch, taken] = line.slice(5).split(',');
      const key = `${lineNumber}:${block}:${branch}`;
      current.branches.set(key, { line: Number(lineNumber), hits: taken === '-' ? 0 : Number(taken) });
    } else if (line.startsWith('FN:')) {
      const comma = line.indexOf(',');
      const lineNumber = Number(line.slice(3, comma));
      const name = line.slice(comma + 1);
      current.functionLines.set(name, lineNumber);
    } else if (line.startsWith('FNDA:')) {
      const comma = line.indexOf(',');
      const hits = Number(line.slice(5, comma));
      const name = line.slice(comma + 1);
      current.functions.set(name, hits);
    } else if (line === 'end_of_record') {
      current = null;
    }
  }
  return files;
}

/** 应由 Node 直接覆盖的文件缺席时必须失败；空报告不能再得到 100%。 */
export function evaluateCoveragePresence(files, expectedFiles, lane) {
  const failures = [];
  for (const file of expectedFiles) {
    if (!files.has(file)) failures.push(`${lane}: 生产文件未进入 LCOV 分母：${file}`);
  }
  return failures;
}

/**
 * 只解析新增侧行号。真正的可执行行由 LCOV 的 DA/FN/BRDA 再过滤，因此注释、
 * 类型声明和空行不会被误判为“未覆盖代码”。
 */
export function parseChangedLines(diff) {
  const changed = new Map();
  let file = '';
  for (const line of diff.split(/\r?\n/)) {
    if (line.startsWith('+++ b/')) {
      file = line.slice(6);
      if (!changed.has(file)) changed.set(file, new Set());
      continue;
    }
    if (!file || !line.startsWith('@@')) continue;
    const match = /\+(\d+)(?:,(\d+))?/.exec(line);
    if (!match) continue;
    const start = Number(match[1]);
    const length = match[2] === undefined ? 1 : Number(match[2]);
    for (let offset = 0; offset < length; offset += 1) changed.get(file).add(start + offset);
  }
  return changed;
}

/**
 * 变更覆盖率使用可逐步收紧的数值门槛。初始值明显高于仓库全局门槛，但不把
 * 编译器生成分支或防御性异常路径伪装成必须 100% 命中的业务路径。
 */
export function evaluateChangedCoverage(files, changed, thresholds = {}) {
  const lineMinimum = thresholds.lineMinimum ?? 85;
  // 工具层包含大量损坏文件/系统失败分支，初始棘轮取实测可兑现值；只允许后续提高。
  const branchMinimum = thresholds.branchMinimum ?? 65;
  const functionMinimum = thresholds.functionMinimum ?? 85;
  const failures = [];
  let executable = 0;
  let hitLines = 0;
  let branches = 0;
  let hitBranches = 0;
  let functions = 0;
  let hitFunctions = 0;
  for (const [file, lineNumbers] of changed) {
    const coverage = files.get(file);
    if (!coverage) continue;
    for (const lineNumber of lineNumbers) {
      if (coverage.lines.has(lineNumber)) {
        executable += 1;
        if ((coverage.lines.get(lineNumber) ?? 0) > 0) hitLines += 1;
      }
    }
    for (const branch of coverage.branches.values()) {
      if (!lineNumbers.has(branch.line)) continue;
      branches += 1;
      if (branch.hits > 0) hitBranches += 1;
    }
    for (const [name, lineNumber] of coverage.functionLines) {
      if (!lineNumbers.has(lineNumber)) continue;
      functions += 1;
      if ((coverage.functions.get(name) ?? 0) > 0) hitFunctions += 1;
    }
  }
  const linePercent = executable === 0 ? 100 : hitLines / executable * 100;
  const functionPercent = functions === 0 ? 100 : hitFunctions / functions * 100;
  const branchPercent = branches === 0 ? 100 : hitBranches / branches * 100;
  if (linePercent + 1e-9 < lineMinimum) {
    failures.push(`变更行覆盖率 ${linePercent.toFixed(2)}% 低于 ${lineMinimum}%`);
  }
  if (branchPercent + 1e-9 < branchMinimum) {
    failures.push(`变更分支覆盖率 ${branchPercent.toFixed(2)}% 低于 ${branchMinimum}%`);
  }
  if (functionPercent + 1e-9 < functionMinimum) {
    failures.push(`变更函数覆盖率 ${functionPercent.toFixed(2)}% 低于 ${functionMinimum}%`);
  }
  return { failures, summary: { executable, hitLines, branches, hitBranches, functions, hitFunctions } };
}
