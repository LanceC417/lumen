export type TransientDecisionAction = 'delete' | 'keep' | 'separate-output';
export type MotionObjectDecisionAction = 'delete' | 'keep';

export interface CandidateDecisionLike {
  candidateId: string;
  action: string;
}

/**
 * 候选只描述时序像素证据，不声称识别了人物、飞机、卫星或流星的语义类别。
 * 坐标既保留代理图像素范围，也保留归一化范围，便于全分辨率执行和 UI 重开。
 */
export interface TemporalRegionCandidate {
  candidateId: string;
  sourceAssetId: string;
  sourceFrameIndex: number;
  x: number;
  y: number;
  width: number;
  height: number;
  normalizedX: number;
  normalizedY: number;
  normalizedWidth: number;
  normalizedHeight: number;
  area: number;
  peakScore: number;
  elongation: number;
  confidence: number;
}

export interface TransientTrailDetection {
  proxyWidth: number;
  proxyHeight: number;
  threshold: number;
  candidates: TemporalRegionCandidate[];
  /** 每张来源帧的 1-based candidate 索引；0 表示不在任何候选内。 */
  candidateMaps: Uint8Array[];
}

export interface MotionObjectDetection {
  proxyWidth: number;
  proxyHeight: number;
  threshold: number;
  candidates: TemporalRegionCandidate[];
  /** 1-based candidate 索引；0 表示没有可供逐项决定的连通运动区域。 */
  candidateMap: Uint8Array;
}

interface Component {
  pixels: number[];
  x: number;
  y: number;
  width: number;
  height: number;
  area: number;
  peakScore: number;
  elongation: number;
}

interface PendingCandidate {
  candidate: TemporalRegionCandidate;
  pixels: number[];
}

function clamp(value: number, minimum: number, maximum: number): number {
  return Math.max(minimum, Math.min(maximum, value));
}

function byte(value: number): number {
  return clamp(Math.round(value), 0, 255);
}

function luma(source: Uint8Array, offset: number): number {
  return source[offset] * 0.2126 + source[offset + 1] * 0.7152 + source[offset + 2] * 0.0722;
}

function assertLumaSequence(frames: Uint8Array[], width: number, height: number,
  sourceAssetIds: string[]): void {
  if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0 ||
    frames.length !== sourceAssetIds.length) {
    throw new Error('时序代理图尺寸或来源数量无效');
  }
  const expected = width * height;
  for (let index = 0; index < frames.length; index += 1) {
    if (frames[index].length !== expected) {
      throw new Error(`第 ${index + 1} 张时序代理图尺寸不一致`);
    }
  }
}

function dilate(source: Uint8Array, width: number, height: number, radius: number): Uint8Array {
  if (radius <= 0) {
    return new Uint8Array(source);
  }
  const output = new Uint8Array(source.length);
  for (let y = 0; y < height; y += 1) {
    for (let x = 0; x < width; x += 1) {
      if (source[y * width + x] === 0) {
        continue;
      }
      const top = Math.max(0, y - radius);
      const bottom = Math.min(height - 1, y + radius);
      const left = Math.max(0, x - radius);
      const right = Math.min(width - 1, x + radius);
      for (let targetY = top; targetY <= bottom; targetY += 1) {
        for (let targetX = left; targetX <= right; targetX += 1) {
          output[targetY * width + targetX] = 1;
        }
      }
    }
  }
  return output;
}

