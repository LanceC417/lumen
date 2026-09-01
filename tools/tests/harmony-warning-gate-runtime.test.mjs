import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { describe, test } from 'node:test';
import {
  evaluateArkTsWarnings,
  fingerprintArkTsWarnings,
  parseArkTsWarnings,
  hasSuccessfulHarmonyBuild
} from '../lib/harmony-warnings.mjs';

const root = fileURLToPath(new URL('../../', import.meta.url));
const message = 'Function may throw exceptions. Special handling is required.';
const fixture = { message, maximumTotal: 3, maximumByFile: { 'a.ets': 1, 'b.ets': 2 } };
const log = (file, detail = message) => `\u001b[33mArkTS:WARN File: ${resolve(root, file)}:12:7\n ${detail}\n\u001b[39m`;
const evaluate = (output, baseline = fixture) => evaluateArkTsWarnings(parseArkTsWarnings(output, root), baseline);

describe('ArkTS警告门禁复用真实构建解析与比较逻辑', () => {
  test('剥离ANSI并保持准确文件/行/列/消息，已登记减少项通过', () => {
    assert.deepEqual(parseArkTsWarnings(log('a.ets'), root), [{ file: 'a.ets', line: 12, column: 7, message }]);
    assert.deepEqual(evaluate(log('a.ets')).failures, []);
    assert.deepEqual(evaluate('').failures, []);
  });
  test('一个文件减少不能抵消另一个文件增加，即使总数没超限', () => {
    assert.match(evaluate(log('a.ets') + log('a.ets')).failures.join('\n'), /超过文件基线/);
  });
  test('未登记文件及累计超限均失败', () => {
    assert.match(evaluate(log('new.ets')).failures.join('\n'), /未登记告警/);
    assert.match(evaluate(log('a.ets') + log('b.ets').repeat(3)).failures.join('\n'), /告警总数 4/);
  });
  test('已知消息子串不能隐藏弃用或其它类型，未知消息必须失败', () => {
    for (const detail of ['Deprecated API', `${message} Deprecated API`, 'Function may throw exceptions.']) {
      assert.match(evaluate(log('a.ets', detail)).failures.join('\n'), /未登记 ArkTS 告警/);
    }
  });
  test('SDK改变警告格式时拒绝误判零警告，不能只保留能解析的子集', () => {
    assert.throws(() => evaluate('ArkTS:WARN Unknown File format'), /无法完整核验/);
    assert.throws(() => evaluate(log('a.ets') + '\nArkTS:WARN New syntax'), /无法完整核验/);
  });
  test('总基线必须等于逐文件准确上限，拒绝隐含冗余额度', () => {
    assert.match(evaluate('', { ...fixture, maximumTotal: 9 }).failures.join('\n'), /不一致/);
    assert.match(evaluate('', { ...fixture, maximumByFile: { 'a.ets': -1, 'b.ets': 4 } }).failures.join('\n'), /不一致/);
  });
  test('第二版基线要求数量精确并用源码指纹拦截同文件等量替换', () => {
    const warnings = [
      { file: 'a.ets', line: 1, column: 1, message, sourceLine: 'fs.unlinkSync(tempPath);' },
      { file: 'b.ets', line: 1, column: 1, message, sourceLine: 'fs.closeSync(fd);' },
      { file: 'b.ets', line: 2, column: 1, message, sourceLine: 'fs.readSync(fd, buffer);' }
    ];
    const strict = {
      ...fixture,
      schemaVersion: 2,
      warningFingerprintSha256: fingerprintArkTsWarnings(warnings, root)
    };
    assert.deepEqual(evaluateArkTsWarnings(warnings, strict, root).failures, []);
    assert.match(
      evaluateArkTsWarnings(warnings.slice(0, 2), strict, root).failures.join('\n'),
      /减少项也必须立即收紧基线/
    );
    const replacement = warnings.map((warning, index) => index === 2
      ? { ...warning, sourceLine: 'fs.writeSync(fd, buffer);' }
      : warning);
    assert.match(
      evaluateArkTsWarnings(replacement, strict, root).failures.join('\n'),
      /同文件、同数量的警告替换/
    );
  });
  test('日志模式不能把clean成功或编译错误当作最终构建成功', () => {
    assert.equal(hasSuccessfulHarmonyBuild('BUILD SUCCESSFUL\nBUILD FAILED'), false);
    assert.equal(hasSuccessfulHarmonyBuild('ArkTS:ERROR bad type\nBUILD SUCCESSFUL'), false);
    assert.equal(hasSuccessfulHarmonyBuild('unrecognized output'), false);
    assert.equal(hasSuccessfulHarmonyBuild('BUILD SUCCESSFUL\nBUILD SUCCESSFUL in 15s'), true);
  });
  test('本轮每个审计条目都有中文异常边界说明和存在的真实故障注入用例', () => {
    const baseline = JSON.parse(readFileSync(new URL('../harmony-warning-baseline.json', import.meta.url), 'utf8'));
    assert.equal(baseline.schemaVersion, 2);
    assert.equal(Object.values(baseline.maximumByFile).reduce((sum, value) => sum + value, 0), 334);
    assert.match(baseline.warningFingerprintSha256, /^[a-f0-9]{64}$/);
    assert.equal(baseline.review.date, '2026-08-31');
    assert.equal(baseline.review.files.length, 9);
    for (const entry of baseline.review.files) {
      assert.ok(existsSync(resolve(root, entry.file)), entry.file);
      assert.equal(entry.retainedCount, baseline.maximumByFile[entry.file] ?? 0, entry.file);
      assert.match(entry.boundary, /[\u4e00-\u9fff]/);
      assert.ok(entry.tests.length > 0);
      for (const path of entry.tests) assert.ok(existsSync(resolve(root, path)), path);
    }
  });
});
