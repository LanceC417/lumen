#!/usr/bin/env node
import { readFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { validateWorkflowRegressionReport } from './lib/workflow-regression.mjs';

const reportPath = process.argv[2];
if (reportPath === undefined) {
  console.error('用法：pnpm regression:validate <真机导出的报告.json>');
  process.exit(2);
}

try {
  const absolutePath = resolve(reportPath);
  const report = JSON.parse(await readFile(absolutePath, 'utf8'));
  const result = await validateWorkflowRegressionReport(report);
  for (const warning of result.warnings) console.warn(`警告：${warning}`);
  if (!result.passed) {
    for (const error of result.errors) console.error(`失败：${error}`);
    process.exit(1);
  }
  console.log('标准样片、性能、中断恢复与产物摘要门禁全部通过。');
} catch (error) {
  console.error(`无法验证回归报告：${error.message}`);
  process.exit(2);
}
