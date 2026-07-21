#!/usr/bin/env node
import { spawnSync } from 'node:child_process';
import { existsSync, readFileSync } from 'node:fs';
import { relative, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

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

for (const path of [sdkHome, nodeBinary, hvigorScript]) {
  if (!existsSync(path)) {
    console.error(`HarmonyOS 构建门禁缺少本机工具：${path}`);
    process.exit(2);
  }
}

runHvigor('clean');
const buildOutput = runHvigor('assembleHap');
const warnings = parseArkTsWarnings(buildOutput);
const failures = [];
const counts = new Map();

for (const warning of warnings) {
  if (!warning.segment.includes(baseline.message)) {
    failures.push(`${warning.file}:${warning.line} 出现未登记 ArkTS 告警`);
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

if (failures.length > 0) {
  for (const failure of failures) console.error(`HarmonyOS 构建门禁失败：${failure}`);
  process.exit(1);
}

const reduction = baseline.maximumTotal - warnings.length;
console.log(
  `HarmonyOS 干净构建通过；ArkTS 已知文件 I/O 提示 ${warnings.length}/${baseline.maximumTotal}`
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

function parseArkTsWarnings(output) {
  const matches = [...output.matchAll(/ArkTS:WARN File: (.+?):(\d+):(\d+)/g)];
  return matches.map((match, index) => {
    const absoluteFile = match[1].trim();
    const nextIndex = matches[index + 1]?.index ?? output.length;
    return {
      file: relative(repositoryRoot, absoluteFile).replaceAll('\\', '/'),
      line: Number(match[2]),
      segment: output.slice(match.index, nextIndex)
    };
  });
}

function stripAnsi(value) {
  return value.replace(/\u001b\[[0-9;]*m/g, '');
}
