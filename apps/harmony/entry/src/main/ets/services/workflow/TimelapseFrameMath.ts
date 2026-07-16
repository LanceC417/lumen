export type FrameMathSortMode = 'AUTO' | 'INPUT_ORDER' | 'FILE_NAME' | 'SEQUENCE' | 'CAPTURE_TIME';

export interface FrameMathInput {
  uri: string;
  displayName: string;
  sequence?: number;
  capturedAtMs?: number;
  originalIndex: number;
}

export interface FrameMathSize {
  width: number;
  height: number;
}

function compareNaturalText(left: string, right: string): number {
  const a = left.toLowerCase();
  const b = right.toLowerCase();
  let leftIndex = 0;
  let rightIndex = 0;
  while (leftIndex < a.length && rightIndex < b.length) {
    const leftCode = a.charCodeAt(leftIndex);
    const rightCode = b.charCodeAt(rightIndex);
    const leftDigit = leftCode >= 48 && leftCode <= 57;
    const rightDigit = rightCode >= 48 && rightCode <= 57;
    if (leftDigit && rightDigit) {
      let leftEnd = leftIndex;
      let rightEnd = rightIndex;
      while (leftEnd < a.length && a.charCodeAt(leftEnd) >= 48 && a.charCodeAt(leftEnd) <= 57) {
        leftEnd += 1;
      }
      while (rightEnd < b.length && b.charCodeAt(rightEnd) >= 48 && b.charCodeAt(rightEnd) <= 57) {
        rightEnd += 1;
      }
      const leftNumber = Number(a.substring(leftIndex, leftEnd));
      const rightNumber = Number(b.substring(rightIndex, rightEnd));
      if (leftNumber !== rightNumber) {
        return leftNumber - rightNumber;
      }
      const digitLengthDifference = (leftEnd - leftIndex) - (rightEnd - rightIndex);
      if (digitLengthDifference !== 0) {
        return digitLengthDifference;
      }
      leftIndex = leftEnd;
      rightIndex = rightEnd;
      continue;
    }
    if (leftCode !== rightCode) {
      return leftCode - rightCode;
    }
    leftIndex += 1;
    rightIndex += 1;
  }
  return (a.length - leftIndex) - (b.length - rightIndex);
}

function requireUniqueNumbers(frames: FrameMathInput[], field: 'sequence' | 'capturedAtMs'): void {
  const values = new Set<number>();
  for (let index = 0; index < frames.length; index += 1) {
    const value = field === 'sequence' ? frames[index].sequence : frames[index].capturedAtMs;
    if (value === undefined || !Number.isFinite(value) || (field === 'sequence' && !Number.isInteger(value))) {
      throw new RangeError(field === 'sequence' ?
        'Every frame needs a finite integer sequence' : 'Every frame needs a finite capture timestamp');
    }
    if (values.has(value)) {
      throw new RangeError(field === 'sequence' ?
        'Frame sequences must be unique' : 'Frame capture timestamps must be unique');
    }
    values.add(value);
  }
}

function resolvedSortMode(frames: FrameMathInput[], requested: FrameMathSortMode): FrameMathSortMode {
  if (requested !== 'AUTO') {
    return requested;
  }
  let allSequences = true;
  let allCaptureTimes = true;
  for (let index = 0; index < frames.length; index += 1) {
    allSequences = allSequences && frames[index].sequence !== undefined;
    allCaptureTimes = allCaptureTimes && frames[index].capturedAtMs !== undefined;
  }
  if (allSequences) {
    return 'SEQUENCE';
  }
  if (allCaptureTimes) {
    return 'CAPTURE_TIME';
  }
  return 'FILE_NAME';
}

/** 返回新数组，绝不改变调用方的输入顺序。 */
export function sortTimelapseFrames(
  frames: FrameMathInput[],
  requested: FrameMathSortMode = 'AUTO'
): FrameMathInput[] {
  if (frames.length < 2) {
    throw new RangeError('At least two frames are required');
  }
  const mode = resolvedSortMode(frames, requested);
  if (mode === 'SEQUENCE') {
    requireUniqueNumbers(frames, 'sequence');
  } else if (mode === 'CAPTURE_TIME') {
    requireUniqueNumbers(frames, 'capturedAtMs');
  }
  const sorted = frames.slice();
  sorted.sort((left: FrameMathInput, right: FrameMathInput): number => {
    if (mode === 'INPUT_ORDER') {
      return left.originalIndex - right.originalIndex;
    }
    if (mode === 'SEQUENCE') {
      return (left.sequence as number) - (right.sequence as number);
    }
    if (mode === 'CAPTURE_TIME') {
      return (left.capturedAtMs as number) - (right.capturedAtMs as number);
    }
    const nameOrder = compareNaturalText(left.displayName, right.displayName);
    return nameOrder === 0 ? left.originalIndex - right.originalIndex : nameOrder;
  });
  return sorted;
}

export function resolveEvenVideoSize(source: FrameMathSize, requested?: FrameMathSize): FrameMathSize {
  const candidate = requested === undefined ? source : requested;
  if (!Number.isInteger(candidate.width) || !Number.isInteger(candidate.height) ||
    candidate.width < 2 || candidate.height < 2) {
    throw new RangeError('Video dimensions must be integers of at least two pixels');
  }
  const width = candidate.width - candidate.width % 2;
  const height = candidate.height - candidate.height % 2;
  if (width > 8192 || height > 8192 || width * height > 32_000_000) {
    throw new RangeError('Video dimensions exceed the bounded local limit');
  }
  return { width, height };
}
