import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtemp, mkdir, rm, writeFile } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { describe, it } from 'node:test';

// 沿生产包的真实解析链加载，避免只检查锁文件或误测另一份未被消费者使用的副本。
const backendRequire = createRequire(new URL('../../apps/backend/package.json', import.meta.url));
const fastifyRequire = createRequire(backendRequire.resolve('fastify'));
const tsupRequire = createRequire(backendRequire.resolve('tsup'));
const adminRequire = createRequire(new URL('../../apps/admin/package.json', import.meta.url));
const viteRequire = createRequire(adminRequire.resolve('vite'));
const postcssRequire = createRequire(viteRequire.resolve('postcss'));

describe('第三方依赖安全边界的实际运行回归', () => {
  it('路由表不把继承属性误认成 HTTP 方法，普通路由仍可用', () => {
    const router = fastifyRequire('find-my-way')();
    const handler = () => {};
    router.on('GET', '/safe', handler);
    for (const method of ['constructor', 'toString', '__proto__', 'valueOf']) {
      assert.equal(router.find(method, '/safe'), null);
    }
    assert.equal(router.find('GET', '/safe').handler, handler);
    router.reset();
    assert.equal(router.find('constructor', '/safe'), null);
  });

  it('URI authority 的反斜线/混合分隔符必须报告异常而非冒充合法主机', () => {
    const uri = fastifyRequire('fast-uri');
    for (const input of [
      'https://evil.example\\@allowed.example',
      'https:\\\\evil.example/path',
      'https:/\\evil.example/path',
      'https:\\/evil.example/path'
    ]) {
      assert.ok(uri.parse(input).error, input);
      assert.throws(() => uri.resolve('https://allowed.example/', input), Error, input);
    }
    assert.equal(uri.resolve('https://allowed.example/photos/', '../safe.jpg'),
      'https://allowed.example/safe.jpg');
  });

  it('CSS 无来源路径时，不从注释里的绝对路径加载本机源映射', async () => {
    await withSourceMaps(async ({ secretMap }) => {
      const postcss = viteRequire('postcss');
      const root = postcss.parse(`a { color: red }\n/*# sourceMappingURL=${secretMap} */`);
      assert.equal(root.source.input.map, undefined);
    });
  });

  it('CSS 自动源映射不能越过来源目录，但合法相邻源映射仍工作', async () => {
    await withSourceMaps(async ({ sourceDirectory, marker }) => {
      const postcss = viteRequire('postcss');
      const from = join(sourceDirectory, 'input.css');
      const escaped = postcss.parse('a{}\n/*# sourceMappingURL=../private.map */', { from });
      assert.equal(escaped.source.input.map, undefined);
      const valid = postcss.parse('a{}\n/*# sourceMappingURL=neighbor.map */', { from });
      assert.deepEqual(valid.source.input.map.consumer().sourcesContent, [marker]);
    });
  });

  it('非安全随机 ID 的负数/零长度，以及自定义生成器零长度，不得无限循环', () => {
    // 故障版本会阻塞事件循环，所以放在有超时的子进程中，不能拖死整个测试任务。
    const requirePath = postcssRequire.resolve('nanoid');
    const child = spawnSync(process.execPath, ['--input-type=module', '-e', `
      import assert from 'node:assert/strict';
      import { createRequire } from 'node:module';
      const require = createRequire(${JSON.stringify(requirePath)});
      const secure = require('nanoid');
      const ordinary = require('nanoid/non-secure');
      assert.equal(ordinary.nanoid(-1), '');
      assert.equal(ordinary.nanoid(0), '');
      assert.equal(ordinary.customAlphabet('ab', -1)(), '');
      assert.equal(ordinary.customAlphabet('ab', 0)(), '');
      assert.equal(secure.customAlphabet('ab', 0)(), '');
      assert.equal(secure.customAlphabet('ab', 8)(0), '');
      assert.equal(secure.customRandom('ab', 0, size => new Uint8Array(size))(), '');
      assert.match(ordinary.customAlphabet('ab', 8)(), /^[ab]{8}$/);
      assert.match(secure.customAlphabet('ab', 8)(), /^[ab]{8}$/);
    `], { encoding: 'utf8', timeout: 3000 });
    assert.equal(child.error, undefined, child.error?.message);
    assert.equal(child.status, 0, child.stderr);
  });

  it('tsup 和其配置打包器实际解析同一安全 esbuild，构建 API 可运行', async () => {
    const esbuild = tsupRequire('esbuild');
    const bundleRequire = createRequire(tsupRequire.resolve('bundle-require'));
    assert.equal(bundleRequire('esbuild').version, esbuild.version);
    const [major, minor, patch] = esbuild.version.split('.').map(Number);
    assert.ok(major > 0 || minor > 28 || (minor === 28 && patch >= 1), esbuild.version);
    const output = await esbuild.build({
      stdin: { contents: 'export const answer: number = 42;', loader: 'ts', sourcefile: 'fixture.ts' },
      bundle: true, format: 'esm', platform: 'node', target: 'node22', write: false,
      sourcemap: 'inline'
    });
    assert.match(output.outputFiles[0].text, /answer = 42/);
    assert.match(output.outputFiles[0].text, /sourceMappingURL=data:/);
  });
});

async function withSourceMaps(run) {
  // 只生成并回收本次专属临时样本，不读取项目凭据或其它真实文件。
  const directory = await mkdtemp(join(tmpdir(), 'lumen-dependency-security-'));
  const sourceDirectory = join(directory, 'css');
  const secretMap = join(directory, 'private.map');
  const marker = 'isolated-source-map-marker';
  const map = JSON.stringify({ version: 3, file: 'output.css', sources: ['input.css'],
    names: [], mappings: 'AAAA', sourcesContent: [marker] });
  try {
    await mkdir(sourceDirectory);
    await writeFile(secretMap, map);
    await writeFile(join(sourceDirectory, 'neighbor.map'), map);
    await run({ sourceDirectory, secretMap, marker });
  } finally {
    await rm(directory, { recursive: true, force: true });
  }
}
