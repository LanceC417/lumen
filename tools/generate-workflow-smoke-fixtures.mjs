#!/usr/bin/env node
import { createHash } from 'node:crypto';
import { mkdir, writeFile, utimes } from 'node:fs/promises';
import { basename, join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { deflateSync } from 'node:zlib';

const WIDTH = 320;
const HEIGHT = 240;
const SEED = 0x4c554d45;
const BASE_TIME_MS = Date.parse('2026-08-31T00:00:00.000Z');
const LIMITATION = '确定性数学像素夹具，不是真实摄影样片；仅验证选材、处理、诊断、交付等功能链路，不能证明画质、色彩、性能、真机兼容或发布就绪。';

/** Exclusively creates a new directory. Existing files/directories are never overwritten. */
export async function generateWorkflowSmokeFixtures(outputDirectory) {
  const directory = resolve(outputDirectory);
  await mkdir(directory);
  const groups = createGroups();
  const inventory = [];
  for (let groupIndex = 0; groupIndex < groups.length; groupIndex += 1) {
    const group = groups[groupIndex];
    await mkdir(join(directory, group.directory));
    const files = [];
    for (let frameIndex = 0; frameIndex < group.frames.length; frameIndex += 1) {
      const frame = group.frames[frameIndex];
      const bytes = encodePng(frame.pixels, WIDTH, HEIGHT);
      const relativePath = `${group.directory}/${frame.name}`;
      const target = join(directory, relativePath);
      await writeFile(target, bytes, { flag: 'wx' });
      // No fabricated EXIF. Stable file times make fallback sequence ordering reproducible.
      const timestamp = new Date(BASE_TIME_MS + groupIndex * 3_600_000 + frameIndex * 1000);
      await utimes(target, timestamp, timestamp);
      files.push({
        path: relativePath,
        width: WIDTH,
        height: HEIGHT,
        sha256: createHash('sha256').update(bytes).digest('hex'),
        byteLength: bytes.length,
        description: frame.description
      });
    }
    inventory.push({
      workflow: group.workflow,
      directory: group.directory,
      selection: `只选择 ${group.directory}/ 下全部 ${files.length} 张 PNG，不混选其他组`,
      recommendedParameters: group.parameters,
      observableChecks: group.checks,
      files
    });
  }
  const manifest = {
    kind: 'lumen-workflow-synthetic-smoke-fixtures',
    schemaVersion: 1,
    generatorVersion: 1,
    seed: SEED,
    synthetic: true,
    releaseEvidence: false,
    qualityEvidence: false,
    encoding: 'PNG RGBA8, sRGB chunk, opaque alpha; no EXIF',
    limitation: LIMITATION,
    groups: inventory
  };
  await writeFile(join(directory, 'manifest.json'), `${JSON.stringify(manifest, null, 2)}\n`, { flag: 'wx' });
  await writeFile(join(directory, 'README.md'), fixtureReadme(inventory), { flag: 'wx' });
  return manifest;
}

function createGroups() {
  const base = texture(WIDTH, HEIGHT);
  const blurred = boxBlur(base, WIDTH, HEIGHT, 5);
  const panorama = texture(576, HEIGHT);
  return [
    {
      workflow: 'hdr', directory: '01-hdr',
      parameters: '自然曝光融合；先保持自动对齐，参考帧选 hdr-02-ev0.png。PNG 无 EXIF，曝光检查提示仅供复核。',
      checks: '三张曝光不同；处理有阶段进度，产生结果和鬼影诊断图；来源帧与保存入口可用。',
      frames: [-1, 0, 1].map((ev, index) => ({
        name: `hdr-${pad(index + 1)}-ev${ev > 0 ? '+' : ''}${ev}.png`,
        pixels: exposure(base, 2 ** ev), description: `同一数学纹理，在线性 sRGB 中乘以 2^${ev} 后编码；不是相机曝光标定`
      }))
    },
    {
      workflow: 'focus-stack', directory: '02-focus-stack',
      parameters: '选择全部两张；自动对齐；保留两帧，默认过渡平滑度。',
      checks: '一张上半区清晰，另一张下半区清晰；结果与焦点来源图均应非空，支持来源帧接管。',
      frames: [0, 1].map((focusedHalf, index) => ({
        name: `focus-${pad(index + 1)}-${focusedHalf === 0 ? 'upper-sharp' : 'lower-sharp'}.png`,
        pixels: focusFrame(base, blurred, focusedHalf),
        description: `${focusedHalf === 0 ? '上' : '下'}半区保留纹理，另一半区做 5px 盒式模糊；四角锚点固定`
      }))
    },
    {
      workflow: 'stack', directory: '03-stack',
      parameters: '选择全部五张；依次重算验证降噪、长曝光、去人、光轨四种目标；参考帧固定第一张。',
      checks: '背景纹理一致，逐帧噪声和橙色移动点不同；结果、时序候选及配方重算可用。',
      frames: Array.from({ length: 5 }, (_, index) => ({
        name: `stack-${pad(index + 1)}-noise-moving-point.png`,
        pixels: movingNoisyFrame(base, index), description: `固定种子噪声帧 ${index + 1}；移动圆点位于 x=${48 + index * 48}`
      }))
    },
    {
      workflow: 'panorama', directory: '04-panorama',
      parameters: '按文件名从左到右选全部三张；自动投影、自动对齐、裁切有效区域。低置信时可补控制点。',
      checks: '同一 576×240 纹理的横向窗口，相邻重叠 192px（60%）；拼接结果宽于单帧，接缝图非空。',
      frames: [0, 128, 256].map((originX, index) => ({
        name: `pano-${pad(index + 1)}-x${originX}.png`,
        pixels: crop(panorama, 576, originX, WIDTH, HEIGHT),
        description: `从同一数学纹理裁出 x=${originX}..${originX + WIDTH - 1}，未添加各帧独立锚点`
      }))
    },
    {
      workflow: 'milky-way-star-reduction', directory: '05-milky-way',
      parameters: '选择全部四张；素材角色保持“天空与地景”；默认缩星。星点配准被拒绝时记录原因，不视为摄影质量失败。',
      checks: '上方星点有小幅位移，下方纹理固定；天空/地景堆栈、边界图、缩星结果和时序候选链路可检查。',
      frames: Array.from({ length: 4 }, (_, index) => ({
        name: `galaxy-${pad(index + 1)}-sky-ground.png`,
        pixels: galaxyFrame(base, index), description: `数学星点天空横移 ${index}px，地景不动；第4帧含一条短暂亮线`
      }))
    },
    {
      workflow: 'timelapse', directory: '06-timelapse',
      parameters: '选择全部12张；首轮选择 PNG 图像序列，坏帧策略“保留并记录”；之后重算 MP4 验证设备编码。',
      checks: '文件名顺序为01–12，交替亮度和移动点；检查序列数量、亮度趋势、坏帧列表和导出。12帧@25fps仅0.48秒。',
      frames: Array.from({ length: 12 }, (_, index) => ({
        name: `time-${pad(index + 1)}-flicker.png`,
        pixels: timelapseFrame(base, index), description: `稳定背景；线性曝光增益 ${index % 2 === 0 ? 0.82 : 1.18}；有缓慢移动点`
      }))
    }
  ];
}

function texture(width, height) {
  const pixels = new Uint8Array(width * height * 4);
  for (let y = 0; y < height; y += 1) {
    for (let x = 0; x < width; x += 1) {
      const cellX = Math.floor(x / 24);
      const cellY = Math.floor(y / 24);
      const cell = hash(cellX, cellY, SEED);
      const grid = x % 24 < 2 || y % 24 < 2 ? 32 : 0;
      const shape = (cell % 3 === 0 && x % 24 > 6 && x % 24 < 16 && y % 24 > 5 && y % 24 < 17) ? 68 : 0;
      const wave = 24 * Math.sin(x / 13 + y / 31) + 15 * Math.cos(x / 43 - y / 17);
      const value = 75 + (cell % 80) + wave + shape - grid;
      setPixel(pixels, width, x, y, [value, value * 0.88 + 10, value * 0.72 + 25]);
    }
  }
  return pixels;
}

function focusFrame(base, blurred, focusedHalf) {
  const frame = base.slice();
  for (let y = 0; y < HEIGHT; y += 1) {
    for (let x = 0; x < WIDTH; x += 1) {
      const half = y < HEIGHT / 2 ? 0 : 1;
      const fixedAnchor = (x < 28 || x >= WIDTH - 28) && (y < 28 || y >= HEIGHT - 28);
      if (half !== focusedHalf && !fixedAnchor) {
        const index = (y * WIDTH + x) * 4;
        frame.set(blurred.subarray(index, index + 4), index);
      }
    }
  }
  return frame;
}

function movingNoisyFrame(base, frameIndex) {
  const pixels = base.slice();
  for (let y = 0; y < HEIGHT; y += 1) {
    for (let x = 0; x < WIDTH; x += 1) {
      const noise = (hash(x, y, SEED + frameIndex * 101) % 25) - 12;
      const offset = (y * WIDTH + x) * 4;
      for (let channel = 0; channel < 3; channel += 1) pixels[offset + channel] = byte(pixels[offset + channel] + noise);
    }
  }
  circle(pixels, WIDTH, HEIGHT, 48 + frameIndex * 48, 150, 9, [240, 175, 70]);
  return pixels;
}

function galaxyFrame(base, frameIndex) {
  const pixels = base.slice();
  for (let y = 0; y < 160; y += 1) {
    for (let x = 0; x < WIDTH; x += 1) {
      const cloud = 10 * Math.exp(-(((x - 145 - y * 0.28) / 55) ** 2));
      const noise = hash(x, y, SEED + frameIndex) % 4;
      setPixel(pixels, WIDTH, x, y, [16 + cloud + noise, 20 + cloud + noise, 29 + cloud + noise]);
    }
  }
  for (let star = 0; star < 42; star += 1) {
    const x = 15 + hash(star, 7, SEED) % 285 + frameIndex;
    const y = 12 + hash(star, 9, SEED) % 132;
    const brightness = 150 + hash(star, 11, SEED) % 100;
    circle(pixels, WIDTH, HEIGHT, x, y, star % 5 === 0 ? 2 : 1, [brightness, brightness, byte(brightness + 8)]);
  }
  if (frameIndex === 3) {
    for (let step = 0; step < 30; step += 1) setPixel(pixels, WIDTH, 80 + step, 80 + Math.floor(step / 4), [210, 210, 215]);
  }
  return pixels;
}

function timelapseFrame(base, index) {
  const frame = exposure(base, index % 2 === 0 ? 0.82 : 1.18);
  circle(frame, WIDTH, HEIGHT, 45 + index * 20, 170, 6, [235, 172, 65]);
  return frame;
}

function exposure(source, gain) {
  const pixels = source.slice();
  for (let index = 0; index < pixels.length; index += 4) {
    for (let channel = 0; channel < 3; channel += 1) {
      const encoded = source[index + channel] / 255;
      const linear = encoded <= 0.04045 ? encoded / 12.92 : ((encoded + 0.055) / 1.055) ** 2.4;
      const adjusted = Math.min(1, linear * gain);
      pixels[index + channel] = byte(255 * (adjusted <= 0.0031308 ? adjusted * 12.92 : 1.055 * adjusted ** (1 / 2.4) - 0.055));
    }
  }
  return pixels;
}

function boxBlur(source, width, height, radius) {
  const output = source.slice();
  for (let y = 0; y < height; y += 1) {
    for (let x = 0; x < width; x += 1) {
      const sums = [0, 0, 0];
      let count = 0;
      for (let dy = -radius; dy <= radius; dy += 1) {
        for (let dx = -radius; dx <= radius; dx += 1) {
          const sx = Math.max(0, Math.min(width - 1, x + dx));
          const sy = Math.max(0, Math.min(height - 1, y + dy));
          const offset = (sy * width + sx) * 4;
          for (let channel = 0; channel < 3; channel += 1) sums[channel] += source[offset + channel];
          count += 1;
        }
      }
      setPixel(output, width, x, y, sums.map((sum) => sum / count));
    }
  }
  return output;
}

function crop(source, sourceWidth, originX, width, height) {
  const result = new Uint8Array(width * height * 4);
  for (let y = 0; y < height; y += 1) {
    const start = (y * sourceWidth + originX) * 4;
    result.set(source.subarray(start, start + width * 4), y * width * 4);
  }
  return result;
}

function circle(pixels, width, height, cx, cy, radius, color) {
  for (let y = Math.max(0, cy - radius); y <= Math.min(height - 1, cy + radius); y += 1) {
    for (let x = Math.max(0, cx - radius); x <= Math.min(width - 1, cx + radius); x += 1) {
      if ((x - cx) ** 2 + (y - cy) ** 2 <= radius ** 2) setPixel(pixels, width, x, y, color);
    }
  }
}

function setPixel(pixels, width, x, y, color) {
  const offset = (y * width + x) * 4;
  pixels[offset] = byte(color[0]);
  pixels[offset + 1] = byte(color[1]);
  pixels[offset + 2] = byte(color[2]);
  pixels[offset + 3] = 255;
}

function hash(x, y, seed) {
  let value = (Math.imul(x + 1, 374761393) ^ Math.imul(y + 1, 668265263) ^ seed) >>> 0;
  value = Math.imul(value ^ (value >>> 13), 1274126177) >>> 0;
  return (value ^ (value >>> 16)) >>> 0;
}

function byte(value) { return Math.max(0, Math.min(255, Math.round(value))); }
function pad(value) { return String(value).padStart(2, '0'); }

function encodePng(pixels, width, height) {
  const header = Buffer.alloc(13);
  header.writeUInt32BE(width, 0);
  header.writeUInt32BE(height, 4);
  header[8] = 8;
  header[9] = 6;
  const rows = Buffer.alloc(height * (width * 4 + 1));
  for (let y = 0; y < height; y += 1) {
    rows.set(pixels.subarray(y * width * 4, (y + 1) * width * 4), y * (width * 4 + 1) + 1);
  }
  return Buffer.concat([
    Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]),
    chunk('IHDR', header), chunk('sRGB', Buffer.from([0])),
    chunk('IDAT', deflateSync(rows, { level: 9 })), chunk('IEND', Buffer.alloc(0))
  ]);
}

