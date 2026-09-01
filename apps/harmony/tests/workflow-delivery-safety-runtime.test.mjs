import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { describe, test } from 'node:test';
import * as png from '../entry/src/main/ets/services/workflow/WorkflowArtifactDeliveryMath.ts';
import * as sequence from '../entry/src/main/ets/services/workflow/TimelapseSequenceDeliveryMath.ts';
import * as video from '../entry/src/main/ets/services/workflow/TimelapseVideoDeliveryMath.ts';

function production(relative, name, dependencies = {}) {
  const source = readFileSync(new URL(`../entry/src/main/ets/${relative}`, import.meta.url), 'utf8');
  const body = source.replace(/^import[\s\S]*?;\n/gm, '')
    .replace(/^export\s*\{[\s\S]*?\}\s*from\s*'[^']+';\n/gm, '').replace(/export /g, '');
  return new Function(...Object.keys(dependencies), `${stripTypeScriptTypes(body)}\nreturn ${name};`)(...Object.values(dependencies));
}
const SequenceError = production('models/TimelapseSequenceDeliveryContracts.ets', 'TimelapseSequenceDeliveryError');
const VideoError = production('models/TimelapseVideoDeliveryContracts.ets', 'TimelapseVideoDeliveryError');
const pngBytes = Uint8Array.from(Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScLttAAAAABJRU5ErkJggg==', 'base64'));
const pfmBytes = new Uint8Array([...new TextEncoder().encode('PF\n1 1\n-1.0\n'), ...new Uint8Array(12)]);
const mp4Bytes = Uint8Array.from([0, 0, 0, 24, 102, 116, 121, 112, 105, 115, 111, 109, ...new Uint8Array(12)]);
const protectedBytes = Uint8Array.from([9, 8, 7, 6, 5, 4]);

/** 只注入文件与选择器边界；执行完整生产服务，不读写用户文件。FD 绑定节点而非可变化的 URI。 */
function memoryBoundary(initial, destinations, faults = {}) {
  const files = new Map(Object.entries(initial).map(([uri, bytes]) => [uri, { bytes: bytes.slice() }]));
  const descriptors = new Map();
  const changes = [];
  let next = 1;
  let afterPicker = false;
  let copiedNode;
  const lookup = descriptor => {
    const value = descriptors.get(typeof descriptor === 'number' ? descriptor : descriptor.fd);
    assert.ok(value, 'must not use a closed descriptor');
    return value;
  };
  const fileIo = {
    OpenMode: { READ_ONLY: 0, READ_WRITE: 2, TRUNC: 512 }, WhenceType: { SEEK_SET: 0 },
    accessSync: uri => files.has(uri),
    openSync(uri, flags) {
      if (afterPicker && faults.sourceUnavailable && uri === '/source') throw Object.assign(new Error('source unavailable'), { code: 2 });
      const node = files.get(uri);
      if (!node) throw Object.assign(new Error('not found'), { code: 2 });
      if (flags & 512) { changes.push(['open-truncate', uri]); node.bytes = new Uint8Array(); }
      const descriptor = { fd: next++ };
      descriptors.set(descriptor.fd, { node, uri, position: 0 });
      return descriptor;
    },
    closeSync(descriptor) { descriptors.delete(typeof descriptor === 'number' ? descriptor : descriptor.fd); },
    statSync(descriptor) { return { size: typeof descriptor === 'string' ? files.get(descriptor).bytes.length : lookup(descriptor).node.bytes.length }; },
    readSync(descriptor, buffer, options = {}) {
      const entry = lookup(descriptor);
      const start = options.offset ?? entry.position;
      const count = Math.max(0, Math.min(options.length ?? buffer.byteLength, entry.node.bytes.length - start));
      new Uint8Array(buffer).set(entry.node.bytes.subarray(start, start + count));
      entry.position = start + count;
      return count;
    },
    lseek(descriptor, offset) { lookup(descriptor).position = offset; },
    truncateSync(descriptor, length) {
      const entry = lookup(descriptor); changes.push(['truncate', entry.uri]);
      entry.node.bytes = entry.node.bytes.slice(0, length);
    },
    fsyncSync(descriptor) { lookup(descriptor); },
    unlinkSync(uri) { changes.push(['unlink', uri]); files.delete(uri); },
    async copyFile(source, destination) {
      const from = lookup(source), to = lookup(destination);
      changes.push(['copy', to.uri]); copiedNode = to.node;
      to.node.bytes = from.node.bytes.slice();
      if (faults.replacePathDuringCopy) files.set(to.uri, { bytes: protectedBytes.slice() });
      if (faults.copyFails) {
        to.node.bytes = to.node.bytes.slice(0, 3);
        throw Object.assign(new Error('disk full'), { code: 28 });
      }
    }
  };
  const picker = { DocumentSaveOptions: class {}, DocumentViewPicker: class {
    async save() { afterPicker = true; return destinations.slice(); }
  } };
  const dependencies = { fileIo, picker, ...png, ...sequence, ...video,
    TimelapseSequenceDeliveryError: SequenceError, TimelapseVideoDeliveryError: VideoError };
  return {
    files, changes, descriptors, copiedNode: () => copiedNode,
    artifact: production('services/workflow/WorkflowArtifactDeliveryService.ets', 'WorkflowArtifactDeliveryService', dependencies),
    sequence: production('services/workflow/TimelapseSequenceDeliveryService.ets', 'TimelapseSequenceDeliveryService', dependencies),
    video: production('services/workflow/TimelapseVideoDeliveryService.ets', 'TimelapseVideoDeliveryService', dependencies)
  };
}

function job(sources = ['/source']) {
  return { jobId: 'delivery-safety', workflowKind: 'timelapse', status: 'succeeded', outputs: sources.map((uri, index) => ({
    artifactId: String(index), role: `timelapse-frame-${index + 1}`, uri, mimeType: 'image/png', sizeBytes: pngBytes.length
  })) };
}
const formats = [
  { name: 'PNG', bytes: pngBytes, save: env => env.artifact.pickAndSavePng({}, '/source', 'result.png', pngBytes.length) },
  { name: 'PFM', bytes: pfmBytes, save: env => env.artifact.pickAndSavePfm({}, '/source', 'result.pfm') },
  { name: 'MP4', bytes: mp4Bytes, save: env => env.video.pickAndSave({}, '/source', 'result.mp4') },
  { name: 'PNG 序列', bytes: pngBytes, save: env => env.sequence.pickAndSave({}, job(), 'sequence') }
];

describe('工作流真实保存服务的目标所有权与失败清理', () => {
  for (const format of formats) {
    test(`${format.name}：源文件在选择期间失效，既有目标不被截断或删除`, async () => {
      const env = memoryBoundary({ '/source': format.bytes, '/target': protectedBytes }, ['/target'], { sourceUnavailable: true });
      const result = await format.save(env);
      assert.equal(result.status, '失败');
      assert.deepEqual(env.files.get('/target').bytes, protectedBytes);
      assert.deepEqual(env.changes, []);
      assert.equal(env.descriptors.size, 0);
    });
    test(`${format.name}：非空目标明确拒绝覆盖；空目标仍可正常复制并验证`, async () => {
      const blocked = memoryBoundary({ '/source': format.bytes, '/target': protectedBytes }, ['/target']);
      const result = await format.save(blocked);
      assert.equal(result.status, '失败');
      assert.match(format.name === 'PNG 序列' ? result.items[0].message : result.message, /已有内容/);
      assert.deepEqual(blocked.files.get('/target').bytes, protectedBytes);
      assert.deepEqual(blocked.changes, []);
      assert.equal(blocked.descriptors.size, 0);
      const allowed = memoryBoundary({ '/source': format.bytes, '/target': new Uint8Array() }, ['/target']);
      assert.equal((await format.save(allowed)).status, '完成');
      assert.deepEqual(allowed.files.get('/target').bytes, format.bytes);
      assert.equal(allowed.descriptors.size, 0);
    });
    test(`${format.name}：只清空本次写出的半成品，URI 中途替换不能波及另一文件`, async () => {
      const env = memoryBoundary({ '/source': format.bytes, '/target': new Uint8Array() }, ['/target'],
        { copyFails: true, replacePathDuringCopy: true });
      const result = await format.save(env);
      assert.equal(result.status, '失败');
      assert.equal(env.copiedNode().bytes.length, 0);
      assert.deepEqual(env.files.get('/target').bytes, protectedBytes);
      assert.ok(env.changes.some(([action]) => action === 'truncate'));
      assert.ok(env.changes.every(([action]) => action !== 'unlink' && action !== 'open-truncate'));
      assert.equal(env.descriptors.size, 0);
    });
  }

  test('批量目标数量/去重/来源冲突失败前未取得写入所有权，全部目标原样保留', async () => {
    for (const destinations of [['/target', '/extra'], ['/target', '/target'], ['/source']]) {
      const env = memoryBoundary({ '/source': pngBytes, '/target': protectedBytes, '/extra': protectedBytes }, destinations);
      const result = await env.sequence.pickAndSave({}, job(), 'sequence');
      assert.equal(result.status, '失败');
      assert.deepEqual(env.files.get('/target').bytes, protectedBytes);
      assert.deepEqual(env.files.get('/extra').bytes, protectedBytes);
      assert.deepEqual(env.files.get('/source').bytes, pngBytes);
      assert.deepEqual(env.changes, []);
      assert.equal(env.descriptors.size, 0);
    }
    // 数量相同才会到去重校验，不用数量错误冒充重复目标场景。
    const duplicate = memoryBoundary({ '/source': pngBytes, '/source2': pngBytes, '/target': protectedBytes }, ['/target', '/target']);
    const result = await duplicate.sequence.pickAndSave({}, job(['/source', '/source2']), 'sequence');
    assert.equal(result.errorCode, 'DUPLICATE_DESTINATION');
    assert.deepEqual(duplicate.changes, []);
  });

  test('序列部分失败保留已验证成片，不把保护的旧文件谎报为已清理', async () => {
    const env = memoryBoundary({ '/source': pngBytes, '/source2': pngBytes, '/target': new Uint8Array(), '/old': protectedBytes }, ['/target', '/old']);
    const result = await env.sequence.pickAndSave({}, job(['/source', '/source2']), 'sequence');
    assert.equal(result.status, '部分失败');
    assert.equal(result.savedFrames, 1);
    assert.equal(result.cleanedFrames, 0);
    assert.equal(result.items[1].status, '未写入');
    assert.equal(result.items[1].cleanupStatus, '未改动');
    assert.deepEqual(env.files.get('/old').bytes, protectedBytes);
    assert.deepEqual(env.files.get('/target').bytes, pngBytes);
  });
});
