import { createHash } from 'node:crypto';
import { createRequire } from 'node:module';
import { posix } from 'node:path';

// 复用 shared 显式声明的 TypeScript 开发依赖，不依赖 pnpm 的传递依赖提升。
const ts = createRequire(new URL('../../packages/shared/package.json', import.meta.url))('typescript');
const workflow = 'apps/harmony/entry/src/main/ets/services/workflow/';
const stack = `${workflow}StackModeMath.ts`;
const blend = `${workflow}MultiBandBlendMath.ts`;
const taskMath = `${workflow}WorkflowTaskPoolMath.ts`;
const executor = `${workflow}StackWorkflowExecutor.ets`;
const worker = `${workflow}WorkflowTaskPoolService.ets`;
const stackFunctions = ['averageStripe', 'extremumStripe', 'medianStripe',
  'robustDenoiseStripe', 'removeMovingObjectsStripe'];
const owners = new Map([
  ...stackFunctions.map(name => [name, stack]),
  ['StackStreamingAccumulator', stack], ['blendRgbaMultiBand', blend],
  ['fuseWorkflowStackStripe', taskMath]
]);

function visit(node, action) {
  action(node);
  ts.forEachChild(node, child => { visit(child, action); });
}

function nameOf(node) {
  return node.name && (ts.isIdentifier(node.name) || ts.isStringLiteral(node.name))
    ? node.name.text : undefined;
}

function isLoop(node) {
  return ts.isForStatement(node) || ts.isForOfStatement(node) || ts.isForInStatement(node) ||
    ts.isWhileStatement(node) || ts.isDoStatement(node);
}

// 比较大函数体和循环子树：忽略注释、排版、类型标注和标识符改名，保留运算、
// 字面量及同一标识符的引用关系。短小的 byte/luma 等通用工具不属于复制内核证据。
function fingerprint(node) {
  const identifiers = new Map();
  const parts = [];
  function append(current) {
    if (ts.isTypeNode(current)) return;
    if (ts.isIdentifier(current)) {
      if (!identifiers.has(current.text)) identifiers.set(current.text, identifiers.size);
      parts.push(`id:${identifiers.get(current.text)}`);
    } else if (ts.isLiteralExpression(current)) {
      parts.push(`${current.kind}:${JSON.stringify(current.text)}`);
    } else {
      parts.push(String(current.kind));
    }
    ts.forEachChild(current, append);
  }
  append(node);
  // 最小的完整 stripe 内核（median/average）为 88 个节点，不能把它们排除在外。
  return parts.length < 80 ? undefined : createHash('sha256').update(parts.join('|')).digest('hex');
}

function normalizedModule(file, specifier) {
  if (!specifier.startsWith('.')) return specifier;
  return posix.normalize(posix.join(posix.dirname(file), specifier)).replace(/\.(ts|ets)$/, '');
}

function importedBindings(file, ast) {
  const result = new Map();
  for (const node of ast.statements) {
    if (!ts.isImportDeclaration(node) || !ts.isStringLiteral(node.moduleSpecifier) ||
      node.importClause?.isTypeOnly) continue;
    const bindings = node.importClause?.namedBindings;
    if (!bindings || !ts.isNamedImports(bindings)) continue;
    for (const item of bindings.elements) {
      if (!item.isTypeOnly) result.set(item.name.text, {
        module: normalizedModule(file, node.moduleSpecifier.text),
        name: (item.propertyName ?? item.name).text
      });
    }
  }
  return result;
}

