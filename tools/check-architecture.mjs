import { readFileSync, readdirSync, statSync } from 'node:fs';
import { extname, join, relative } from 'node:path';
import { checkNumericalKernelArchitecture } from './lib/numerical-kernel-architecture.mjs';

const root = new URL('../', import.meta.url);
const harmonyRoot = new URL('../apps/harmony/entry/src/main/ets/', import.meta.url);
const failures = [];

function source(relativePath) {
  return readFileSync(new URL(`../${relativePath}`, import.meta.url), 'utf8');
}

function sourceFiles(directory) {
  const result = [];
  for (const name of readdirSync(directory)) {
    const child = join(directory, name);
    const stat = statSync(child);
    if (stat.isDirectory()) {
      result.push(...sourceFiles(child));
    } else if (extname(name) === '.ets' || extname(name) === '.ts' || extname(name) === '.tsx') {
      result.push(child);
    }
  }
  return result;
}

function lineCount(value) {
  return value === '' ? 0 : value.split(/\r?\n/).length;
}

function fail(message) {
  failures.push(message);
}

// 现有超大文件进入只减不增区：后续功能必须先抽离模块，不能继续堆进巨石文件。
const legacyLineBudgets = new Map([
  // 2026-07-18 完成新一轮状态域和应用控制器拆分，页面只保留 ArkUI 装配与少量胶水。
  // 行数预算不是“允许继续填满”的配额；新增职责必须进入组件、控制器或纯 Math 模块。
  ['apps/harmony/entry/src/main/ets/pages/Index.ets', 2_550],
  ['apps/harmony/entry/src/main/ets/services/workflow/WorkflowExecutionService.ets', 180],
  ['apps/harmony/entry/src/main/ets/services/workflow/WorkflowRasterService.ets', 1_050],
  ['apps/harmony/entry/src/main/ets/services/workflow/PanoramaWorkflowService.ets', 900],
  ['apps/harmony/entry/src/main/ets/services/workflow/TimelapseWorkflowService.ets', 580],
  ['apps/harmony/entry/src/main/ets/services/editor/EditorSessionService.ets', 2_300],
  ['apps/harmony/entry/src/main/ets/services/render/CanvasExportService.ets', 2_100],
  ['apps/harmony/entry/src/main/ets/services/raw/RawDevelopmentService.ets', 1_700],
  ['apps/harmony/entry/src/main/ets/services/render/BatchExportService.ets', 1_400],
  ['apps/harmony/entry/src/main/ets/services/workflow/AssetSetRepositoryService.ets', 1_320],
  ['apps/harmony/entry/src/main/ets/services/workflow/WorkflowJobService.ets', 1_260],
  ['apps/admin/src/App.tsx', 2_100]
]);
const defaultFileBudget = 1_200;

const checkedFiles = [
  ...sourceFiles(new URL('../apps/harmony/entry/src/main/ets/', import.meta.url).pathname),
  ...sourceFiles(new URL('../apps/admin/src/', import.meta.url).pathname),
  ...sourceFiles(new URL('../apps/backend/src/', import.meta.url).pathname),
  ...sourceFiles(new URL('../packages/shared/src/', import.meta.url).pathname)
];

for (const file of checkedFiles) {
  const repoPath = relative(root.pathname, file);
  const content = readFileSync(file, 'utf8');
  const budget = legacyLineBudgets.get(repoPath) ?? defaultFileBudget;
  const lines = lineCount(content);
  if (lines > budget) {
    fail(`${repoPath} 为 ${lines} 行，超过维护预算 ${budget} 行`);
  }
  if (/\bas any\b|@ts-ignore|@ts-expect-error/.test(content)) {
    fail(`${repoPath} 引入了被禁止的类型逃逸`);
  }
}

const indexSource = source('apps/harmony/entry/src/main/ets/pages/Index.ets');
// 只统计真正位于行首的 ArkUI 装饰器。注释中用于解释 @State / @StorageProp 的文字
// 不属于页面状态；若直接做全文匹配，会让“补充接手文档”反而触发错误的预算告警。
const reactiveStateCount =
  (indexSource.match(/^\s*@(State|StorageLink|StorageProp|Prop|Link|ObjectLink)\b/gm) ?? []).length;
if (reactiveStateCount > 17) {
  fail(`Index.ets 响应式状态达到 ${reactiveStateCount} 个，超过冻结上限 17；请先抽离状态域`);
}

const indexBuilderCount = (indexSource.match(/^\s*@Builder\b/gm) ?? []).length;
if (indexBuilderCount > 32) {
  fail(`Index.ets Builder 达到 ${indexBuilderCount} 个，超过冻结上限 32；新增视图必须使用独立组件`);
}

