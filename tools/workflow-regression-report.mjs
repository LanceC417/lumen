#!/usr/bin/env node
import { readFile, rename, rm, writeFile } from 'node:fs/promises';
import { dirname, resolve } from 'node:path';
import {
  buildWorkflowRegressionReport,
  createWorkflowRegressionDraft,
  validateWorkflowRegressionReport
} from './lib/workflow-regression.mjs';

const command = process.argv[2];

try {
  if (command === 'template') {
    const outputPath = resolve(process.argv[3] ?? 'workflow-regression-draft.json');
    await writeJsonAtomically(outputPath, createWorkflowRegressionDraft());
    console.log(`真机回归草稿已生成：${outputPath}`);
  } else if (command === 'build') {
    const draftArgument = process.argv[3];
    if (draftArgument === undefined) {
      printUsage();
      process.exitCode = 2;
    } else {
      const draftPath = resolve(draftArgument);
      const outputPath = resolve(process.argv[4] ?? 'workflow-regression-report.json');
      const draft = JSON.parse(await readFile(draftPath, 'utf8'));
      const report = await buildWorkflowRegressionReport(draft, dirname(draftPath));
      const validation = await validateWorkflowRegressionReport(report);
      for (const warning of validation.warnings) console.warn(`警告：${warning}`);
      if (!validation.passed) {
        for (const error of validation.errors) console.error(`失败：${error}`);
        process.exitCode = 1;
      } else {
        await writeJsonAtomically(outputPath, report);
        console.log(`真机回归正式报告已生成：${outputPath}`);
      }
    }
  } else {
    printUsage();
    process.exitCode = 2;
  }
} catch (error) {
  console.error(`无法生成回归报告：${error.message}`);
  process.exitCode = 2;
}

/** 先写同目录临时文件再重命名，避免进程中断留下半截 JSON。 */
async function writeJsonAtomically(path, value) {
  const temporaryPath = `${path}.tmp-${process.pid}`;
  try {
    await writeFile(temporaryPath, `${JSON.stringify(value, null, 2)}\n`, { flag: 'wx' });
    await rename(temporaryPath, path);
  } catch (error) {
    await rm(temporaryPath, { force: true });
    throw error;
  }
}

function printUsage() {
  console.error('用法：');
  console.error('  pnpm regression:template [草稿.json]');
  console.error('  pnpm regression:report <草稿.json> [正式报告.json]');
}
