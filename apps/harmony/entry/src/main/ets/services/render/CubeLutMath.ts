export interface CubeLutMathData {
  title: string;
  size: number;
  domainMinimum: number[];
  domainMaximum: number[];
  data: number[];
  colorSpaceHint: string;
}

const MIN_CUBE_SIZE: number = 2;
const MAX_CUBE_SIZE: number = 65;
const MAX_ABSOLUTE_SAMPLE: number = 16;

/** 严格解析 Adobe/IRIDAS 常用的 3D .cube 子集；1D LUT 与未知指令会明确拒绝。 */
export function parseCubeLut(text: string): CubeLutMathData {
  if (typeof text !== 'string' || text.trim() === '') {
    throw new Error('LUT 文件为空');
  }
  const lines = text.split(/\r?\n/);
  let title = '';
  let size = 0;
  let domainMinimum: number[] = [0, 0, 0];
  let domainMaximum: number[] = [1, 1, 1];
  let colorSpaceHint = '';
  let sawTitle = false;
  let sawDomainMinimum = false;
  let sawDomainMaximum = false;
  const data: number[] = [];

  for (let lineIndex = 0; lineIndex < lines.length; lineIndex += 1) {
    const original = lines[lineIndex].trim();
    if (original === '') {
      continue;
    }
    if (original.startsWith('#')) {
      const hint = parseColorSpaceComment(original);
      if (hint !== '') {
        if (colorSpaceHint !== '' && colorSpaceHint.toLowerCase() !== hint.toLowerCase()) {
          throw new Error(`LUT 第 ${lineIndex + 1} 行存在冲突的色彩空间声明`);
        }
        colorSpaceHint = hint;
      }
      continue;
    }
    const line = stripInlineComment(original).trim();
    if (line === '') {
      continue;
    }
    if (line.startsWith('TITLE')) {
      if (sawTitle) {
        throw new Error(`LUT 第 ${lineIndex + 1} 行重复 TITLE`);
      }
      const matched = /^TITLE\s+"([^"\r\n]{1,120})"$/.exec(line);
      if (matched === null) {
        throw new Error(`LUT 第 ${lineIndex + 1} 行 TITLE 必须是 1–120 字符的引号文本`);
      }
      title = matched[1];
      sawTitle = true;
      continue;
    }
    if (line.startsWith('LUT_1D_SIZE')) {
      throw new Error('当前仅支持 3D .cube LUT，不支持 1D LUT');
    }
    if (line.startsWith('LUT_3D_SIZE')) {
      if (size !== 0 || data.length > 0) {
        throw new Error(`LUT 第 ${lineIndex + 1} 行重复或过晚声明 LUT_3D_SIZE`);
      }
      const tokens = splitTokens(line);
      if (tokens.length !== 2 || !isStrictInteger(tokens[1])) {
        throw new Error(`LUT 第 ${lineIndex + 1} 行维度无效`);
      }
      size = Number(tokens[1]);
      if (size < MIN_CUBE_SIZE || size > MAX_CUBE_SIZE) {
        throw new Error(`LUT 维度必须在 ${MIN_CUBE_SIZE}–${MAX_CUBE_SIZE} 之间`);
      }
      continue;
    }
    if (line.startsWith('DOMAIN_MIN')) {
      if (sawDomainMinimum || data.length > 0) {
        throw new Error(`LUT 第 ${lineIndex + 1} 行 DOMAIN_MIN 重复或出现在数据之后`);
      }
      domainMinimum = parseTripleDirective(line, 'DOMAIN_MIN', lineIndex + 1);
      sawDomainMinimum = true;
      continue;
    }
    if (line.startsWith('DOMAIN_MAX')) {
      if (sawDomainMaximum || data.length > 0) {
        throw new Error(`LUT 第 ${lineIndex + 1} 行 DOMAIN_MAX 重复或出现在数据之后`);
      }
      domainMaximum = parseTripleDirective(line, 'DOMAIN_MAX', lineIndex + 1);
      sawDomainMaximum = true;
      continue;
    }
    if (size === 0) {
      throw new Error(`LUT 第 ${lineIndex + 1} 行在 LUT_3D_SIZE 之前出现数据或未知指令`);
    }
    const sample = splitTokens(line);
    if (sample.length !== 3) {
      throw new Error(`LUT 第 ${lineIndex + 1} 行必须包含 3 个数值`);
    }
    for (let channel = 0; channel < 3; channel += 1) {
      const value = parseFiniteNumber(sample[channel], `LUT 第 ${lineIndex + 1} 行`);
      if (Math.abs(value) > MAX_ABSOLUTE_SAMPLE) {
        throw new Error(`LUT 第 ${lineIndex + 1} 行超出当前支持的 -16…16 样本范围`);
      }
      data.push(value);
    }
  }

  if (size === 0) {
    throw new Error('LUT 缺少 LUT_3D_SIZE');
  }
  const result: CubeLutMathData = {
    title,
    size,
    domainMinimum,
    domainMaximum,
    data,
    colorSpaceHint
  };
  assertValidCubeLutData(result);
  return result;
}