function chunk(type, data) {
  const name = Buffer.from(type, 'ascii');
  const result = Buffer.alloc(data.length + 12);
  result.writeUInt32BE(data.length, 0);
  name.copy(result, 4);
  data.copy(result, 8);
  result.writeUInt32BE(crc32(Buffer.concat([name, data])), data.length + 8);
  return result;
}

function crc32(bytes) {
  let crc = 0xffffffff;
  for (const value of bytes) {
    crc ^= value;
    for (let bit = 0; bit < 8; bit += 1) crc = (crc >>> 1) ^ ((crc & 1) === 1 ? 0xedb88320 : 0);
  }
  return (crc ^ 0xffffffff) >>> 0;
}

function fixtureReadme(groups) {
  const rows = groups.map((group) => `| ${group.workflow} | ${group.directory}/ | ${group.files.length} | ${group.files[0].path.split('/')[1]} 至 ${basename(group.files.at(-1).path)} |`).join('\n');
  const detail = groups.map((group) => `### ${group.workflow}\n\n${group.selection}。\n\n设置：${group.recommendedParameters}\n\n观察：${group.observableChecks}\n`).join('\n');
  return `# 风光工作流数学夹具\n\n${LIMITATION}\n\n所有图片均为320×240 RGBA8 PNG，包含sRGB标记，无EXIF。不要混组，不要把这些结果填入真机发布报告。自动筛片仅是建议；若选择数量不足，可复核后手动保留本组全部帧。\n\n| 工作流 | 目录 | 张数 | 文件选择范围 |\n| --- | --- | --- | --- |\n${rows}\n\n${detail}\n验证记录应写实际结果、错误信息、截图和输出路径；失败同样保留，不预填成功。输入哈希见manifest.json。\n`;
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  const args = process.argv.slice(2);
  if (args.length !== 2 || args[0] !== '--out' || args[1].trim() === '') {
    console.error('用法：node tools/generate-workflow-smoke-fixtures.mjs --out <尚不存在的目录>');
    process.exitCode = 2;
  } else {
    try {
      const manifest = await generateWorkflowSmokeFixtures(args[1]);
      console.log(`已生成 ${manifest.groups.length} 组、${manifest.groups.reduce((sum, group) => sum + group.files.length, 0)} 张数学夹具：${resolve(args[1])}`);
      console.log(LIMITATION);
    } catch (error) {
      console.error(`生成失败（不会覆盖已有目录或文件）：${error.message}`);
      process.exitCode = 1;
    }
  }
}
