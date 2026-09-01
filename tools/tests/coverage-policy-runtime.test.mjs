import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import { evaluateChangedCoverage, evaluateCoveragePresence, parseChangedLines, parseLcov } from '../lib/coverage-policy.mjs';

describe('分层覆盖率门禁', () => {
  const lcov = `TN:\nSF:src/a.ts\nFN:3,run\nFNDA:1,run\nBRDA:4,0,0,1\nBRDA:4,0,1,0\nDA:3,1\nDA:4,1\nDA:5,0\nend_of_record\n`;

  test('LCOV 使用真实文件分母，缺失文件不能被空表 100% 掩盖', () => {
    const files = parseLcov(lcov, '/repo');
    assert.deepEqual(evaluateCoveragePresence(files, ['src/a.ts'], 'direct'), []);
    assert.deepEqual(evaluateCoveragePresence(files, ['src/a.ts', 'src/missing.ts'], 'direct'),
      ['direct: 生产文件未进入 LCOV 分母：src/missing.ts']);
  });

  test('只把 diff 新增侧与 LCOV 可执行记录相交，注释不制造假失败', () => {
    const diff = `diff --git a/src/a.ts b/src/a.ts\n+++ b/src/a.ts\n@@ -2,0 +3,3 @@\n`;
    const changed = parseChangedLines(diff);
    assert.deepEqual([...changed.get('src/a.ts')], [3, 4, 5]);
    const result = evaluateChangedCoverage(parseLcov(lcov, '/repo'), changed,
      { lineMinimum: 80, branchMinimum: 50, functionMinimum: 80 });
    assert.deepEqual(result.failures, ['变更行覆盖率 66.67% 低于 80%']);
    assert.deepEqual(result.summary, {
      executable: 3, hitLines: 2, branches: 2, hitBranches: 1, functions: 1, hitFunctions: 1
    });
  });

  test('无分支的变更不被除零误判，低于分支阈值时明确失败', () => {
    const changed = new Map([['src/a.ts', new Set([3])]]);
    assert.deepEqual(evaluateChangedCoverage(parseLcov(lcov, '/repo'), changed).failures, []);
    const branchChanged = new Map([['src/a.ts', new Set([4])]]);
    assert.deepEqual(evaluateChangedCoverage(parseLcov(lcov, '/repo'), branchChanged,
      { branchMinimum: 90 }).failures,
      ['变更分支覆盖率 50.00% 低于 90%']);
  });

  test('变更函数也以数值阈值门禁，而不是只报告主观文件清单', () => {
    const uncoveredFunction = lcov.replace('FNDA:1,run', 'FNDA:0,run');
    const changed = new Map([['src/a.ts', new Set([3])]]);
    assert.deepEqual(evaluateChangedCoverage(parseLcov(uncoveredFunction, '/repo'), changed).failures,
      ['变更函数覆盖率 0.00% 低于 85%']);
  });
});
