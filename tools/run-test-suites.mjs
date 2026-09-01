import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { repositoryTestSuites, runTestSuites } from './lib/test-suite-runner.mjs';

const root = fileURLToPath(new URL('../', import.meta.url));
const result = runTestSuites(repositoryTestSuites,
  suite => spawnSync('pnpm', suite.args, { cwd: root, env: process.env, stdio: 'inherit' }),
  suite => console.log(`\n开始测试组：${suite.id}`));
console.log('\n全仓测试组结果（不是覆盖率）：');
for (const suite of result.results) {
  console.log(`${suite.id}: ${suite.passed ? '通过' : '失败'}（退出码 ${suite.exitCode ?? '无'}）`);
  if (suite.error) console.error(`${suite.id}: ${suite.error}`);
  if (suite.signal) console.error(`${suite.id}: ${suite.signal}`);
}
if (result.notRun.length) console.error(`中断后未运行：${result.notRun.join('、')}`);
process.exitCode = result.passed ? 0 : 1;
