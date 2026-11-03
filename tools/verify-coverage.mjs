import { spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, readdirSync, rmSync, statSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, relative, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { evaluateChangedCoverage, evaluateCoveragePresence, parseChangedLines, parseLcov } from './lib/coverage-policy.mjs';

const root = fileURLToPath(new URL('../', import.meta.url));
const outputDirectory = mkdtempSync(join(tmpdir(), 'lumen-coverage-'));

function filesIn(directory, suffix) {
  const result = [];
  for (const name of readdirSync(resolve(root, directory))) {
    const path = join(directory, name);
    if (statSync(resolve(root, path)).isDirectory()) result.push(...filesIn(path, suffix));
    else if (name.endsWith(suffix)) result.push(path.replaceAll('\\', '/'));
  }
  return result.sort();
}

const harmonyExcluded = new Set([
  // 纯类型文件没有运行时语句；其余三项仍由源码转换夹具覆盖，不能混入直接 TS 数字。
  'apps/harmony/entry/src/main/ets/models/ColorProfile.ts',
  'apps/harmony/entry/src/main/ets/constants/LumenI18n.ts',
  'apps/harmony/entry/src/main/ets/services/editor/CanvasPresentationRepairMath.ts',
  'apps/harmony/entry/src/main/ets/services/render/PhotographicSpatialMath.ts'
]);

const lanes = [
  {
    id: 'harmony-ts', includes: ['apps/harmony/entry/src/**/*.ts'],
    tests: filesIn('apps/harmony/tests', '.test.mjs'), thresholds: [90, 80, 80],
    expected: filesIn('apps/harmony/entry/src', '.ts')
      .filter(file => !file.endsWith('.d.ts') && !harmonyExcluded.has(file))
  },
  {
    id: 'backend', imports: ['apps/backend/node_modules/tsx/dist/loader.mjs'],
    includes: ['apps/backend/src/**/*.ts'],
    excludes: ['apps/backend/src/tests/**'], tests: filesIn('apps/backend/src/tests', '.test.ts'),
    thresholds: [94, 82, 93],
    expected: filesIn('apps/backend/src', '.ts').filter(file => !file.includes('/tests/') && !file.endsWith('/main.ts'))
  },
  {
    id: 'admin-direct', includes: ['apps/admin/src/**/*.ts'], tests: filesIn('apps/admin/tests', '.test.mjs'),
    thresholds: [95, 90, 95], expected: [
      'apps/admin/src/adminLabels.ts', 'apps/admin/src/adminRequestScope.ts', 'apps/admin/src/api.ts'
    ]
  },
  {
    id: 'tools-libraries', includes: [
      'tools/lib/harmony-warnings.mjs', 'tools/lib/workflow-regression.mjs',
      'tools/lib/image-quality.mjs', 'tools/lib/png-rgba.mjs', 'tools/lib/device-smoke.mjs',
      'tools/lib/numerical-kernel-architecture.mjs'
    ], tests: [...filesIn('tools/tests', '.test.mjs'),
      'apps/harmony/tests/workflow-regression-gate.test.mjs'], thresholds: [60, 55, 70], expected: [
      'tools/lib/harmony-warnings.mjs', 'tools/lib/workflow-regression.mjs',
      'tools/lib/image-quality.mjs', 'tools/lib/png-rgba.mjs', 'tools/lib/device-smoke.mjs',
      'tools/lib/numerical-kernel-architecture.mjs'
    ]
  }
];

const allCoverage = new Map();
const failures = [];
try {
  for (const lane of lanes) {
    const destination = join(outputDirectory, `${lane.id}.lcov`);
    const args = [];
    for (const imported of lane.imports ?? []) args.push('--import', resolve(root, imported));
    args.push('--experimental-test-coverage');
    for (const include of lane.includes) args.push(`--test-coverage-include=${include}`);
    for (const exclude of lane.excludes ?? []) args.push(`--test-coverage-exclude=${exclude}`);
    args.push(`--test-coverage-lines=${lane.thresholds[0]}`,
      `--test-coverage-branches=${lane.thresholds[1]}`, `--test-coverage-functions=${lane.thresholds[2]}`,
      '--test-reporter=dot', '--test-reporter-destination=stdout',
      '--test-reporter=lcov', `--test-reporter-destination=${destination}`, '--test', ...lane.tests);
    console.log(`\n覆盖率测试层：${lane.id}`);
    const result = spawnSync(process.execPath, args, { cwd: root, env: process.env, stdio: 'inherit' });
    if (result.status !== 0 || result.error || result.signal) {
      failures.push(`${lane.id}: 覆盖率测试失败（退出码 ${result.status ?? '无'}${result.signal ? `，信号 ${result.signal}` : ''}）`);
      continue;
    }
    const coverage = parseLcov(readFileSync(destination, 'utf8'), root);
    failures.push(...evaluateCoveragePresence(coverage, lane.expected, lane.id));
    for (const [file, value] of coverage) allCoverage.set(file, value);
    console.log(`${lane.id}: ${coverage.size} 个文件进入可信分母，存在性与阈值通过`);
  }

  const base = process.env.LUMEN_COVERAGE_BASE?.trim();
  if (base) {
    const diff = spawnSync('git', ['diff', '--unified=0', `${base}...HEAD`, '--'],
      { cwd: root, encoding: 'utf8' });
    if (diff.status !== 0) failures.push(`无法读取覆盖率基准 ${base}：${diff.stderr?.trim() || '未知错误'}`);
    else {
      const changed = parseChangedLines(diff.stdout);
      const result = evaluateChangedCoverage(allCoverage, changed);
      failures.push(...result.failures);
      const summary = result.summary;
      console.log(`变更覆盖：可执行行 ${summary.hitLines}/${summary.executable}，` +
        `分支 ${summary.hitBranches}/${summary.branches}，函数 ${summary.hitFunctions}/${summary.functions}`);
    }
  } else {
    console.log('未设置 LUMEN_COVERAGE_BASE：本地仅执行全局阈值；PR CI 会额外检查变更覆盖率。');
  }
} finally {
  rmSync(outputDirectory, { recursive: true, force: true });
}

if (failures.length) {
  for (const failure of failures) console.error(`覆盖率门禁失败：${failure}`);
  process.exitCode = 1;
} else {
  console.log('\n分层覆盖率门禁通过。ETS/ArkUI、设备 SDK 与原生设备路径不计入上述 Node 百分比。');
}
