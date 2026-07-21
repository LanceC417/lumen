#!/usr/bin/env node
import { readFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const repositoryRoot = resolve(fileURLToPath(new URL('..', import.meta.url)));
const sourceDirectory = resolve(repositoryRoot, 'third_party/libraw');
const packagedDirectory = resolve(
  repositoryRoot,
  'apps/harmony/entry/src/main/resources/rawfile/third_party/libraw'
);
const requiredFiles = ['COPYRIGHT', 'LICENSE.LGPL', 'README-LUMEN.md'];

try {
  for (const fileName of requiredFiles) {
    const source = await readFile(resolve(sourceDirectory, fileName));
    const packaged = await readFile(resolve(packagedDirectory, fileName));
    if (!source.equals(packaged)) {
      throw new Error(`${fileName} 与固定 LibRaw 源码目录不一致`);
    }
  }

  const cmake = await readFile(
    resolve(repositoryRoot, 'apps/harmony/entry/src/main/cpp/CMakeLists.txt'),
    'utf8'
  );
  if (!/add_library\s*\(\s*lumen_raw\s+SHARED\b/.test(cmake)) {
    throw new Error('lumen_raw 必须保持独立 SHARED 动态库，许可策略改变需重新审查');
  }
  const notice = await readFile(resolve(repositoryRoot, 'THIRD_PARTY_NOTICES.md'), 'utf8');
  if (!notice.includes('LibRaw 0.22.2') || !notice.includes('LGPL-2.1')) {
    throw new Error('THIRD_PARTY_NOTICES.md 缺少固定版本或许可选择');
  }
  console.log('第三方许可文件、随包副本与 Native 动态链接边界检查通过。');
} catch (error) {
  console.error(`第三方许可检查失败：${error.message}`);
  process.exitCode = 1;
}