function connectedComponents(mask: Uint8Array, scores: Float32Array, width: number, height: number): Component[] {
  const visited = new Uint8Array(mask.length);
  const components: Component[] = [];
  const queue: number[] = [];
  for (let seed = 0; seed < mask.length; seed += 1) {
    if (mask[seed] === 0 || visited[seed] !== 0) {
      continue;
    }
    queue.length = 0;
    queue.push(seed);
    visited[seed] = 1;
    const pixels: number[] = [];
    let minimumX = width;
    let minimumY = height;
    let maximumX = 0;
    let maximumY = 0;
    let sumX = 0;
    let sumY = 0;
    let sumXX = 0;
    let sumYY = 0;
    let sumXY = 0;
    let peakScore = 0;
    for (let cursor = 0; cursor < queue.length; cursor += 1) {
      const pixel = queue[cursor];
      pixels.push(pixel);
      const x = pixel % width;
      const y = Math.floor(pixel / width);
      minimumX = Math.min(minimumX, x);
      minimumY = Math.min(minimumY, y);
      maximumX = Math.max(maximumX, x);
      maximumY = Math.max(maximumY, y);
      sumX += x;
      sumY += y;
      sumXX += x * x;
      sumYY += y * y;
      sumXY += x * y;
      peakScore = Math.max(peakScore, scores[pixel]);
      for (let dy = -1; dy <= 1; dy += 1) {
        const nextY = y + dy;
        if (nextY < 0 || nextY >= height) {
          continue;
        }
        for (let dx = -1; dx <= 1; dx += 1) {
          const nextX = x + dx;
          if ((dx === 0 && dy === 0) || nextX < 0 || nextX >= width) {
            continue;
          }
          const next = nextY * width + nextX;
          if (mask[next] !== 0 && visited[next] === 0) {
            visited[next] = 1;
            queue.push(next);
          }
        }
      }
    }
    const count = Math.max(1, pixels.length);
    const meanX = sumX / count;
    const meanY = sumY / count;
    const covarianceX = Math.max(0, sumXX / count - meanX * meanX);
    const covarianceY = Math.max(0, sumYY / count - meanY * meanY);
    const covarianceXY = sumXY / count - meanX * meanY;
    const trace = covarianceX + covarianceY;
    const determinantTerm = Math.sqrt(Math.max(0,
      (covarianceX - covarianceY) * (covarianceX - covarianceY) + 4 * covarianceXY * covarianceXY));
    const major = Math.max(0, (trace + determinantTerm) / 2);
    const minor = Math.max(0, (trace - determinantTerm) / 2);
    components.push({
      pixels,
      x: minimumX,
      y: minimumY,
      width: maximumX - minimumX + 1,
      height: maximumY - minimumY + 1,
      area: pixels.length,
      peakScore,
      elongation: Math.sqrt((major + 0.75) / (minor + 0.75))
    });
  }
  return components;
}

function fnv1a(value: string): string {
  let hash = 0x811c9dc5;
  for (let index = 0; index < value.length; index += 1) {
    hash ^= value.charCodeAt(index);
    hash = Math.imul(hash, 0x01000193);
  }
  return (hash >>> 0).toString(36).padStart(7, '0');
}

function candidateId(prefix: string, sourceAssetId: string, component: Component,
  width: number, height: number): string {
  const quantized = [
    Math.round(component.x / width * 10000),
    Math.round(component.y / height * 10000),
    Math.round(component.width / width * 10000),
    Math.round(component.height / height * 10000),
    Math.round(component.area / Math.max(1, width * height) * 100000)
  ].join('-');
  return `${prefix}-${fnv1a(`${sourceAssetId}|${quantized}`)}`;
}

function temporalCandidate(prefix: string, sourceAssetId: string, sourceFrameIndex: number,
  component: Component, width: number, height: number, threshold: number): TemporalRegionCandidate {
  const majorLength = Math.max(component.width, component.height);
  const confidence = clamp(
    0.3 + Math.min(0.35, (component.peakScore - threshold) / 120) +
    Math.min(0.2, Math.max(0, component.elongation - 1) / 10) +
    Math.min(0.15, majorLength / Math.max(width, height)),
    0,
    0.99
  );
  return {
    candidateId: candidateId(prefix, sourceAssetId, component, width, height),
    sourceAssetId,
    sourceFrameIndex,
    x: component.x,
    y: component.y,
    width: component.width,
    height: component.height,
    normalizedX: component.x / width,
    normalizedY: component.y / height,
    normalizedWidth: component.width / width,
    normalizedHeight: component.height / height,
    area: component.area,
    peakScore: component.peakScore,
    elongation: component.elongation,
    confidence
  };
}

function stableCandidateOrder(left: PendingCandidate, right: PendingCandidate): number {
  if (left.candidate.sourceFrameIndex !== right.candidate.sourceFrameIndex) {
    return left.candidate.sourceFrameIndex - right.candidate.sourceFrameIndex;
  }
  if (left.candidate.y !== right.candidate.y) {
    return left.candidate.y - right.candidate.y;
  }
  if (left.candidate.x !== right.candidate.x) {
    return left.candidate.x - right.candidate.x;
  }
  return left.candidate.candidateId.localeCompare(right.candidate.candidateId);
}

