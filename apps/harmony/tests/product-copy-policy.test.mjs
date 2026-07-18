import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import test, { describe } from 'node:test';

describe('product copy policy', () => {
test('product copy policy 模块行为保持稳定', () => {
  function runtimeSources(relativeDirectory) {
    const root = new URL(relativeDirectory, import.meta.url);
    const result = [];
    const visit = (directory) => {
      for (const entry of readdirSync(directory, { withFileTypes: true })) {
        const child = new URL(`${entry.name}${entry.isDirectory() ? '/' : ''}`, directory);
        if (entry.isDirectory()) {
          visit(child);
        } else if (/\.(?:ets|ts|json|json5)$/.test(entry.name)) {
          result.push(readFileSync(child, 'utf8'));
        }
      }
    };
    visit(root);
    return result;
  }

  function withoutComments(code) {
    return code
      .replace(/\/\*[\s\S]*?\*\//g, '')
      .replace(/(^|[^:])\/\/.*$/gm, '$1');
  }

  const runtimeCopy = withoutComments([
    ...runtimeSources('../entry/src/main/ets/'),
    ...runtimeSources('../entry/src/main/resources/base/element/'),
    ...runtimeSources('../entry/src/main/resources/dark/element/')
  ].join('\n'));

  for (const forbidden of [
    'Mock',
    'mock',
    '技术演示',
    '真实基础能力',
    '真实运动区域候选',
    '真实对齐像素',
    '按真实像素',
    '预置结果',
    '示例数据',
    '演示数据',
    '开发者徽标',
    '开发中',
    '验收任务'
  ]) {
    assert.equal(runtimeCopy.includes(forbidden), false,
      `runtime product copy must not contain developer-facing wording: ${forbidden}`);
  }

  assert.doesNotMatch(runtimeCopy, /从\s*checkpoint|checkpoint\s*(?:恢复|继续)/i,
    'user-facing copy must call a checkpoint an understandable saved progress point');
  assert.match(runtimeCopy,
    /RGB Float32 PFM 合成缓存；当前输入精度取决于系统图像解码结果/,
    '32F HDR copy must disclose the current decoder precision boundary');
  assert.match(runtimeCopy, /analyticsCollectionEnabled:\s*boolean\s*=\s*false/,
    'anonymous analytics must be disabled on first launch');
});
});
