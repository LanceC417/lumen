#!/usr/bin/env node
import { createHash } from 'node:crypto';
import { spawn, spawnSync } from 'node:child_process';
import { readFile, stat, writeFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { evaluateHarmonySmokeLog, parseHdcTargets } from './lib/device-smoke.mjs';

const argumentsByName = parseArguments(process.argv.slice(2));
const root = resolve(new URL('..', import.meta.url).pathname);
const hdc = process.env.HDC_PATH
  ?? '/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc';
const hapPath = resolve(argumentsByName.hap
  ?? 'apps/harmony/entry/build/default/outputs/default/entry-default-signed.hap');
const smokeCase = argumentsByName.case ?? 'adjustment-preview';
const timeoutMs = Number(argumentsByName.timeout ?? (smokeCase === 'adjustment-preview' ? 240_000 : 900_000));
const installTimeoutMs = Number(argumentsByName['install-timeout'] ?? 180_000);
const outputPath = resolve(argumentsByName.output ?? '/tmp/lumen-harmony-device-evidence.json');
const logPath = `${outputPath}.hilog`;
if (!Number.isSafeInteger(timeoutMs) || timeoutMs < 10_000 || timeoutMs > 1_800_000) {
  throw new Error('设备自检 timeout 必须为 10000 到 1800000 毫秒');
}
if (!Number.isSafeInteger(installTimeoutMs) || installTimeoutMs < 10_000 || installTimeoutMs > 600_000) {
  throw new Error('HAP 安装 timeout 必须为 10000 到 600000 毫秒');
}
const startedAt = new Date();
let target = '';
let hapByteLength = 0;
let hapSha256 = '';
let log = '';
let phase = 'discover-target';
let status = 'failed';
let failureReason = '';
let cancelLogCapture = () => {};
try {
  const targetList = await listTargetsWithRetry();
  const configuredTarget = process.env.LUMEN_HDC_TARGET?.trim();
  if (configuredTarget === undefined || configuredTarget === '') {
    if (targetList.length !== 1) throw new Error(`需要且只能有一个 HDC 目标，当前 ${targetList.length} 个`);
  } else if (!targetList.includes(configuredTarget)) {
    throw new Error(`指定 HDC 目标不存在：${configuredTarget}`);
  }
  target = configuredTarget || targetList[0];
  const targetArguments = ['-t', target];
  phase = 'verify-hap';
  const hapInfo = await stat(hapPath);
  if (!hapInfo.isFile() || hapInfo.size < 1) throw new Error('HAP 文件不存在或为空');
  const hapBytes = await readFile(hapPath);
  hapByteLength = hapInfo.size;
  hapSha256 = createHash('sha256').update(hapBytes).digest('hex');
  phase = 'install-hap';
  run(hdc, [...targetArguments, 'install', '-r', hapPath], root, installTimeoutMs);
  phase = 'prepare-hilog';
  run(hdc, [...targetArguments, 'shell', 'hilog', '-r']);
  const tag = smokeCase === 'adjustment-preview' ? 'LumenAdjustmentSmoke'
    : smokeCase === 'f16-canvas' ? 'LumenF16CanvasSmoke' : 'LumenWorkflowSmoke';
  const logCapture = captureSmokeLog(hdc, [...targetArguments, 'shell', 'hilog', '-x', '-T', tag],
    smokeCase, timeoutMs);
  cancelLogCapture = logCapture.cancel;
  phase = 'launch-smoke';
  run(hdc, [...targetArguments, 'shell', 'aa', 'start', '-b', 'com.lumen.app', '-a', 'EntryAbility',
    '-m', 'entry', '--ps', 'lumenWorkflowSmoke', 'v1', '--ps', 'lumenWorkflowSmokeCase', smokeCase]);
  phase = 'collect-hilog';
  const result = await logCapture.result;
  log = result.log;
  status = result.evaluation.status === 'passed' ? 'passed' : 'failed';
  failureReason = result.evaluation.status === 'pending' ? '设备自检超时' : result.evaluation.reason;
  phase = 'complete';
} catch (error) {
  cancelLogCapture('设备准备或启动失败');
  failureReason = error instanceof Error ? error.message : String(error);
}
await writeFile(logPath, log, 'utf8');
const evidence = {
  schemaVersion: 1,
  scope: smokeCase === 'f16-canvas'
    ? 'debug-native-32MP/50MP-production-F16-smoke; not real-camera image-quality or M4 approval'
    : 'debug-native-synthetic-smoke; not real-camera image-quality, touch UX or release approval',
  gitCommit: run('git', ['rev-parse', 'HEAD'], root).trim(),
  target,
  smokeCase,
  startedAt: startedAt.toISOString(),
  finishedAt: new Date().toISOString(),
  durationMs: Date.now() - startedAt.getTime(),
  hapPath,
  hapByteLength,
  hapSha256,
  hilogSha256: createHash('sha256').update(log).digest('hex'),
  status,
  phase,
  failureReason
};
await writeFile(outputPath, `${JSON.stringify(evidence, null, 2)}\n`, 'utf8');
console.log(`HarmonyOS 设备证据已写入：${outputPath}`);
if (evidence.status !== 'passed') {
  console.error(`HarmonyOS 设备自检失败：${evidence.failureReason}`);
  process.exitCode = 1;
}

function run(command, args, cwd = root, commandTimeoutMs = 60_000) {
  const result = spawnSync(command, args, {
    cwd, encoding: 'utf8', maxBuffer: 64 * 1024 * 1024, timeout: commandTimeoutMs
  });
  if (result.error !== undefined) {
    if (result.error.code === 'ETIMEDOUT') {
      throw new Error(`${command} 超过 ${commandTimeoutMs} 毫秒未返回`);
    }
    throw result.error;
  }
  if (result.status !== 0) throw new Error(`${command} 退出 ${result.status}：${result.stderr?.trim() ?? ''}`);
  return `${result.stdout ?? ''}${result.stderr ?? ''}`;
}

/** HDC server 在刚启动时偶尔以退出码 0 返回诊断文本；短暂重试，绝不把诊断当设备 ID。 */
async function listTargetsWithRetry() {
  const diagnostics = [];
  for (let attempt = 1; attempt <= 3; attempt += 1) {
    const output = run(hdc, ['list', 'targets']);
    const targets = parseHdcTargets(output);
    if (targets.length > 0) return targets;
    diagnostics.push(output.trim() || '空输出');
    if (attempt < 3) await new Promise(resolvePromise => setTimeout(resolvePromise, 750 * attempt));
  }
  throw new Error(`HDC 未返回有效目标：${diagnostics.join(' | ')}`);
}

/** hilog 是持续流，不能用同步命令等待退出；收到 DONE/FATAL 后主动关闭本地主机进程。 */
function captureSmokeLog(command, args, selectedCase, timeout) {
  let cancel = () => {};
  const result = new Promise((resolvePromise, rejectPromise) => {
    const child = spawn(command, args, { cwd: root, env: process.env });
    let log = '';
    let finished = false;
    const finish = (evaluation) => {
      if (finished) return;
      finished = true;
      clearTimeout(timer);
      child.kill('SIGTERM');
      const forceTimer = setTimeout(() => child.kill('SIGKILL'), 2_000);
      forceTimer.unref();
      resolvePromise({ log, evaluation });
    };
    cancel = (reason) => finish({ status: 'failed', reason });
    const receive = (chunk) => {
      log += chunk.toString('utf8');
      if (log.length > 16 * 1024 * 1024) {
        finish({ status: 'failed', reason: 'hilog 超过 16 MiB，拒绝继续占用内存' });
        return;
      }
      const evaluation = evaluateHarmonySmokeLog(log, selectedCase);
      if (evaluation.status !== 'pending') finish(evaluation);
    };
    child.stdout.on('data', receive);
    child.stderr.on('data', receive);
    child.on('error', (error) => {
      if (finished) return;
      finished = true;
      clearTimeout(timer);
      rejectPromise(error);
    });
    child.on('close', (code) => {
      if (!finished) finish({ status: 'failed', reason: `hilog 提前退出（${code ?? '未知'}）` });
    });
    const timer = setTimeout(() => finish({ status: 'pending', reason: '设备自检超时' }), timeout);
  });
  return { result, cancel };
}

function parseArguments(args) {
  const result = {};
  const start = args[0] === '--' ? 1 : 0;
  for (let index = start; index < args.length; index += 2) {
    const key = args[index];
    const value = args[index + 1];
    if (!['--hap', '--case', '--timeout', '--install-timeout', '--output'].includes(key) || value === undefined) {
      throw new Error('用法：pnpm harmony:device:smoke -- --hap <HAP> --case <用例> ' +
        '--install-timeout <毫秒> --output <证据.json>');
    }
    result[key.slice(2)] = value;
  }
  return result;
}