/**
 * 在已按星空坐标配准的多帧亮度代理上检测瞬态细长高亮轨迹。
 * 算法依据是“只在少数帧出现的正亮度残差 + 细长连通形态”，不做语义分类。
 */
export function detectTransientTrailCandidates(frames: Uint8Array[], width: number, height: number,
  sourceAssetIds: string[], requestedSensitivity: number = 65): TransientTrailDetection {
  assertLumaSequence(frames, width, height, sourceAssetIds);
  const maps: Uint8Array[] = [];
  for (let index = 0; index < frames.length; index += 1) {
    maps.push(new Uint8Array(width * height));
  }
  const threshold = 38 - clamp(requestedSensitivity, 0, 100) * 0.24;
  if (frames.length < 3) {
    return { proxyWidth: width, proxyHeight: height, threshold, candidates: [], candidateMaps: maps };
  }
  const pixelCount = width * height;
  const temporalSum = new Float32Array(pixelCount);
  for (let frameIndex = 0; frameIndex < frames.length; frameIndex += 1) {
    for (let pixel = 0; pixel < pixelCount; pixel += 1) {
      temporalSum[pixel] += frames[frameIndex][pixel];
    }
  }
  const pending: PendingCandidate[] = [];
  const minimumArea = Math.max(6, Math.round(pixelCount * 0.000025));
  for (let frameIndex = 0; frameIndex < frames.length; frameIndex += 1) {
    const frame = frames[frameIndex];
    const mask = new Uint8Array(pixelCount);
    const scores = new Float32Array(pixelCount);
    for (let pixel = 0; pixel < pixelCount; pixel += 1) {
      const baseline = (temporalSum[pixel] - frame[pixel]) / (frames.length - 1);
      const residual = frame[pixel] - baseline;
      scores[pixel] = Math.max(0, residual);
      if (residual >= threshold && frame[pixel] >= Math.max(24, baseline + threshold)) {
        mask[pixel] = 1;
      }
    }
    const connected = connectedComponents(dilate(mask, width, height, 2), scores, width, height);
    for (let componentIndex = 0; componentIndex < connected.length; componentIndex += 1) {
      const component = connected[componentIndex];
      const majorLength = Math.max(component.width, component.height);
      if (component.area < minimumArea || component.area > pixelCount * 0.22 || majorLength < 8 ||
        component.elongation < 2.15 || component.peakScore < threshold) {
        continue;
      }
      pending.push({
        candidate: temporalCandidate(
          'trail', sourceAssetIds[frameIndex], frameIndex, component, width, height, threshold
        ),
        pixels: component.pixels
      });
    }
  }
  pending.sort((left: PendingCandidate, right: PendingCandidate): number => {
    const score = right.candidate.confidence - left.candidate.confidence;
    return Math.abs(score) > 0.000001 ? score : stableCandidateOrder(left, right);
  });
  const selected = pending.slice(0, 48);
  selected.sort(stableCandidateOrder);
  const candidates: TemporalRegionCandidate[] = [];
  for (let index = 0; index < selected.length; index += 1) {
    candidates.push(selected[index].candidate);
    const map = maps[selected[index].candidate.sourceFrameIndex];
    const label = index + 1;
    for (let pixelIndex = 0; pixelIndex < selected[index].pixels.length; pixelIndex += 1) {
      map[selected[index].pixels[pixelIndex]] = label;
    }
  }
  return { proxyWidth: width, proxyHeight: height, threshold, candidates, candidateMaps: maps };
}

function dominantMotionFrame(component: Component, frames: Uint8Array[], temporalSum: Float32Array): number {
  let bestFrame = 0;
  let bestScore = -1;
  for (let frameIndex = 0; frameIndex < frames.length; frameIndex += 1) {
    let score = 0;
    for (let pixelIndex = 0; pixelIndex < component.pixels.length; pixelIndex += 1) {
      const pixel = component.pixels[pixelIndex];
      const baseline = (temporalSum[pixel] - frames[frameIndex][pixel]) / Math.max(1, frames.length - 1);
      score += Math.abs(frames[frameIndex][pixel] - baseline);
    }
    if (score > bestScore) {
      bestScore = score;
      bestFrame = frameIndex;
    }
  }
  return bestFrame;
}

