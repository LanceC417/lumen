#!/usr/bin/env node
import { spawnSync } from 'node:child_process';
import { existsSync, readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseArkTsWarnings, evaluateArkTsWarnings, stripAnsi, hasSuccessfulHarmonyBuild } from './lib/harmony-warnings.mjs';

const repositoryRoot = resolve(fileURLToPath(new URL('..', import.meta.url)));
const harmonyRoot = resolve(repositoryRoot, 'apps/harmony');
const studioHome = process.env.DEVECO_STUDIO_HOME ?? '/Applications/DevEco-Studio.app/Contents';
const sdkHome = process.env.DEVECO_SDK_HOME ?? resolve(studioHome, 'sdk');
const nodeBinary = process.env.DEVECO_NODE ?? resolve(studioHome, 'tools/node/bin/node');
const hvigorScript = process.env.HVIGOR_SCRIPT
  ?? resolve(studioHome, 'tools/hvigor/hvigor/bin/hvigor.js');
const baseline = JSON.parse(readFileSync(
  resolve(repositoryRoot, 'tools/harmony-warning-baseline.json'),
  'utf8'
));
const commonArguments = [
  '--mode', 'module',
  '-p', 'module=entry@default',
  '-p', 'product=default',
  '-p', 'buildMode=debug',
  '--no-daemon'
];

const args = process.argv.slice(2);
if (args.length > 0 && (args.length !== 2 || args[0] !== '--log')) {
  console.error('用法：node tools/verify-harmony-build.mjs [--log 已有完整构建日志]');
  process.exit(2);
}
let buildOutput;
if (args.length === 2) {
  // 仅复核已有证据，不触发第二个 Hvigor 进程，也不把日志复核声称为重新构建。
  buildOutput = readFileSync(resolve(args[1]), 'utf8');
  if (!hasSuccessfulHarmonyBuild(buildOutput)) {
    console.error('HarmonyOS 构建门禁失败：日志缺少构建成功结果');
    process.exit(1);
  }
} else {
  for (const path of [sdkHome, nodeBinary, hvigorScript]) {
    if (!existsSync(path)) {
      console.error(`HarmonyOS 构建门禁缺少本机工具：${path}`);
      process.exit(2);
    }
  }
  runHvigor('clean');
  buildOutput = runHvigor('assembleHap');
}
const warnings = parseArkTsWarnings(buildOutput, repositoryRoot);
const { failures } = evaluateArkTsWarnings(warnings, baseline);

if (failures.length > 0) {
  for (const failure of failures) console.error(`HarmonyOS 构建门禁失败：${failure}`);
  process.exit(1);
}

const reduction = baseline.maximumTotal - warnings.length;
console.log(
  `HarmonyOS ${args.length === 0 ? '干净构建' : '已有构建日志校验'}通过；ArkTS 已知文件 I/O 提示 ${warnings.length}/${baseline.maximumTotal}`
  + (reduction > 0 ? `，较基线减少 ${reduction}` : '，无新增或类型漂移')
  + '。'
);

/** 使用参数数组启动 Hvigor，不经过 shell，也不会展开或打印本机签名密钥。 */
function runHvigor(task) {
  const result = spawnSync(nodeBinary, [hvigorScript, task, ...commonArguments], {
    cwd: harmonyRoot,
    env: { ...process.env, DEVECO_SDK_HOME: sdkHome },
    encoding: 'utf8',
    maxBuffer: 64 * 1024 * 1024
  });
  const output = `${result.stdout ?? ''}${result.stderr ?? ''}`;
  process.stdout.write(output);
  if (result.error !== undefined) throw result.error;
  if (result.status !== 0) process.exit(result.status ?? 1);
  return stripAnsi(output);
}
