import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import { readFileSync, mkdtempSync, mkdirSync, writeFileSync, symlinkSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
import { checkNumericalKernelArchitecture } from '../lib/numerical-kernel-architecture.mjs';

const root = new URL('../../', import.meta.url);
const workflow = 'apps/harmony/entry/src/main/ets/services/workflow/';
const stack = `${workflow}StackModeMath.ts`;
const blend = `${workflow}MultiBandBlendMath.ts`;
const dispatcher = `${workflow}WorkflowTaskPoolMath.ts`;
const executor = `${workflow}StackWorkflowExecutor.ets`;
const worker = `${workflow}WorkflowTaskPoolService.ets`;
const source = path => readFileSync(new URL(path, root), 'utf8');
const baseline = new Map([stack, blend, dispatcher, executor, worker].map(path => [path, source(path)]));
const check = (file, changed) => checkNumericalKernelArchitecture(new Map(baseline).set(file, changed));
function rewrite(value, from, to) {
  assert.ok(value.includes(from), `测试变异点已漂移：${from}`);
  return value.replace(from, to);
}
function medianImplementation() {
  const value = baseline.get(stack);
  const start = value.indexOf('export function medianStripe(');
  const end = value.indexOf('export function extremumStripe(', start);
  assert.ok(start >= 0 && end > start);
  return value.slice(start, end);
}

describe('C03 数值内核单一实现守卫', () => {
  test('现有公共实现和薄包装通过；真实架构入口已接线', () => {
    assert.deepEqual(checkNumericalKernelArchitecture(baseline), []);
    const result = spawnSync(process.execPath, ['tools/check-architecture.mjs'], {
      cwd: root, encoding: 'utf8'
    });
    assert.equal(result.status, 0, result.stdout + result.stderr);
  });

  test('保留所有公共调用后另加像素循环仍失败（复现旧 stackBase 的副本入口）', () => {
    const changed = rewrite(baseline.get(dispatcher), 'const completed = completedBase + pixelCount;',
      'for (let pixel = 0; pixel < pixelCount; pixel++) { output[pixel * 4] = samples[0][pixel * 4]; }\n' +
      'const completed = completedBase + pixelCount;');
    assert.match(check(dispatcher, changed).join('\n'), /stackBase 不得包含像素索引、循环/);
  });

  test('同名函数、变量和类副本不因体积很小而漏检', () => {
    for (const implementation of [
      'export function averageStripe() {}',
      'export const averageStripe = () => 0;',
      'export class StackStreamingAccumulator {}',
      'export function blendRgbaMultiBand() {}'
    ]) {
      assert.match(check(`${workflow}FastWorker.ts`, implementation).join('\n'), /唯一实现属于/);
    }
  });

  test('工作区外层的新文件中，改名、加注释与改类型后的中值副本也被识别', () => {
    const copied = medianImplementation().replace(/\bmedianStripe\b/g, 'fastMedian')
      .replace(/\bsamples\b/g, 'frames').replace(/\boffset\b/g, 'position')
      .replace(/: number\b/g, '').replace(/: void\b/g, '')
      .replaceAll('const ', '/* worker optimization */ const ');
    assert.match(check('apps/harmony/entry/src/main/ets/workers/FastWorker.ets', copied).join('\n'),
      /复制了 .*StackModeMath/);
  });

  test('内核换成箭头函数或类方法仍会被识别', () => {
    const arrow = rewrite(medianImplementation(), 'export function medianStripe(', 'const accelerated = (')
      .replace('): void {', '): void => {');
    const method = `class Worker { ${medianImplementation().replace('export function medianStripe', 'fast')} }`;
    for (const copied of [arrow, method]) {
      assert.match(check(`${workflow}FastWorker.ts`, copied).join('\n'), /复制了 .*StackModeMath/);
    }
  });

  test('多带融合复制后全体标识符改名，仍匹配公共函数体和循环', () => {
    // 使用生产模块作为输入，不在用例里维护另一份金字塔算法。
    const copied = baseline.get(blend).replace(/\b[A-Za-z_][A-Za-z_0-9]*\b/g, word => {
      const keywords = new Set(['interface', 'export', 'function', 'const', 'let', 'return', 'if',
        'else', 'for', 'of', 'while', 'throw', 'new', 'typeof', 'undefined', 'true', 'false',
        'number', 'void', 'string', 'boolean']);
      return keywords.has(word) ? word : `copy_${word}`;
    });
    assert.match(check(`${workflow}FastBlend.ts`, copied).join('\n'), /复制了 .*MultiBandBlendMath/);
  });

  test('合法导入别名和 .ts 扩展名变化通过；仅注释/字符串提到内核不会误报', () => {
    let changed = baseline.get(dispatcher).replace(/\baverageStripe\b/g, 'sharedAverage');
    changed = rewrite(changed, '  sharedAverage,', '  averageStripe as sharedAverage,')
      .replace("'./StackModeMath.ts'", "'./StackModeMath'");
    assert.deepEqual(check(dispatcher, changed), []);
    assert.deepEqual(check(`${workflow}WorkerNotes.ts`,
      `// function averageStripe() {}\nconst note = 'class StackStreamingAccumulator {}';`), []);
    assert.deepEqual(check(`${workflow}ByteUtils.ts`,
      'export function byte(value: number) { return Math.max(0, Math.min(255, Math.round(value))); }'), []);
  });

  test('假导入、仅 type 导入、局部遮蔽和间接副本调用都不能冒充委托', () => {
    for (const changed of [
      baseline.get(dispatcher).replace("'./StackModeMath.ts'", "'./StackModeMathCopy.ts'"),
      baseline.get(dispatcher).replace("'./StackModeMath.ts'", "'StackModeMath.ts'"),
      rewrite(baseline.get(dispatcher), 'import {', 'import type {'),
      rewrite(baseline.get(dispatcher), '  checkpoint(control, completedBase',
        '  const averageStripe = fastCopy;\n  checkpoint(control, completedBase'),
      rewrite(baseline.get(dispatcher), 'function stackBase(samples:', 'function stackBase(averageStripe, samples:'),
      rewrite(baseline.get(dispatcher), '  checkpoint(control, completedBase',
        '  const { averageStripe } = localKernels;\n  checkpoint(control, completedBase'),
      rewrite(baseline.get(dispatcher), 'averageStripe(samples, output, pixelCount);',
        'fastCopy(samples, output, pixelCount);')
    ]) assert.ok(check(dispatcher, changed).length > 0);
  });

  test('大序列入口、worker 委托或中值薄包装被换回独立实现时失败', () => {
    assert.match(check(executor, rewrite(baseline.get(executor),
      'new StackStreamingAccumulator(pixelCount, method)', 'new LocalAccumulator(pixelCount, method)'))
      .join('\n'), /stackStriped 必须调用.*StackStreamingAccumulator/);
    for (const kernel of ['fuseWorkflowStackStripe', 'blendRgbaMultiBand']) {
      const changed = rewrite(baseline.get(worker), `= ${kernel}(`, '= fastCopy(');
      assert.match(check(worker, changed).join('\n'), /必须调用来自公共模块/);
    }
    assert.match(check(executor, rewrite(baseline.get(executor),
      '    medianStripe(samples, output, pixelCount);', '    output[0] = samples[0][0];'))
      .join('\n'), /medianStripe 不得包含像素索引/);
  });

  test('缺失公共模块或调度入口时失败，不把空集合当作无副本', () => {
    assert.match(checkNumericalKernelArchitecture(new Map()).join('\n'), /缺少公共入口/);
    assert.match(check(dispatcher, rewrite(baseline.get(dispatcher),
      'function stackBase(', 'function renamedBase(')).join('\n'), /预期一个 stackBase 入口/);
  });

  test('真实架构命令对新增改名副本返回非零退出码', t => {
    const directory = mkdtempSync(join(tmpdir(), 'lumen-kernel-guard-'));
    t.after(() => rmSync(directory, { recursive: true, force: true }));
    const write = (file, content) => {
      const path = join(directory, file);
      mkdirSync(dirname(path), { recursive: true });
      writeFileSync(path, content);
    };
    for (const [file, value] of baseline) write(file, value);
    for (const file of ['tools/check-architecture.mjs', 'tools/lib/numerical-kernel-architecture.mjs',
      'packages/shared/package.json', 'packages/shared/src/contracts/feedback.ts',
      'packages/shared/src/contracts/analytics.ts', 'apps/harmony/entry/src/main/ets/contracts/LumenContracts.ets']) {
      write(file, source(file));
    }
    for (const path of ['apps/admin/src', 'apps/backend/src', 'apps/harmony/tests']) {
      mkdirSync(join(directory, path), { recursive: true });
    }
    write('apps/harmony/entry/src/main/ets/pages/Index.ets', '');
    symlinkSync(fileURLToPath(new URL('packages/shared/node_modules', root)),
      join(directory, 'packages/shared/node_modules'), 'dir');
    const run = () => spawnSync(process.execPath, ['tools/check-architecture.mjs'], {
      cwd: directory, encoding: 'utf8'
    });
    const clean = run();
    assert.equal(clean.status, 0, clean.stderr);
    write(`${workflow}FastWorker.ts`, medianImplementation().replace(/\bmedianStripe\b/g, 'fastMedian'));
    const duplicated = run();
    assert.equal(duplicated.status, 1, duplicated.stdout + duplicated.stderr);
    assert.match(duplicated.stderr, /FastWorker\.ts: 数值内核单一实现守卫：.*复制了/);
  });
});
