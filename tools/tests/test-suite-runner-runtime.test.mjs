import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { describe, test } from 'node:test';
import { repositoryTestSuites, runTestSuites } from '../lib/test-suite-runner.mjs';

describe('全仓测试调度不因首组失败隐藏后续状态', () => {
  test('真实子进程中首组失败仍执行后两组，并保留非零结论', () => {
    const called = [];
    const suites = [3, 0, 0].map((code, index) => ({ id: `suite-${index}`, args: ['-e', `process.exit(${code})`] }));
    const result = runTestSuites(suites, suite => {
      called.push(suite.id);
      return spawnSync(process.execPath, suite.args, { encoding: 'utf8' });
    });
    assert.deepEqual(called, suites.map(suite => suite.id));
    assert.deepEqual(result.results.map(suite => suite.exitCode), [3, 0, 0]);
    assert.equal(result.passed, false);
    assert.deepEqual(result.notRun, []);
  });

  test('只有每个组明确退出0且无进程异常才通过', () => {
    assert.equal(runTestSuites(repositoryTestSuites, () => ({ status: 0 })).passed, true);
    for (const value of [undefined, { status: null }, { status: 1 },
      { status: 0, error: new Error('spawn failed') }, { status: 0, signal: 'SIGKILL' }]) {
      const result = runTestSuites(repositoryTestSuites, () => value);
      assert.equal(result.passed, false);
      assert.equal(result.results.length, 4);
    }
  });

  test('命令无法启动或边界抛错仍记录失败并执行其它工作区', () => {
    let calls = 0;
    const result = runTestSuites(repositoryTestSuites, () => {
      if (++calls === 1) throw new Error('pnpm unavailable');
      return { status: 0 };
    });
    assert.equal(calls, 4);
    assert.equal(result.passed, false);
    assert.equal(result.results[0].error, 'pnpm unavailable');
    assert.ok(result.results.slice(1).every(suite => suite.passed));
  });

  test('中断信号停止调度并明确列出未执行项，不伪报失败后已全跑', () => {
    for (const signal of ['SIGINT', 'SIGTERM']) {
      const result = runTestSuites(repositoryTestSuites, () => ({ status: null, signal }));
      assert.equal(result.passed, false);
      assert.equal(result.results.length, 1);
      assert.deepEqual(result.notRun, ['backend', 'admin', 'tools']);
    }
  });

  test('空表、重名、空命令在执行前拒绝；命令表与现有测试入口一致', () => {
    let calls = 0;
    for (const suites of [[], [{ id: 'a', args: [] }], [{ id: '', args: ['test'] }],
      [{ id: 'a', args: ['test'] }, { id: 'a', args: ['test'] }]]) {
      assert.throws(() => runTestSuites(suites, () => { calls++; }), /测试组/);
    }
    assert.equal(calls, 0);
    assert.deepEqual(repositoryTestSuites.map(suite => suite.id), ['harmony', 'backend', 'admin', 'tools']);
    assert.equal(repositoryTestSuites.some(suite => suite.args.length === 1 && suite.args[0] === 'test'), false,
      '子命令不能递归调用全仓入口');
  });
});