/** 从已配准堆栈的时序亮度极差中生成可逐项保留/删除的运动区域候选。 */
export function detectMotionObjectCandidates(frames: Uint8Array[], width: number, height: number,
  sourceAssetIds: string[], requestedSensitivity: number = 70): MotionObjectDetection {
  assertLumaSequence(frames, width, height, sourceAssetIds);
  const threshold = 52 - clamp(requestedSensitivity, 0, 100) * 0.36;
  const pixelCount = width * height;
  const mask = new Uint8Array(pixelCount);
  const scores = new Float32Array(pixelCount);
  const temporalSum = new Float32Array(pixelCount);
  if (frames.length < 2) {
    return {
      proxyWidth: width,
      proxyHeight: height,
      threshold,
      candidates: [],
      candidateMap: mask
    };
  }
  for (let pixel = 0; pixel < pixelCount; pixel += 1) {
    let minimum = 255;
    let maximum = 0;
    for (let frameIndex = 0; frameIndex < frames.length; frameIndex += 1) {
      minimum = Math.min(minimum, frames[frameIndex][pixel]);
      maximum = Math.max(maximum, frames[frameIndex][pixel]);
      temporalSum[pixel] += frames[frameIndex][pixel];
    }
    const range = maximum - minimum;
    scores[pixel] = range;
    if (range >= threshold) {
      mask[pixel] = 1;
    }
  }
  const connected = connectedComponents(dilate(mask, width, height, 1), scores, width, height);
  const minimumArea = Math.max(6, Math.round(pixelCount * 0.00004));
  const pending: PendingCandidate[] = [];
  for (let componentIndex = 0; componentIndex < connected.length; componentIndex += 1) {
    const component = connected[componentIndex];
    if (component.area < minimumArea || component.area > pixelCount * 0.48 || component.peakScore < threshold) {
      continue;
    }
    const sourceFrameIndex = dominantMotionFrame(component, frames, temporalSum);
    pending.push({
      candidate: temporalCandidate(
        'motion', sourceAssetIds[sourceFrameIndex], sourceFrameIndex, component, width, height, threshold
      ),
      pixels: component.pixels
    });
  }
  pending.sort((left: PendingCandidate, right: PendingCandidate): number => {
    const size = right.candidate.area - left.candidate.area;
    return size !== 0 ? size : stableCandidateOrder(left, right);
  });
  const selected = pending.slice(0, 64);
  selected.sort(stableCandidateOrder);
  const candidateMap = new Uint8Array(pixelCount);
  const candidates: TemporalRegionCandidate[] = [];
  for (let index = 0; index < selected.length; index += 1) {
    candidates.push(selected[index].candidate);
    const label = index + 1;
    for (let pixelIndex = 0; pixelIndex < selected[index].pixels.length; pixelIndex += 1) {
      // 大区域优先写入；重叠膨胀边缘保持第一个稳定候选，避免一次像素对应多个互斥决定。
      const pixel = selected[index].pixels[pixelIndex];
      if (candidateMap[pixel] === 0) {
        candidateMap[pixel] = label;
      }
    }
  }
  return { proxyWidth: width, proxyHeight: height, threshold, candidates, candidateMap };
}

export function resolveTransientDecision(candidateId: string, decisions: CandidateDecisionLike[] | undefined):
  TransientDecisionAction {
  if (decisions !== undefined) {
    for (let index = 0; index < decisions.length; index += 1) {
      if (decisions[index].candidateId === candidateId &&
        (decisions[index].action === 'delete' || decisions[index].action === 'keep' ||
          decisions[index].action === 'separate-output')) {
        return decisions[index].action as TransientDecisionAction;
      }
    }
  }
  return 'delete';
}

export function resolveMotionObjectDecision(candidateId: string, decisions: CandidateDecisionLike[] | undefined):
  MotionObjectDecisionAction {
  if (decisions !== undefined) {
    for (let index = 0; index < decisions.length; index += 1) {
      if (decisions[index].candidateId === candidateId &&
        (decisions[index].action === 'delete' || decisions[index].action === 'keep')) {
        return decisions[index].action as MotionObjectDecisionAction;
      }
    }
  }
  return 'delete';
}

