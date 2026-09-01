import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { posix } from 'node:path';
import { describe, test } from 'node:test';
import * as externalMath from '../entry/src/main/ets/services/import/ExternalImportMath.ts';
import * as rawCache from '../entry/src/main/ets/services/raw/NativeRawCacheMath.ts';
import { isManagedRawOutputDirectory } from '../entry/src/main/ets/services/raw/RawManagedOutputMath.ts';

const context = { filesDir: '/app/files' };
const inbox = `${context.filesDir}/lumen-share-inbox`;
const GiB = 1024 ** 3;
function load(path, name, dependencies) {
  const source = readFileSync(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');
  return new Function(...Object.keys(dependencies), `${stripTypeScriptTypes(
    source.replace(/^import[\s\S]*?;\n/gm, '').replace(/export /g, ''))}\nreturn ${name};`)(...Object.values(dependencies));
}

/** 只替代平台文件边界；生产队列、JSON读回、状态转换及清理方法均真实执行。 */
function storage() {
  const nodes = new Map();
  const handles = new Map();
  const calls = [];
  let nextFd = 1;
  let nextId = 1;
  const key = (path) => path.startsWith('/') ? posix.normalize(path) : path;
  const put = (path, data = '', size) => nodes.set(key(path), {
    directory: false, data: Buffer.from(data), size: size ?? Buffer.byteLength(data)
  });
  const directory = (path) => nodes.set(key(path), { directory: true, size: 0 });
  directory('/app'); directory('/app/files'); directory(inbox);
  const resolve = (value) => typeof value === 'number' ? handles.get(value)?.node : nodes.get(key(value));
  const fileIo = {
    OpenMode: { READ_ONLY: 1, READ_WRITE: 2, CREATE: 4, TRUNC: 8 },
    accessSync: (path) => nodes.has(key(path)),
    mkdirSync(path) { directory(path); calls.push(['mkdir', path]); },
    statSync(value) {
      const node = resolve(value);
      if (!node) throw new Error('ENOENT');
      return { size: node.size, mtime: 0, isDirectory: () => node.directory };
    },
    async stat(value) { return fileIo.statSync(value); },
    listFileSync(path) {
      const prefix = `${key(path)}/`;
      return [...nodes.keys()].filter((entry) => entry.startsWith(prefix) &&
        !entry.substring(prefix.length).includes('/')).map((entry) => entry.substring(prefix.length));
    },
    openSync(path, mode) {
      calls.push(['open', path, mode]);
      if (!nodes.has(key(path)) && (mode & 4)) put(path);
      const node = nodes.get(key(path));
      if (!node) throw new Error('ENOENT');
      if (mode & 8) { node.size = 0; node.data = Buffer.alloc(0); }
      const fd = nextFd++;
      handles.set(fd, { node, path, position: 0 });
      return { fd };
    },
    closeSync(file) { handles.delete(typeof file === 'number' ? file : file.fd); },
    async copyFile(fd, path) {
      calls.push(['copy', path]);
      await Promise.resolve();
      const source = handles.get(fd).node;
      put(path, source.data, source.size);
    },
    async read(fd, buffer, options) {
      const handle = handles.get(fd);
      const length = Math.min(options.length, handle.node.size - handle.position);
      if (length > 0 && handle.node.data.length > handle.position) {
        new Uint8Array(buffer).set(handle.node.data.subarray(handle.position, handle.position + length));
      }
      handle.position += length;
      return length;
    },
    async write(fd, buffer) {
      const handle = handles.get(fd);
      if (handle.position + buffer.byteLength <= 4096) {
        const next = Buffer.alloc(handle.position + buffer.byteLength);
        handle.node.data.copy(next);
        new Uint8Array(next.buffer, next.byteOffset, next.byteLength).set(new Uint8Array(buffer), handle.position);
        handle.node.data = next;
      }
      handle.position += buffer.byteLength;
      handle.node.size = Math.max(handle.node.size, handle.position);
      return buffer.byteLength;
    },
    writeSync(fd, buffer) {
      const handle = handles.get(fd);
      handle.node.data = Buffer.from(buffer);
      handle.node.size = buffer.byteLength;
      return buffer.byteLength;
    },
    fsyncSync() {},
    readTextSync(path) { calls.push(['readText', path]); return nodes.get(key(path)).data.toString(); },
    moveFileSync(from, to) { nodes.set(key(to), nodes.get(key(from))); nodes.delete(key(from)); },
    unlinkSync(path) { calls.push(['unlink', path]); nodes.delete(key(path)); },
    rmdirSync(path) { calls.push(['rmdir', path]); nodes.delete(key(path)); }
  };
  const util = {
    generateRandomUUID: () => `00000000-0000-4000-8000-${String(nextId++).padStart(12, '0')}`,
    TextEncoder: class { encodeInto(text) { return new TextEncoder().encode(text); } }
  };
  return { nodes, calls, handles, put, directory, fileIo, util };
}

function externalHarness() {
  const disk = storage();
  const BoundedFileCopyService = load('services/import/BoundedFileCopyService.ets', 'BoundedFileCopyService', disk);
  const Service = load('services/import/ExternalImportService.ets', 'ExternalImportService', {
    ...externalMath, ...disk, BoundedFileCopyService,
    statfs: { getFreeSizeSync: () => 100 * GiB, getTotalSizeSync: () => 128 * GiB },
    wantConstant: { Params: { PARAMS_STREAM: 'streams' } },
    ImportService: { async importExternalUri() { assert.fail('multi-frame receive must not import a single asset'); } }
  });
  return { ...disk, Service };
}

describe('外部接收与工作流恢复的真实服务边界', () => {
  test('并发Want共享一次容量快照事务，6GiB之后第二批不再复制', async () => {
    const h = externalHarness();
    const wants = [0, 1].map((batch) => {
      const streams = [0, 1].map((frame) => `content://provider/${batch}-${frame}.jpg`);
      for (const uri of streams) h.put(uri, '', 3 * GiB);
      return { action: externalMath.LUMEN_SHARE_ACTION_MULTIPLE, parameters: { streams } };
    });
    const results = await Promise.all(wants.map((want) => h.Service.receiveWant(context, want)));
    assert.deepEqual(results.map((result) => result.acceptedCount), [2, 0]);
    assert.equal(h.Service.currentInboxPayloadBytes(context), 6 * GiB);
    assert.equal(h.calls.filter(([operation, path, mode]) =>
      operation === 'open' && path.startsWith(inbox) && path.endsWith('.jpg') && (mode & 4)).length, 2);
    assert.equal(h.handles.size, 0);
  });

  test('一批基础设施异常不毒化后续Want接收', async () => {
    const h = externalHarness();
    const realMkdir = h.fileIo.mkdirSync;
    let failOnce = true;
    h.fileIo.mkdirSync = (path) => {
      if (failOnce) { failOnce = false; throw new Error('injected disk failure'); }
      realMkdir(path);
    };
    const want = { action: externalMath.LUMEN_SHARE_ACTION_MULTIPLE, parameters: { streams: [] } };
    await assert.rejects(h.Service.receiveWant(context, want), /injected/);
    assert.equal((await h.Service.receiveWant(context, want)).handled, true);
    assert.equal(h.handles.size, 0);
  });

  test('恢复回执拒绝目录越界、错配ID、重复文件、非法计数及超大JSON，合法旧回执仍可恢复', () => {
    const h = externalHarness();
    const id = '00000000-0000-4000-8000-000000000100';
    const payload = `${inbox}/${id}`;
    const path = `${inbox}/${id}.receipt.json`;
    h.directory(payload);
    h.put(`${payload}/a.jpg`, 'source-a'); h.put(`${payload}/b.jpg`, 'source-b');
    h.put('/app/files/user.jpg', 'untouched');
    const receipt = {
      kind: 'lumen-external-import-receipt', schemaVersion: 1, receiptId: id,
      receivedAt: new Date().toISOString(), mode: 'multiple',
      inboxUris: [`${payload}/a.jpg`, `${payload}/b.jpg`], displayNames: ['a.jpg', 'b.jpg'],
      rejectedCount: 0, message: 'received'
    };
    const read = (value, size) => { h.put(path, JSON.stringify(value), size); return h.Service.readReceipt(context, path); };
    assert.deepEqual(read(receipt), receipt);
    for (const invalid of [
      { ...receipt, receiptId: `${id}1` },
      { ...receipt, inboxUris: [`${payload}/../../user.jpg`, `${payload}/b.jpg`] },
      { ...receipt, inboxUris: [`${payload}/.`, `${payload}/b.jpg`] },
      { ...receipt, inboxUris: [`${payload}/a.jpg`, `${payload}/a.jpg`] },
      { ...receipt, inboxUris: [22, `${payload}/b.jpg`] },
      { ...receipt, displayNames: [22, 'b'] },
      { ...receipt, rejectedCount: -1 }, { ...receipt, rejectedCount: 0.5 }
    ]) assert.equal(read(invalid), undefined);
    const textReads = h.calls.filter(([operation]) => operation === 'readText').length;
    assert.equal(read(receipt, 2 * 1024 * 1024 + 1), undefined);
    assert.equal(h.calls.filter(([operation]) => operation === 'readText').length, textReads);
    const single = { ...receipt, mode: 'single', inboxUris: [], displayNames: ['a'],
      asset: { uri: '/app/files/lumen-assets/../user.jpg' } };
    assert.equal(read(single), undefined);
    assert.equal(h.nodes.get('/app/files/user.jpg').data.toString(), 'untouched');
    assert.equal(h.calls.filter(([operation]) => operation === 'unlink').length, 0);
  });

  test('有界复制正确处理部分读写，增长/缩短/取消不会超出预检字节数', async () => {
    for (const scenario of ['partial', 'grown', 'short', 'cancelled', 'invalid-write']) {
      const h = storage();
      const Copy = load('services/import/BoundedFileCopyService.ets', 'BoundedFileCopyService', h);
      h.put('/source', scenario === 'grown' ? 'abcdefg' : scenario === 'short' ? 'abc' : 'abcdef');
      h.put('/target');
      const source = h.fileIo.openSync('/source', 1);
      const target = h.fileIo.openSync('/target', 2);
      const realRead = h.fileIo.read;
      const realWrite = h.fileIo.write;
      let reads = 0;
      h.fileIo.read = (fd, buffer, options) => {
        reads += 1;
        return realRead(fd, buffer, { length: Math.min(2, options.length) });
      };
      h.fileIo.write = (fd, buffer) => scenario === 'invalid-write'
        ? Promise.resolve(0) : realWrite(fd, buffer.slice(0, 1));
      const copy = Copy.copyExactBytes(source.fd, target.fd, 6,
        () => scenario === 'cancelled' && reads >= 1);
      if (scenario === 'partial') {
        await copy;
        assert.equal(h.nodes.get('/target').data.toString(), 'abcdef');
      } else await assert.rejects(copy, /大小不一致|IMPORT_CANCELLED|未完整写入/);
      assert.ok(h.nodes.get('/target').size <= 6);
      assert.equal(h.nodes.get('/source').data.toString(), scenario === 'grown' ? 'abcdefg' :
        scenario === 'short' ? 'abc' : 'abcdef');
    }
  });

  test('工作流素材导入在复制前检查空间，并使用异步有界复制而非主线程copyFileSync', async () => {
    for (const freeBytes of [512 * 1024 ** 2, 20 * GiB]) {
      const h = storage();
      const BoundedFileCopyService = load('services/import/BoundedFileCopyService.ets', 'BoundedFileCopyService', {
        ...h, evaluateExternalImportStorageBudget: externalMath.evaluateExternalImportStorageBudget,
        statfs: { getFreeSizeSync: () => freeBytes, getTotalSizeSync: () => 64 * GiB }
      });
      let copies = 0;
      const actualCopy = BoundedFileCopyService.copyExactBytes;
      BoundedFileCopyService.copyExactBytes = async (...args) => { copies += 1; return actualCopy(...args); };
      const Assets = load('services/workflow/AssetSetRepositoryService.ets', 'AssetSetRepositoryService', {
        ...h, BoundedFileCopyService, evaluateExternalImportStorageBudget: externalMath.evaluateExternalImportStorageBudget,
        statfs: { getFreeSizeSync: () => freeBytes, getTotalSizeSync: () => 64 * GiB },
        WorkflowCatalogService: { isRawExtension: () => false, isAcceptedExtension: () => true },
        toUserFacingErrorMessage: (message) => message
      });
      Assets.readDecodableDimensions = async () => ({ width: 3, height: 2 });
      h.put('/photo.jpg', 'abcdef');
      h.directory('/payload');
      const result = await Assets.importAsset(context, 'stack', 'set-001', '/payload', '/photo.jpg', 0, false);
      assert.equal(result.state, freeBytes < GiB ? 'unreadable' : 'available');
      assert.equal(copies, freeBytes < GiB ? 0 : 1);
      assert.equal(h.nodes.get('/photo.jpg').data.toString(), 'abcdef');
      assert.equal(h.handles.size, 0);
    }
  });

  test('单图同毫秒并发副本不撞名，复制中取消保持原始错误码并清理自己的文件', async () => {
    const h = storage();
    const BoundedFileCopyService = load('services/import/BoundedFileCopyService.ets', 'BoundedFileCopyService', h);
    const Import = load('services/import/ImportService.ets', 'ImportService', {
      ...h, BoundedFileCopyService, Date: { now: () => 100 }
    });
    h.put('/first.jpg', 'first'); h.put('/second.jpg', 'second');
    const paths = await Promise.all([
      Import.copyIntoLibrary(context, '/first.jpg', 'jpg'),
      Import.copyIntoLibrary(context, '/second.jpg', 'jpg')
    ]);
    assert.notEqual(paths[0], paths[1]);
    assert.equal(h.nodes.get(paths[0]).data.toString(), 'first');
    assert.equal(h.nodes.get(paths[1]).data.toString(), 'second');
    const before = new Set(h.nodes.keys());
    await assert.rejects(Import.copyIntoLibrary(context, '/first.jpg', 'jpg', () => true),
      (error) => error.message === 'IMPORT_CANCELLED');
    assert.deepEqual(new Set(h.nodes.keys()), before);
    await assert.rejects(Import.copyIntoLibrary(context, '/first.jpg', 'jpg', undefined, 20), /大小不一致/);
    assert.deepEqual(new Set(h.nodes.keys()), before);
    assert.equal(h.handles.size, 0);
  });

  for (const operation of ['read', 'write']) {
    test(`有界复制${operation}拒绝沿调用链传播，单图与外部导入均释放FD和自己的半成品`, async () => {
      const h = externalHarness();
      const BoundedFileCopyService = load('services/import/BoundedFileCopyService.ets', 'BoundedFileCopyService', h);
      const Import = load('services/import/ImportService.ets', 'ImportService', { ...h, BoundedFileCopyService });
      h.put('/photo.jpg', 'original');
      h.directory('/app/files/lumen-assets');
      const before = new Set(h.nodes.keys());
      h.fileIo[operation] = async () => { throw new Error(`injected ${operation} failure`); };
      await assert.rejects(Import.copyIntoLibrary(context, '/photo.jpg', 'jpg'), new RegExp(`injected ${operation}`));
      assert.equal(h.handles.size, 0);
      assert.deepEqual(new Set(h.nodes.keys()), before);
      await assert.rejects(h.Service.copyAuthorizedUri('/photo.jpg', `${inbox}/partial.jpg`, 0, context.filesDir),
        new RegExp(`injected ${operation}`));
      assert.equal(h.handles.size, 0);
      assert.deepEqual(new Set(h.nodes.keys()), before);
      assert.equal(h.nodes.get('/photo.jpg').data.toString(), 'original');
    });
  }

  test('工作流导入空间探测失败可解释拒绝，不打开目标且释放已打开源FD', async () => {
    const h = storage();
    const BoundedFileCopyService = load('services/import/BoundedFileCopyService.ets', 'BoundedFileCopyService', {
      ...h, evaluateExternalImportStorageBudget: externalMath.evaluateExternalImportStorageBudget,
      statfs: { getFreeSizeSync: () => { throw new Error('injected statfs'); }, getTotalSizeSync: () => 64 * GiB }
    });
    const Assets = load('services/workflow/AssetSetRepositoryService.ets', 'AssetSetRepositoryService', {
      ...h, BoundedFileCopyService,
      WorkflowCatalogService: { isRawExtension: () => false, isAcceptedExtension: () => true },
      toUserFacingErrorMessage: (message) => message
    });
    h.put('/photo.jpg', 'original'); h.directory('/payload');
    const result = await Assets.importAsset(context, 'stack', 'set-001', '/payload', '/photo.jpg', 0, false);
    assert.equal(result.state, 'unreadable');
    assert.match(JSON.stringify(result.diagnostics), /injected statfs/);
    assert.equal(h.handles.size, 0);
    assert.equal(h.calls.filter(([kind, path, mode]) => kind === 'open' && path.startsWith('/payload/') && (mode & 4)).length, 0);
    assert.equal(h.nodes.get('/photo.jpg').data.toString(), 'original');
  });

  test('RAW未开始写入的并发请求也预约不同输出，清理仅接受活动句柄对应路径', () => {
    const h = storage();
    class RawError extends Error { constructor(code, message) { super(message); this.code = code; } }
    const dependencies = { ...h, ...rawCache, isManagedRawOutputDirectory, RawDevelopmentError: RawError,
      image: { PropertyKey: {} },
      Date: { now: () => 100 }, statfs: { getFreeSizeSync: () => 100 * GiB, getTotalSizeSync: () => 128 * GiB } };
    const Native = load('services/raw/NativeRawEngineService.ets', 'NativeRawEngineService', dependencies);
    const first = Native.createTemporaryOutputPath('/app/cache', 'same-key');
    const second = Native.createTemporaryOutputPath('/app/cache', 'same-key');
    assert.notEqual(first, second);
    h.put('/app/files/original.tif', 'original');
    Native.deleteTemporaryOutput('/app/files/original.tif');
    assert.equal(h.nodes.get('/app/files/original.tif').data.toString(), 'original');
    h.put(first, 'temporary'); Native.deleteTemporaryOutput(first);
    assert.equal(h.nodes.has(first), false);
    Native.deleteTemporaryOutput(second);
    assert.equal(Native.activeOutputPaths.length, 0);
    const Raw = load('services/raw/RawDevelopmentService.ets', 'RawDevelopmentService', dependencies);
    assert.notEqual(Raw.createOutputPath('/app/files', 'raw', 'TIFF'), Raw.createOutputPath('/app/files', 'raw', 'TIFF'));
    assert.notEqual(Raw.createPreviewOutputPath('/app/cache', 'key'), Raw.createPreviewOutputPath('/app/cache', 'key'));
  });

  test('RAW目录检查失败向启动/显影调用者传播，不分配活跃输出或触碰原始素材', () => {
    for (const operation of ['accessSync', 'listFileSync']) {
      const h = storage();
      h.directory('/app/cache/lumen-native-raw');
      h.put('/app/files/original.tif', 'original');
      const Native = load('services/raw/NativeRawEngineService.ets', 'NativeRawEngineService', {
        ...h, ...rawCache, isManagedRawOutputDirectory, RawDevelopmentError: class extends Error {},
        statfs: { getFreeSizeSync: () => 100 * GiB, getTotalSizeSync: () => 128 * GiB }
      });
      h.fileIo[operation] = () => { throw new Error(`injected ${operation}`); };
      assert.throws(() => Native.cleanupAbandonedOutputs('/app/cache'), new RegExp(`injected ${operation}`));
      assert.throws(() => Native.createTemporaryOutputPath('/app/cache', 'raw'), /无法创建 Native RAW 临时输出文件/);
      assert.equal(Native.activeOutputPaths.length, 0);
      assert.equal(h.calls.some(([kind]) => kind === 'unlink'), false);
      assert.equal(h.nodes.get('/app/files/original.tif').data.toString(), 'original');
    }
  });

  function runtimeHarness() {
    const disk = storage();
    const Runtime = load('services/workflow/WorkflowExecutionRuntimeService.ets', 'WorkflowExecutionRuntimeService', disk);
    const root = '/app/files/lumen-workflow-outputs';
    disk.directory(root);
    const envelope = { task: { workflowKind: 'stack' }, job: {
      jobId: 'job-001', attemptCount: 2, checkpoint: { engineStateJson: '' }
    } };
    return { ...disk, Runtime, root, envelope };
  }

  test('恢复只复用该作业的平铺attempt目录，坏checkpoint不触碰外部目录', () => {
    const h = runtimeHarness();
    const valid = { outputDirectory: `${h.root}/job-001-attempt-1`, algorithm: 'stack',
      width: 8, height: 6, detail: 'local-raster-v6-file-position' };
    h.envelope.job.checkpoint.engineStateJson = JSON.stringify(valid);
    assert.deepEqual(h.Runtime.restoreOrCreateState(context, h.envelope), valid);
    for (const path of [`${valid.outputDirectory}/../../lumen-assets`, `${valid.outputDirectory}/.`,
      `${valid.outputDirectory}/nested`, `${h.root}/other-job-attempt-1`, `${h.root}/job-001-attempt-0`]) {
      h.envelope.job.checkpoint.engineStateJson = JSON.stringify({ ...valid, outputDirectory: path });
      const state = h.Runtime.restoreOrCreateState(context, h.envelope);
      assert.equal(state.outputDirectory, `${h.root}/job-001-attempt-2`);
      assert.equal(h.calls.some(([operation, target]) => operation === 'mkdir' && target === path), false);
    }
  });

  test('取消清理二次验证所有权，不删除别的作业/原图；有效attempt正常清理', () => {
    const h = runtimeHarness();
    const owned = `${h.root}/job-001-attempt-1`;
    const other = `${h.root}/other-job-attempt-1`;
    h.directory(owned); h.directory(other); h.directory('/app/files/lumen-assets');
    h.put(`${owned}/partial.rgba`, 'partial'); h.put(`${other}/result.png`, 'other');
    h.put('/app/files/lumen-assets/original.jpg', 'original');
    for (const path of [other, `${owned}/../../lumen-assets`, '/app/files', '']) {
      h.Runtime.cleanupDirectory(context, 'job-001', path);
    }
    assert.equal(h.calls.filter(([operation]) => operation === 'unlink').length, 0);
    h.Runtime.cleanupDirectory(context, 'job-001', owned);
    assert.equal(h.nodes.has(owned), false);
    assert.equal(h.nodes.get(`${other}/result.png`).data.toString(), 'other');
    assert.equal(h.nodes.get('/app/files/lumen-assets/original.jpg').data.toString(), 'original');
  });

  function jobHarness() {
    const disk = storage();
    let resolveValidation;
    let rejectValidation;
    const validation = new Promise((resolve, reject) => { resolveValidation = resolve; rejectValidation = reject; });
    const contract = { contractId: 'stack-v1', contractVersion: 1, workflowKind: 'stack',
      stages: [{ stageId: 'prepare' }, { stageId: 'export' }] };
    const Job = load('services/workflow/WorkflowJobService.ets', 'WorkflowJobService', {
      ...disk, AssetSetRepositoryService: { revalidate: () => validation },
      WorkflowCatalogService: { getContract: () => contract },
      LUMEN_WORKFLOW_TASK_FILE_KIND: 'lumen-workflow-task',
      LUMEN_WORKFLOW_JOB_FILE_KIND: 'lumen-workflow-job', LUMEN_WORKFLOW_SCHEMA_VERSION: 1,
      toUserFacingErrorMessage: (message) => message
    });
    Job.ensureDirectories(context);
    const now = new Date().toISOString();
    const task = {
      kind: 'lumen-workflow-task', schemaVersion: 1, taskId: 'task-001', projectId: 'project',
      assetSetId: 'assetset-001', workflowKind: 'stack', contractId: 'stack-v1', contractVersion: 1,
      selectedAssetIds: [], referenceAssetId: '', parameters: {}, createdAt: now, updatedAt: now,
      diagnostics: [], executionPlan: { planVersion: 1, engineId: 'local', engineVersion: '1',
        algorithmVersion: '1', sourceAssetIds: [], referenceAssetId: '', parameters: {}, createdAt: now }
    };
    Job.writeTask(context, task);
    const job = Job.createJobRecord(task, now);
    Job.writeJob(context, job);
    return { ...disk, Job, job, resolveValidation, rejectValidation };
  }

  test('校验过程中取消不会被迟到成功覆盖，重复校验在I/O前拒绝', async () => {
    const h = jobHarness();
    const pending = h.Job.prepareJob(context, h.job.jobId);
    await assert.rejects(h.Job.prepareJob(context, h.job.jobId), /不能重新校验/);
    assert.equal(h.Job.requestCancel(context, h.job.jobId).status, 'cancelled');
    h.resolveValidation(undefined);
    assert.equal((await pending).job.status, 'cancelled');
    assert.equal(h.Job.loadJob(context, h.job.jobId).status, 'cancelled');
    assert.equal(h.handles.size, 0);
  });

  test('迟到校验异常仍保留取消，而正常校验异常持久化为可恢复失败', async () => {
    for (const cancelled of [false, true]) {
      const h = jobHarness();
      const pending = h.Job.prepareJob(context, h.job.jobId);
      if (cancelled) h.Job.requestCancel(context, h.job.jobId);
      h.rejectValidation(new Error('injected revalidate failure'));
      if (cancelled) assert.equal((await pending).job.status, 'cancelled');
      else await assert.rejects(pending, /injected/);
      const result = h.Job.loadJob(context, h.job.jobId);
      assert.equal(result.status, cancelled ? 'cancelled' : 'failed');
      if (!cancelled) assert.equal(result.failure.recoverable, true);
      assert.equal(h.handles.size, 0);
    }
  });
});