export function assertValidCubeLutData(value: CubeLutMathData): void {
  if (value === undefined || value === null || !Number.isInteger(value.size) ||
    value.size < MIN_CUBE_SIZE || value.size > MAX_CUBE_SIZE) {
    throw new Error('LUT 维度无效');
  }
  assertTriple(value.domainMinimum, 'DOMAIN_MIN');
  assertTriple(value.domainMaximum, 'DOMAIN_MAX');
  for (let channel = 0; channel < 3; channel += 1) {
    if (value.domainMaximum[channel] <= value.domainMinimum[channel]) {
      throw new Error(`LUT 第 ${channel + 1} 个通道的 DOMAIN_MAX 必须大于 DOMAIN_MIN`);
    }
  }
  const expected = value.size * value.size * value.size * 3;
  if (!Array.isArray(value.data) || value.data.length !== expected) {
    throw new Error(`LUT 数据量不匹配：需要 ${expected / 3} 行，实际 ${Math.floor(value.data.length / 3)} 行`);
  }
  for (let index = 0; index < value.data.length; index += 1) {
    if (!Number.isFinite(value.data[index]) || Math.abs(value.data[index]) > MAX_ABSOLUTE_SAMPLE) {
      throw new Error('LUT 包含无效或超出支持范围的样本');
    }
  }
}

/** .cube 按 R 最快、G 次之、B 最慢的序列做标准三线性插值。 */
export function sampleCubeLut(data: CubeLutMathData, red: number, green: number, blue: number): number[] {
  const result: number[] = [0, 0, 0];
  sampleCubeLutInto(data, red, green, blue, result);
  return result;
}

/** 可复用输出数组的热路径，避免大图逐像素产生临时对象。 */
export function sampleCubeLutInto(
  data: CubeLutMathData,
  red: number,
  green: number,
  blue: number,
  result: number[]
): void {
  if (result.length < 3) {
    throw new Error('LUT 插值输出缓冲区长度无效');
  }
  const normalizedRed = clamp((red - data.domainMinimum[0]) /
    (data.domainMaximum[0] - data.domainMinimum[0]), 0, 1) * (data.size - 1);
  const normalizedGreen = clamp((green - data.domainMinimum[1]) /
    (data.domainMaximum[1] - data.domainMinimum[1]), 0, 1) * (data.size - 1);
  const normalizedBlue = clamp((blue - data.domainMinimum[2]) /
    (data.domainMaximum[2] - data.domainMinimum[2]), 0, 1) * (data.size - 1);
  const lowerRed = Math.floor(normalizedRed);
  const lowerGreen = Math.floor(normalizedGreen);
  const lowerBlue = Math.floor(normalizedBlue);
  const upperRed = Math.min(data.size - 1, lowerRed + 1);
  const upperGreen = Math.min(data.size - 1, lowerGreen + 1);
  const upperBlue = Math.min(data.size - 1, lowerBlue + 1);
  const mixRed = normalizedRed - lowerRed;
  const mixGreen = normalizedGreen - lowerGreen;
  const mixBlue = normalizedBlue - lowerBlue;
  for (let channel = 0; channel < 3; channel += 1) {
    const c000 = sampleAt(data, lowerRed, lowerGreen, lowerBlue, channel);
    const c100 = sampleAt(data, upperRed, lowerGreen, lowerBlue, channel);
    const c010 = sampleAt(data, lowerRed, upperGreen, lowerBlue, channel);
    const c110 = sampleAt(data, upperRed, upperGreen, lowerBlue, channel);
    const c001 = sampleAt(data, lowerRed, lowerGreen, upperBlue, channel);
    const c101 = sampleAt(data, upperRed, lowerGreen, upperBlue, channel);
    const c011 = sampleAt(data, lowerRed, upperGreen, upperBlue, channel);
    const c111 = sampleAt(data, upperRed, upperGreen, upperBlue, channel);
    const bottom0 = lerp(c000, c100, mixRed);
    const bottom1 = lerp(c010, c110, mixRed);
    const top0 = lerp(c001, c101, mixRed);
    const top1 = lerp(c011, c111, mixRed);
    result[channel] = lerp(lerp(bottom0, bottom1, mixGreen), lerp(top0, top1, mixGreen), mixBlue);
  }
}