const harmonyTestDirectory = new URL('../apps/harmony/tests/', import.meta.url).pathname;
const harmonyTestFiles = readdirSync(harmonyTestDirectory).filter((name) => name.endsWith('.test.mjs'));
let legacyTopLevelTestFiles = 0;
let ungroupedTestFiles = 0;
for (const name of harmonyTestFiles) {
  const content = readFileSync(join(harmonyTestDirectory, name), 'utf8');
  if (!/from\s+['"]node:test['"]/.test(content)) {
    legacyTopLevelTestFiles += 1;
  }
  if (!/\bdescribe\(/.test(content)) {
    ungroupedTestFiles += 1;
  }
}
if (legacyTopLevelTestFiles > 0) {
  fail(`仍有 ${legacyTopLevelTestFiles} 个 Harmony 测试使用顶层断言；所有测试必须是命名用例`);
}
if (ungroupedTestFiles > 0) {
  fail(`仍有 ${ungroupedTestFiles} 个 Harmony 测试没有 describe() 职责分组`);
}

const harmonyFiles = sourceFiles(harmonyRoot.pathname);
const harmonySources = new Map();
for (const file of harmonyFiles) {
  const repoPath = relative(root.pathname, file);
  const content = readFileSync(file, 'utf8');
  harmonySources.set(repoPath, content);
  if (repoPath.includes('/models/') && /from\s+['"][^'"]*services\//.test(content)) {
    fail(`${repoPath} 从 Domain models 反向依赖 services`);
  }
  if (repoPath.includes('/components/') && /from\s+['"][^'"]*pages\//.test(content)) {
    fail(`${repoPath} 从可复用组件反向依赖 pages`);
  }
  // 组件只能接收展示模型和回调。若直接调用 services，业务编排会再次散回视图层，
  // 新人也无法在不理解持久化/渲染副作用的情况下安全修改 UI。
  if (repoPath.includes('/components/') && /from\s+['"][^'"]*services\//.test(content)) {
    fail(`${repoPath} 从展示组件直接依赖 services；请由页面/控制器传入数据和动作`);
  }
  if (repoPath.includes('/services/') && /from\s+['"][^'"]*pages\//.test(content)) {
    fail(`${repoPath} 从 services 反向依赖 pages`);
  }
  if (/Math\.(ts|ets)$/.test(repoPath) && /from\s+['"]@kit\./.test(content)) {
    fail(`${repoPath} 是纯 Math 模块但依赖 HarmonyOS 平台 API`);
  }
}

// C03：堆栈/融合内核只允许公共模块持有实现；worker 保留调度，不得复制统计循环。
for (const message of checkNumericalKernelArchitecture(harmonySources)) fail(message);

function stringUnion(content, name) {
  const match = content.match(new RegExp(`export\\s+type\\s+${name}\\s*=([\\s\\S]*?);`));
  if (match === null) {
    fail(`无法读取契约联合类型 ${name}`);
    return [];
  }
  return [...match[1].matchAll(/['"]([^'"]+)['"]/g)].map((item) => item[1]).sort();
}

function interfaceKeys(content, name) {
  const match = content.match(new RegExp(`export\\s+interface\\s+${name}\\s*{([\\s\\S]*?)\\n}`));
  if (match === null) {
    fail(`无法读取契约接口 ${name}`);
    return [];
  }
  const withoutComments = match[1].replace(/\/\*[\s\S]*?\*\//g, '').replace(/\/\/.*$/gm, '');
  return [...withoutComments.matchAll(/^\s*([A-Za-z][A-Za-z0-9_]*)\??\s*:/gm)]
    .map((item) => item[1])
    .sort();
}

function compareContract(label, left, right) {
  if (JSON.stringify(left) !== JSON.stringify(right)) {
    fail(`${label} 在 Harmony 客户端与 packages/shared 之间发生漂移`);
  }
}

const harmonyContract = source('apps/harmony/entry/src/main/ets/contracts/LumenContracts.ets');
const sharedFeedback = source('packages/shared/src/contracts/feedback.ts');
const sharedAnalytics = source('packages/shared/src/contracts/analytics.ts');

for (const name of ['FeedbackType', 'FeedbackStatus', 'FeedbackAttachmentKind', 'FeedbackAttachmentMediaType']) {
  compareContract(name, stringUnion(harmonyContract, name), stringUnion(sharedFeedback, name));
}
compareContract(
  'AnalyticsEventName',
  stringUnion(harmonyContract, 'AnalyticsEventName'),
  stringUnion(sharedAnalytics, 'AnalyticsEventName')
);
for (const name of ['FeedbackAttachmentUpload', 'FeedbackCreateRequest', 'FeedbackCreateResponse']) {
  compareContract(name, interfaceKeys(harmonyContract, name), interfaceKeys(sharedFeedback, name));
}
compareContract(
  'AnalyticsEvent',
  interfaceKeys(harmonyContract, 'AnalyticsEvent'),
  interfaceKeys(sharedAnalytics, 'AnalyticsEvent')
);

if (failures.length > 0) {
  console.error('架构守卫失败：');
  for (const message of failures) {
    console.error(`- ${message}`);
  }
  process.exitCode = 1;
} else {
  console.log(
    `架构守卫通过：检查 ${checkedFiles.length} 个源码文件，Index 响应式状态 ${reactiveStateCount} 个，` +
    `Builder ${indexBuilderCount} 个，` +
    `待迁移顶层断言测试 ${legacyTopLevelTestFiles} 个，未分组测试 ${ungroupedTestFiles} 个，` +
    '堆栈/融合内核归属、委托与重复检查通过。'
  );
}
