import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import * as landscapeEffectMath from '../../entry/src/main/ets/services/render/LandscapeEffectMath.ts';
import { copyDocumentColorPipeline } from '../../entry/src/main/ets/models/DocumentColorPipeline.ts';
import { copyLayerMaskGradientEdit } from '../../entry/src/main/ets/models/LayerMaskGradientEditMath.ts';

// 只替换鸿蒙平台边界；测试实际执行生产服务及其数学依赖，不维护算法副本。
export function loadRenderProduction(path, name, dependencies = {}) {
  const source = readFileSync(new URL(`../../entry/src/main/ets/${path}`, import.meta.url), 'utf8');
  const body = source.replace(/^import[\s\S]*?;\n/gm, '')
    .replace(/^export \{[\s\S]*?\} from .*;\n/gm, '').replace(/export /g, '')
    // Node 不识别 ArkTS 的线程注解；只移除声明，工作函数体保持原样执行。
    .replace(/^@Concurrent\s*\n/gm, '');
  const runtimeDependencies = {
    ...landscapeEffectMath, copyDocumentColorPipeline, copyLayerMaskGradientEdit, ...dependencies
  };
  return new Function(...Object.keys(runtimeDependencies), `${stripTypeScriptTypes(body)}; return ${name};`)
    (...Object.values(runtimeDependencies));
}

export function deferred() {
  let resolve, reject;
  const promise = new Promise((resolvePromise, rejectPromise) => {
    resolve = resolvePromise;
    reject = rejectPromise;
  });
  return { promise, resolve, reject };
}

export function rgbaPattern(width, height) {
  const pixels = new Uint8Array(width * height * 4);
  for (let y = 0; y < height; y++) for (let x = 0; x < width; x++) {
    pixels.set([(31 * x + 7 * y) % 256, (13 * x + 19 * y) % 256,
      (5 * x + 23 * y) % 256, 255], (y * width + x) * 4);
  }
  return pixels;
}

export function pixelAt(pixels, width, x, y) {
  const offset = (y * width + x) * 4;
  return Array.from(pixels.subarray(offset, offset + 4));
}