/** 纯数学实现用于回归测试；生产渲染器使用分行 yield 版本。 */
export function applyCubeLutToRgba(pixels: Uint8Array, data: CubeLutMathData, strength: number): void {
  const normalizedStrength = clamp(Number.isFinite(strength) ? strength : 0, 0, 1);
  if (normalizedStrength <= 0) {
    return;
  }
  if (pixels.length % 4 !== 0) {
    throw new Error('LUT RGBA 像素缓冲区长度无效');
  }
  for (let offset = 0; offset < pixels.length; offset += 4) {
    const sampled = sampleCubeLut(data, pixels[offset] / 255, pixels[offset + 1] / 255, pixels[offset + 2] / 255);
    pixels[offset] = clampByte(lerp(pixels[offset], clamp(sampled[0], 0, 1) * 255, normalizedStrength));
    pixels[offset + 1] = clampByte(lerp(pixels[offset + 1], clamp(sampled[1], 0, 1) * 255, normalizedStrength));
    pixels[offset + 2] = clampByte(lerp(pixels[offset + 2], clamp(sampled[2], 0, 1) * 255, normalizedStrength));
  }
}

export function cubeLutFingerprint(data: CubeLutMathData): string {
  let hash = 2166136261;
  const canonical = `${data.size}|${data.domainMinimum.join(',')}|${data.domainMaximum.join(',')}|${data.data.join(',')}`;
  for (let index = 0; index < canonical.length; index += 1) {
    hash ^= canonical.charCodeAt(index);
    hash = Math.imul(hash, 16777619) >>> 0;
  }
  return `fnv1a32-${hash.toString(16).padStart(8, '0')}`;
}

function parseColorSpaceComment(line: string): string {
  const matched = /^#\s*(?:LUMEN_COLOR_SPACE|COLOR_SPACE|COLORSPACE)\s*[:=]?\s*([^\s#]+)\s*$/i.exec(line);
  return matched === null ? '' : matched[1];
}

function stripInlineComment(line: string): string {
  let inQuotes = false;
  for (let index = 0; index < line.length; index += 1) {
    if (line[index] === '"') {
      inQuotes = !inQuotes;
    } else if (line[index] === '#' && !inQuotes) {
      return line.substring(0, index);
    }
  }
  return line;
}

function parseTripleDirective(line: string, directive: string, lineNumber: number): number[] {
  const tokens = splitTokens(line);
  if (tokens.length !== 4 || tokens[0] !== directive) {
    throw new Error(`LUT 第 ${lineNumber} 行 ${directive} 必须包含 3 个数值`);
  }
  return [
    parseFiniteNumber(tokens[1], `LUT 第 ${lineNumber} 行`),
    parseFiniteNumber(tokens[2], `LUT 第 ${lineNumber} 行`),
    parseFiniteNumber(tokens[3], `LUT 第 ${lineNumber} 行`)
  ];
}

function assertTriple(value: number[], name: string): void {
  if (!Array.isArray(value) || value.length !== 3 || !Number.isFinite(value[0]) ||
    !Number.isFinite(value[1]) || !Number.isFinite(value[2])) {
    throw new Error(`LUT ${name} 无效`);
  }
}

function splitTokens(line: string): string[] {
  return line.trim().split(/\s+/);
}

function isStrictInteger(value: string): boolean {
  return /^\d+$/.test(value);
}

function parseFiniteNumber(value: string, location: string): number {
  if (!/^[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?$/.test(value)) {
    throw new Error(`${location}包含非法数值“${value}”`);
  }
  const parsed = Number(value);
  if (!Number.isFinite(parsed)) {
    throw new Error(`${location}包含非有限数值`);
  }
  return parsed;
}

function sampleAt(data: CubeLutMathData, red: number, green: number, blue: number, channel: number): number {
  return data.data[((blue * data.size + green) * data.size + red) * 3 + channel];
}

function lerp(left: number, right: number, amount: number): number {
  return left + (right - left) * amount;
}

function clamp(value: number, minimum: number, maximum: number): number {
  return Math.max(minimum, Math.min(maximum, value));
}

function clampByte(value: number): number {
  return Math.max(0, Math.min(255, Math.round(value)));
}
