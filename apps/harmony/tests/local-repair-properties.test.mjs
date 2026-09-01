import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import { repairRgba8888, unpremultiplyLocalRepairRgba8888 }
  from '../entry/src/main/ets/services/editor/LocalRepairMath.ts';
import { pixelAt, rgbaPattern } from './helpers/render-production-fixture.mjs';

const strokeAt = (x, y, extra = {}) => ({ mode: 'clone', points: [{ x, y }], radius: 1,
  hardness: 1, opacity: 1, sourceOffsetX: 0, sourceOffsetY: 0, ...extra });

function mirror(pixels, width, height) {
  const result = new Uint8Array(pixels.length);
  for (let y = 0; y < height; y++) for (let x = 0; x < width; x++) {
    result.set(pixels.subarray((y * width + x) * 4, (y * width + x + 1) * 4),
      (y * width + width - 1 - x) * 4);
  }
  return result;
}

describe('局部修复的独立数值性质与透明度边界', () => {
  test('仿射 RGB 色场的半像素克隆等于手算插值，不依赖生产采样器作 oracle', () => {
    const width = 9, height = 7, source = new Uint8Array(width * height * 4);
    for (let y = 0; y < height; y++) for (let x = 0; x < width; x++) {
      source.set([20 + 12 * x + 8 * y, 40 + 6 * x + 4 * y, 60 + 2 * x + 10 * y, 255],
        (y * width + x) * 4);
    }
    const result = repairRgba8888(source, width, height,
      strokeAt(6, 4, { sourceOffsetX: -3.5, sourceOffsetY: -1.5 }));
    assert.deepEqual(pixelAt(result.pixels, width, 6, 4), [70, 65, 90, 255]);
  });

  test('克隆重叠区域始终读取笔画前的原片，不把刚写出的像素继续传播', () => {
    const width = 12, height = 5, source = rgbaPattern(width, height);
    const snapshot = new Uint8Array(source);
    const result = repairRgba8888(source, width, height, strokeAt(3, 2, {
      points: [{ x: 3, y: 2 }, { x: 9, y: 2 }], sourceOffsetX: -1
    }));
    for (let x = 3; x <= 9; x++) {
      assert.deepEqual(pixelAt(result.pixels, width, x, 2), pixelAt(snapshot, width, x - 1, 2));
    }
    assert.deepEqual(source, snapshot);
  });

  test('零不透明度返回独立的逐字节副本，包括透明像素隐藏的颜色', () => {
    const source = rgbaPattern(11, 9);
    for (let offset = 3; offset < source.length; offset += 4) source[offset] = offset % 256;
    for (const mode of ['clone', 'heal']) {
      const result = repairRgba8888(source, 11, 9, strokeAt(5, 4, { mode, radius: 3, opacity: 0 }));
      assert.deepEqual(result.pixels, source);
      assert.notEqual(result.pixels.buffer, source.buffer);
      assert.equal(result.affectedPixelCount, 0);
      assert.equal(result.bounds, undefined);
    }
  });

  test('均匀色块的多尺度修复不制造纹理、亮度偏移或边缘透明度', () => {
    for (const color of [[0, 0, 0, 255], [89, 123, 177, 255], [255, 255, 255, 255]]) {
      const source = new Uint8Array(17 * 13 * 4);
      for (let offset = 0; offset < source.length; offset += 4) source.set(color, offset);
      const result = repairRgba8888(source, 17, 13, strokeAt(2, 2, {
        mode: 'heal', radius: 5, hardness: 0.3, sourceOffsetX: 2.5, sourceOffsetY: 1.5
      }));
      assert.deepEqual(result.pixels, source);
    }
  });

  test('水平镜像场景连同笔画和采样偏移镜像后，克隆与修复结果相应镜像', () => {
    const width = 21, height = 17, source = rgbaPattern(width, height);
    for (const mode of ['clone', 'heal']) {
      const stroke = strokeAt(13, 8, { mode, radius: 3.2, hardness: 0.4, opacity: 0.73,
        points: [{ x: 13, y: 8 }, { x: 16, y: 11 }], sourceOffsetX: -7.25, sourceOffsetY: -1.5 });
      const expected = mirror(repairRgba8888(source, width, height, stroke).pixels, width, height);
      const mirroredStroke = { ...stroke, sourceOffsetX: -stroke.sourceOffsetX,
        points: stroke.points.map(point => ({ x: width - 1 - point.x, y: point.y })) };
      const actual = repairRgba8888(mirror(source, width, height), width, height, mirroredStroke).pixels;
      for (let index = 0; index < actual.length; index++) {
        assert.ok(Math.abs(actual[index] - expected[index]) <= 1, `${mode}, byte ${index}`);
      }
    }
  });

  test('重复同一个笔画采样点不额外叠加整笔不透明度', () => {
    const source = rgbaPattern(15, 9);
    const once = strokeAt(10, 4, { radius: 2.5, opacity: 0.35, sourceOffsetX: -6 });
    const repeated = { ...once, points: Array.from({ length: 30 }, () => ({ x: 10, y: 4 })) };
    assert.deepEqual(repairRgba8888(source, 15, 9, once).pixels,
      repairRgba8888(source, 15, 9, repeated).pixels);
  });

  test('半像素克隆透明边缘时，不可见蓝色不能混入可见红色', () => {
    const source = rgbaPattern(7, 3);
    source.set([255, 0, 0, 255], (1 * 7) * 4);
    source.set([0, 0, 255, 0], (1 * 7 + 1) * 4);
    const result = repairRgba8888(source, 7, 3, strokeAt(5, 1, { sourceOffsetX: -4.5 }));
    // 半个不透明红像素与半个透明像素的覆盖率为 1/2；直通 RGB 仍然是纯红。
    assert.deepEqual(pixelAt(result.pixels, 7, 5, 1), [255, 0, 0, 128]);
  });

  test('半透明笔刷把不透明红色克隆到透明目标时，目标隐藏绿色不得渗入', () => {
    const source = rgbaPattern(7, 3);
    source.set([255, 0, 0, 255], (1 * 7) * 4);
    source.set([0, 255, 0, 0], (1 * 7 + 5) * 4);
    const result = repairRgba8888(source, 7, 3, strokeAt(5, 1, {
      sourceOffsetX: -5, opacity: 0.5
    }));
    // 笔刷覆盖在 8 位蒙版中量化为 128/255；隐藏 RGB 不参与可见颜色混合。
    assert.deepEqual(pixelAt(result.pixels, 7, 5, 1), [255, 0, 0, 128]);
  });

  test('双线性四角按覆盖率加权且只在写出时量化，不平均透明隐藏色', () => {
    const source = rgbaPattern(8, 5);
    source.set([255, 0, 0, 255], 0);
    source.set([0, 255, 0, 128], 4);
    source.set([0, 0, 255, 64], 8 * 4);
    source.set([91, 73, 52, 0], 9 * 4);
    const result = repairRgba8888(source, 8, 5,
      strokeAt(5, 3, { sourceOffsetX: -4.5, sourceOffsetY: -2.5 }));
    // 四角等权：Alpha=(255+128+64)/4=111.75；RGB 分别为 255×各自 Alpha/447。
    assert.deepEqual(pixelAt(result.pixels, 8, 5, 3), [145, 73, 37, 112]);
  });

  test('不同 Alpha 的半强度克隆按预乘贡献混合，Alpha 保留替换语义', () => {
    const source = rgbaPattern(7, 3);
    source.set([255, 0, 0, 64], 7 * 4);
    source.set([0, 0, 255, 128], 12 * 4);
    const result = repairRgba8888(source, 7, 3, strokeAt(5, 1, { sourceOffsetX: -5, opacity: 0.5 }));
    assert.deepEqual(pixelAt(result.pixels, 7, 5, 1), [85, 0, 170, 96]);
  });

  test('全透明来源只改变克隆覆盖率，不引入隐藏颜色；量化为零时输出透明黑', () => {
    for (const [sourceColor, opacity, expected] of [
      [[255, 19, 37, 0], 0.5, [0, 255, 0, 127]],
      [[255, 19, 37, 0], 1, [0, 0, 0, 0]],
      [[255, 0, 0, 1], 1 / 255, [0, 0, 0, 0]]
    ]) {
      const source = rgbaPattern(7, 3);
      source.set(sourceColor, 7 * 4);
      source.set(sourceColor[3] === 1 ? [0, 255, 0, 0] : [0, 255, 0, 255], 12 * 4);
      const result = repairRgba8888(source, 7, 3, strokeAt(5, 1, { sourceOffsetX: -5, opacity }));
      assert.deepEqual(pixelAt(result.pixels, 7, 5, 1), expected);
    }
  });

  test('修复的可见像素不依赖透明邻域隐藏 RGB，且保持每个目标原有 Alpha', () => {
    const width = 21, height = 17, source = rgbaPattern(width, height);
    for (let y = 0; y < height; y++) for (let x = 0; x < width; x++) {
      if ((x + y) % 3 === 0) source[(y * width + x) * 4 + 3] = 0;
      else if ((x + y) % 5 === 0) source[(y * width + x) * 4 + 3] = 128;
    }
    const alternative = new Uint8Array(source);
    for (let offset = 0; offset < alternative.length; offset += 4) {
      if (alternative[offset + 3] === 0) alternative.set([255, 13, 197], offset);
    }
    const stroke = strokeAt(14, 8, { mode: 'heal', radius: 3, sourceOffsetX: -9 });
    const result = repairRgba8888(source, width, height, stroke).pixels;
    const other = repairRgba8888(alternative, width, height, stroke).pixels;
    for (let offset = 0; offset < result.length; offset += 4) {
      assert.equal(result[offset + 3], source[offset + 3]);
      if (source[offset + 3] > 0) assert.deepEqual(result.subarray(offset, offset + 4), other.subarray(offset, offset + 4));
    }
  });

  test('全透明图层的修复不制造可见色或虚报已修改区域', () => {
    const source = new Uint8Array(7 * 5 * 4);
    for (let offset = 0; offset < source.length; offset += 4) source.set([25, 90, 180, 0], offset);
    const result = repairRgba8888(source, 7, 5, strokeAt(4, 2, { mode: 'heal', sourceOffsetX: -2 }));
    assert.deepEqual(result.pixels, source);
    assert.notEqual(result.pixels.buffer, source.buffer);
    assert.equal(result.affectedPixelCount, 0);
    assert.equal(result.bounds, undefined);
  });

  test('解码副本反预乘处理低 Alpha 舍入和透明零值，不改不透明像素', () => {
    const pixels = new Uint8Array([128, 64, 0, 128, 1, 2, 3, 3, 99, 77, 55, 0, 14, 192, 251, 255]);
    const originalBuffer = pixels.buffer;
    unpremultiplyLocalRepairRgba8888(pixels);
    assert.equal(pixels.buffer, originalBuffer, '独占缓冲原地转换，不再分配整图副本');
    assert.deepEqual(pixels, new Uint8Array([255, 128, 0, 128, 85, 170, 255, 3, 0, 0, 0, 0, 14, 192, 251, 255]));
    assert.throws(() => unpremultiplyLocalRepairRgba8888(new Uint8Array(3)), /byte length/);
  });

  test('所有合法 8 位预乘分量经反预乘再量化均回到原储存值', () => {
    for (let alpha = 1; alpha <= 255; alpha++) {
      const pixels = new Uint8Array((alpha + 1) * 4);
      for (let channel = 0; channel <= alpha; channel++) pixels.set([channel, channel, channel, alpha], channel * 4);
      unpremultiplyLocalRepairRgba8888(pixels);
      for (let channel = 0; channel <= alpha; channel++) {
        assert.equal(Math.round(pixels[channel * 4] * alpha / 255), channel);
        assert.equal(pixels[channel * 4 + 3], alpha);
      }
    }
  });
});