function proxyIndex(x: number, y: number, fullWidth: number, fullHeight: number,
  proxyWidth: number, proxyHeight: number): number {
  const proxyX = clamp(Math.floor((x + 0.5) * proxyWidth / fullWidth), 0, proxyWidth - 1);
  const proxyY = clamp(Math.floor((y + 0.5) * proxyHeight / fullHeight), 0, proxyHeight - 1);
  return proxyY * proxyWidth + proxyX;
}

function insertionSort(values: number[]): void {
  for (let index = 1; index < values.length; index += 1) {
    const value = values[index];
    let cursor = index - 1;
    while (cursor >= 0 && values[cursor] > value) {
      values[cursor + 1] = values[cursor];
      cursor -= 1;
    }
    values[cursor + 1] = value;
  }
}

function median(values: number[]): number {
  insertionSort(values);
  const middle = Math.floor(values.length / 2);
  return values.length % 2 === 0 ? (values[middle - 1] + values[middle]) / 2 : values[middle];
}

/**
 * 全分辨率银河条带合成。delete/separate-output 从主结果剔除真实轨迹样本；keep 用来源帧覆盖，
 * separate-output 同时生成非预乘透明轨迹像素，供调用方编码为真实 PNG。
 */
export function composeTransientAwareGalaxyStripe(samples: Uint8Array[], output: Uint8Array,
  separateOutput: Uint8Array, stripeWidth: number, stripeStartRow: number, fullWidth: number,
  fullHeight: number, detection: TransientTrailDetection,
  decisions: CandidateDecisionLike[] | undefined): void {
  const pixelCount = output.length / 4;
  if (samples.length !== detection.candidateMaps.length || separateOutput.length !== output.length ||
    stripeWidth !== fullWidth) {
    throw new Error('银河轨迹条带输入不一致');
  }
  const actions: TransientDecisionAction[] = [];
  for (let index = 0; index < detection.candidates.length; index += 1) {
    actions.push(resolveTransientDecision(detection.candidates[index].candidateId, decisions));
  }
  const lumas: number[] = [];
  const channelValues: number[] = [];
  const excluded = new Uint8Array(samples.length);
  for (let pixel = 0; pixel < pixelCount; pixel += 1) {
    const offset = pixel * 4;
    const x = pixel % stripeWidth;
    const y = stripeStartRow + Math.floor(pixel / stripeWidth);
    const mapped = proxyIndex(
      x, y, fullWidth, fullHeight, detection.proxyWidth, detection.proxyHeight
    );
    lumas.length = 0;
    let temporalSum = 0;
    for (let frameIndex = 0; frameIndex < samples.length; frameIndex += 1) {
      const value = luma(samples[frameIndex], offset);
      lumas.push(value);
      temporalSum += value;
    }
    excluded.fill(0);
    let keepFrame = -1;
    let keepResidual = 0;
    let separateFrame = -1;
    let separateResidual = 0;
    for (let frameIndex = 0; frameIndex < samples.length; frameIndex += 1) {
      const label = detection.candidateMaps[frameIndex][mapped];
      if (label === 0 || label > detection.candidates.length) {
        continue;
      }
      const baseline = (temporalSum - lumas[frameIndex]) / Math.max(1, samples.length - 1);
      const residual = lumas[frameIndex] - baseline;
      if (residual < detection.threshold) {
        continue;
      }
      const action = actions[label - 1];
      if (action === 'keep' && residual > keepResidual) {
        keepResidual = residual;
        keepFrame = frameIndex;
      } else if (action === 'separate-output') {
        excluded[frameIndex] = 1;
        if (residual > separateResidual) {
          separateResidual = residual;
          separateFrame = frameIndex;
        }
      } else if (action === 'delete') {
        excluded[frameIndex] = 1;
      }
    }
    for (let channel = 0; channel < 4; channel += 1) {
      let sum = 0;
      let count = 0;
      channelValues.length = 0;
      for (let frameIndex = 0; frameIndex < samples.length; frameIndex += 1) {
        channelValues.push(samples[frameIndex][offset + channel]);
        if (excluded[frameIndex] === 0) {
          sum += samples[frameIndex][offset + channel];
          count += 1;
        }
      }
      output[offset + channel] = byte(count > 0 ? sum / count : median(channelValues));
    }
    if (keepFrame >= 0) {
      output[offset] = samples[keepFrame][offset];
      output[offset + 1] = samples[keepFrame][offset + 1];
      output[offset + 2] = samples[keepFrame][offset + 2];
      output[offset + 3] = samples[keepFrame][offset + 3];
    }
    if (separateFrame >= 0) {
      separateOutput[offset] = samples[separateFrame][offset];
      separateOutput[offset + 1] = samples[separateFrame][offset + 1];
      separateOutput[offset + 2] = samples[separateFrame][offset + 2];
      separateOutput[offset + 3] = byte(Math.min(
        samples[separateFrame][offset + 3], separateResidual * 5
      ));
    }
  }
}

