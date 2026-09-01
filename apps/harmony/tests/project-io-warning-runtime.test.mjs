import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { describe, test } from 'node:test';

// 执行实际仓储方法，只替换文件系统；不把文件访问失败伪装成“文件不存在”。
function fixture(failure = '') {
  const source = readFileSync(new URL('../entry/src/main/ets/services/project/ProjectRepositoryService.ets', import.meta.url), 'utf8');
  const files = new Map([['/app/files/lumen-projects/project.lumen.json', 'previous'],
    ['/app/files/lumen-assets/owned.jpg', 'owned'], ['/outside/keep.jpg', 'original']]);
  const handles = new Map();
  const removed = [];
  let nextFd = 1;
  const fileIo = {
    OpenMode: { READ_WRITE: 1, CREATE: 2, TRUNC: 4 },
    accessSync(path) {
      if (failure === 'cleanup-access' && path.includes('.tmp-') && files.has(path)) throw new Error('cleanup access failure');
      if (failure === 'asset-access' && path.endsWith('/owned.jpg')) throw new Error('asset access failure');
      return files.has(path);
    },
    openSync(path) {
      files.set(path, ''); const fd = nextFd++; handles.set(fd, path); return { fd };
    },
    writeSync(fd, buffer) {
      files.set(handles.get(fd), new TextDecoder().decode(buffer));
      if (failure.startsWith('cleanup-') || failure === 'write') throw new Error('primary write failure');
      return buffer.byteLength;
    },
    fsyncSync() {}, closeSync(file) { handles.delete(file.fd); },
    moveFileSync(from, to) { files.set(to, files.get(from)); files.delete(from); },
    unlinkSync(path) {
      if (failure === 'cleanup-unlink' && path.includes('.tmp-')) throw new Error('cleanup unlink failure');
      removed.push(path); files.delete(path);
    },
    listFileSync() {
      if (failure === 'list') throw new Error('directory unavailable');
      return ['other.lumen.json'];
    }
  };
  const dependencies = {
    fileIo,
    util: { TextEncoder: class { encodeInto(value) { return new TextEncoder().encode(value); } } },
    toUserFacingErrorMessage: (message) => message,
    ProjectHistoryRepositoryService: { collectReferencedAssetUris() {
      if (failure === 'history') throw new Error('history unavailable'); return [];
    } }
  };
  const body = stripTypeScriptTypes(source.replace(/^import[\s\S]*?;\n/gm, '').replace(/export /g, ''));
  const Service = new Function(...Object.keys(dependencies), `${body}\nreturn ProjectRepositoryService;`)(...Object.values(dependencies));
  Service.collectReferencedAssetUris = () => {
    if (failure === 'references') throw new Error('reference index unavailable'); return [];
  };
  Service.readAndValidate = () => {
    if (failure === 'snapshot') throw new Error('snapshot unavailable'); return {};
  };
  return { Service, files, handles, removed };
}

describe('项目持久化警告的真实异常边界', () => {
  for (const failure of ['write', 'cleanup-access', 'cleanup-unlink']) {
    test(`${failure}保留写入主错误、旧正式文件和关闭句柄`, () => {
      const h = fixture(failure);
      assert.throws(() => h.Service.atomicWrite('/app/files/lumen-projects/project.lumen.json', 'replacement'),
        /项目文件写入失败：primary write failure/);
      assert.equal(h.files.get('/app/files/lumen-projects/project.lumen.json'), 'previous');
      assert.equal(h.handles.size, 0);
    });
  }
  for (const failure of ['list', 'snapshot', 'references', 'history', 'asset-access']) {
    test(`${failure}使孤儿资产回收保守延后，不误报已完成的项目删除`, () => {
      const h = fixture(failure);
      assert.doesNotThrow(() => h.Service.removeOrphanedOwnedAssets({ filesDir: '/app/files' },
        ['/app/files/lumen-assets/owned.jpg', '/outside/keep.jpg']));
      assert.deepEqual(h.removed, []);
      assert.equal(h.files.get('/app/files/lumen-assets/owned.jpg'), 'owned');
      assert.equal(h.files.get('/outside/keep.jpg'), 'original');
    });
  }
  test('所有引用读取成功后，仅回收无引用的受管素材', () => {
    const h = fixture();
    h.Service.removeOrphanedOwnedAssets({ filesDir: '/app/files' },
      ['/app/files/lumen-assets/owned.jpg', '/outside/keep.jpg']);
    assert.deepEqual(h.removed, ['/app/files/lumen-assets/owned.jpg']);
    assert.equal(h.files.get('/outside/keep.jpg'), 'original');
  });
});
