import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import {
  assertPixelBufferByteLength,
  createRgba16SrgbDescriptor,
  createRgba8SrgbDescriptor,
  validatePixelBufferDescriptor
} from '../entry/src/main/ets/services/render/PixelBufferDescriptor.ts';
import { encodeTiff16PixelChunk } from '../entry/src/main/ets/services/render/Tiff16PixelMath.ts';

describe('高位深像素缓冲契约', () => {
  test('RGBA8 的容器扩展与真实 UINT16 样本写入具有不同且可审计的有效位深', () => {
    const eight = createRgba8SrgbDescriptor(1, 1);
    const expanded = encodeTiff16PixelChunk(Uint8Array.from([1, 128, 255, 64]), eight, 0, 1, true);
    const expandedView = new DataView(expanded);
    assert.deepEqual([0, 1, 2, 3].map(index => expandedView.getUint16(index * 2, true)),
      [257, 32896, 65535, 16448]);
    assert.equal(eight.effectiveBitsPerChannel, 8);

    const sixteen = createRgba16SrgbDescriptor(1, 1, 'STRAIGHT', 14);
    const preserved = encodeTiff16PixelChunk(Uint16Array.from([1, 32769, 65534, 12345]), sixteen, 0, 1, true);
    const preservedView = new DataView(preserved);
    assert.deepEqual([0, 1, 2, 3].map(index => preservedView.getUint16(index * 2, true)),
      [1, 32769, 65534, 12345]);
    assert.equal(sixteen.effectiveBitsPerChannel, 14);
  });

  test('行跨度参与寻址，padding 不得被误读成下行第一个像素', () => {
    const descriptor = { ...createRgba16SrgbDescriptor(1, 2), rowStrideBytes: 12 };
    const source = Uint16Array.from([
      10, 20, 30, 40, 999, 999,
      50, 60, 70, 80, 888, 888
    ]);
    const encoded = encodeTiff16PixelChunk(source, descriptor, 0, 2, false);
    const view = new DataView(encoded);
    assert.deepEqual([0, 1, 2, 3, 4, 5].map(index => view.getUint16(index * 2, true)),
      [10, 20, 30, 50, 60, 70]);
  });

  test('存储、transfer、有效位深、stride 与实际字节数不一致时失败关闭', () => {
    const descriptor = createRgba16SrgbDescriptor(2, 1);
    assert.deepEqual(validatePixelBufferDescriptor(descriptor), {
      bytesPerComponent: 2, minimumRowBytes: 16, requiredByteLength: 16
    });
    assert.throws(() => validatePixelBufferDescriptor({ ...descriptor, effectiveBitsPerChannel: 17 }), /有效位深/);
    assert.throws(() => validatePixelBufferDescriptor({ ...descriptor, rowStrideBytes: 15 }), /行跨度/);
    assert.throws(() => assertPixelBufferByteLength(descriptor, 8), /像素缓冲不足/);
    assert.throws(() => encodeTiff16PixelChunk(new Uint8Array(16), descriptor, 0, 2, true), /数组类型/);
    assert.throws(() => encodeTiff16PixelChunk(new Uint16Array(8), descriptor, 1, 2, true), /范围越界/);
    assert.throws(() => encodeTiff16PixelChunk(new Uint16Array(8),
      { ...descriptor, storage: 'FLOAT16' }, 0, 2, true), /只接受 UINT8 或 UINT16/);
  });
});