/**
 * 去人/去运动对象条带合成：候选 delete 使用逐通道中值背景；keep 使用候选的真实主导来源帧；
 * 非运动区域继续均值降噪。代理未成候选的细碎运动仍按旧任务语义安全删除。
 */
export function composeMotionObjectStripe(samples: Uint8Array[], output: Uint8Array,
  stripeWidth: number, stripeStartRow: number, fullWidth: number, fullHeight: number,
  detection: MotionObjectDetection, decisions: CandidateDecisionLike[] | undefined,
  requestedSensitivity: number): void {
  const pixelCount = output.length / 4;
  if (stripeWidth !== fullWidth || samples.length === 0) {
    throw new Error('运动区域条带输入不一致');
  }
  const actions: MotionObjectDecisionAction[] = [];
  for (let index = 0; index < detection.candidates.length; index += 1) {
    actions.push(resolveMotionObjectDecision(detection.candidates[index].candidateId, decisions));
  }
  const fullResolutionThreshold = 64 - clamp(requestedSensitivity, 0, 100) * 0.5;
  const histogram = new Uint16Array(256);
  for (let pixel = 0; pixel < pixelCount; pixel += 1) {
    const offset = pixel * 4;
    const x = pixel % stripeWidth;
    const y = stripeStartRow + Math.floor(pixel / stripeWidth);
    const mapped = proxyIndex(
      x, y, fullWidth, fullHeight, detection.proxyWidth, detection.proxyHeight
    );
    const label = detection.candidateMap[mapped];
    let minimumLuma = 255;
    let maximumLuma = 0;
    for (let frameIndex = 0; frameIndex < samples.length; frameIndex += 1) {
      const value = luma(samples[frameIndex], offset);
      minimumLuma = Math.min(minimumLuma, value);
      maximumLuma = Math.max(maximumLuma, value);
    }
    const moving = maximumLuma - minimumLuma >= fullResolutionThreshold;
    const candidate = label > 0 && label <= detection.candidates.length
      ? detection.candidates[label - 1] : undefined;
    const keep = moving && candidate !== undefined && actions[label - 1] === 'keep';
    for (let channel = 0; channel < 4; channel += 1) {
      if (keep) {
        output[offset + channel] = samples[candidate!.sourceFrameIndex][offset + channel];
        continue;
      }
      let sum = 0;
      histogram.fill(0);
      for (let frameIndex = 0; frameIndex < samples.length; frameIndex += 1) {
        const value = samples[frameIndex][offset + channel];
        sum += value;
        histogram[value] += 1;
      }
      if (!moving) {
        output[offset + channel] = byte(sum / samples.length);
      } else {
        const leftTarget = Math.floor((samples.length - 1) / 2);
        const rightTarget = Math.floor(samples.length / 2);
        let cumulative = 0;
        let left = 0;
        let right = 0;
        let leftFound = false;
        for (let value = 0; value < histogram.length; value += 1) {
          cumulative += histogram[value];
          if (cumulative > leftTarget && !leftFound) {
            left = value;
            leftFound = true;
          }
          if (cumulative > rightTarget) {
            right = value;
            break;
          }
        }
        output[offset + channel] = byte((left + right) / 2);
      }
    }
  }
}