/** 输入为仓库相对路径 → 源码；不执行被检查的生产代码。 */
export function checkNumericalKernelArchitecture(sources) {
  const failures = new Set();
  const files = new Map();
  for (const [file, source] of sources) {
    if (!file.startsWith('apps/harmony/entry/src/main/ets/')) continue;
    const ast = ts.createSourceFile(file, source, ts.ScriptTarget.Latest, true, ts.ScriptKind.TS);
    files.set(file, { ast, bindings: importedBindings(file, ast), functions: [], declarations: [] });
    visit(ast, node => {
      if (ts.isFunctionLike(node) && node.body) files.get(file).functions.push(node);
      if (ts.isFunctionDeclaration(node) || ts.isMethodDeclaration(node) ||
        ts.isClassDeclaration(node) || ts.isVariableDeclaration(node)) {
        files.get(file).declarations.push(node);
      }
    });
  }
  const fail = (file, reason) => failures.add(`${file}: 数值内核单一实现守卫：${reason}`);
  for (const [name, owner] of owners) {
    if (!files.get(owner)?.declarations.some(node => nameOf(node) === name)) {
      fail(owner, `缺少公共入口 ${name}`);
    }
  }
  for (const [file, { declarations }] of files) {
    for (const node of declarations) {
      const name = nameOf(node);
      const owner = owners.get(name);
      const medianWrapper = file === executor && ts.isMethodDeclaration(node) &&
        name === 'medianStripe' && nameOf(node.parent) === 'StackWorkflowExecutor';
      if (owner && owner !== file && !medianWrapper) {
        fail(file, `${name} 的唯一实现属于 ${owner}；请导入公共内核`);
      }
    }
  }

  // 历史复发入口必须继续委托真实导入；留下 import 再添加自己的统计循环也会失败。
  function requireDelegation(file, functionName, required, dispatchOnly = false) {
    const entry = files.get(file);
    const nodes = entry?.functions.filter(node => nameOf(node) === functionName) ?? [];
    if (nodes.length !== 1) {
      fail(file, `预期一个 ${functionName} 入口，实际 ${nodes.length} 个`);
      return;
    }
    const node = nodes[0];
    const called = new Set();
    const allowedNames = new Set(required.map(([name]) => name));
    visit(node, child => {
      if (ts.isCallExpression(child) || ts.isNewExpression(child)) {
        const binding = ts.isIdentifier(child.expression)
          ? entry.bindings.get(child.expression.text) : undefined;
        const matches = binding && required.some(([name, owner]) =>
          binding.name === name && binding.module === owner.replace(/\.(ts|ets)$/, ''));
        if (matches) called.add(binding.name);
        const progress = functionName === 'stackBase' && ts.isCallExpression(child) &&
          ts.isIdentifier(child.expression) && child.expression.text === 'checkpoint';
        if (dispatchOnly && !matches && !progress) {
          fail(file, `${functionName} 只能调度公共内核和进度检查，发现其它调用`);
        }
      }
      if (dispatchOnly && (isLoop(child) || ts.isElementAccessExpression(child) ||
        (child !== node && ts.isFunctionLike(child)))) {
        fail(file, `${functionName} 不得包含像素索引、循环或嵌套实现`);
      }
      if ((ts.isVariableDeclaration(child) || ts.isParameter(child) || ts.isBindingElement(child) ||
        ts.isFunctionDeclaration(child)) && entry.bindings.has(nameOf(child))) {
        fail(file, `${functionName} 不得遮蔽公共内核导入 ${nameOf(child)}`);
      }
    });
    for (const name of allowedNames) {
      if (!called.has(name)) fail(file, `${functionName} 必须调用来自公共模块的 ${name}`);
    }
  }
  requireDelegation(taskMath, 'stackBase', stackFunctions.map(name => [name, stack]), true);
  requireDelegation(executor, 'medianStripe', [['medianStripe', stack]], true);
  requireDelegation(executor, 'stackStriped', [['StackStreamingAccumulator', stack],
    ['robustDenoiseStripe', stack], ['removeMovingObjectsStripe', stack]]);
  requireDelegation(worker, 'workflowStackStripeWorker', [['fuseWorkflowStackStripe', taskMath]]);
  requireDelegation(worker, 'workflowPanoramaBlendWorker', [['blendRgbaMultiBand', blend]]);

  const fingerprints = new Map();
  function fragments(ast, action) {
    visit(ast, node => {
      const fragment = ts.isFunctionLike(node) && node.body ? node.body : isLoop(node) ? node : undefined;
      if (fragment) {
        const key = fingerprint(fragment);
        if (key) action(key, fragment);
      }
    });
  }
  for (const owner of [stack, blend]) {
    const entry = files.get(owner);
    if (entry) fragments(entry.ast, key => { fingerprints.set(key, owner); });
  }
  for (const [file, { ast }] of files) {
    fragments(ast, (key, fragment) => {
      const owner = fingerprints.get(key);
      if (owner && owner !== file) {
        const line = ast.getLineAndCharacterOfPosition(fragment.getStart(ast)).line + 1;
        fail(file, `第 ${line} 行复制了 ${owner} 的函数/循环；改名也不能维护第二份实现`);
      }
    });
  }
  return [...failures];
}
