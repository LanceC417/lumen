/**
 * 画布裁切框使用 0...1 的归一化边界。right / bottom 是坐标而不是裁掉的比例，
 * 与几何管线的四边 margin 在组件边界处转换，避免手势代码混用两种语义。
 */
export interface CropFrame {
  left: number;
  top: number;
  right: number;
  bottom: number;
}

export interface CropMargins {
  left: number;
  top: number;
  right: number;
  bottom: number;
}

export interface CropOutputSize {
  width: number;
  height: number;
}

export type CropFrameHandle =
  'move' | 'left' | 'top' | 'right' | 'bottom' |
  'top-left' | 'top-right' | 'bottom-left' | 'bottom-right';

const MINIMUM_FRAME_SIZE = 0.04;

function clamp(value: number, minimum: number, maximum: number): number {
  return Math.max(minimum, Math.min(maximum, Number.isFinite(value) ? value : minimum));
}

export function cropFrameFromMargins(margins: CropMargins): CropFrame {
  const left = clamp(margins.left, 0, 0.96);
  const top = clamp(margins.top, 0, 0.96);
  const right = clamp(1 - margins.right, left + MINIMUM_FRAME_SIZE, 1);
  const bottom = clamp(1 - margins.bottom, top + MINIMUM_FRAME_SIZE, 1);
  return { left, top, right, bottom };
}

export function cropMarginsFromFrame(frame: CropFrame): CropMargins {
  const normalized = normalizeCropFrame(frame);
  return {
    left: normalized.left,
    top: normalized.top,
    right: 1 - normalized.right,
    bottom: 1 - normalized.bottom
  };
}

/**
 * 应用裁切后的文档像素尺寸。旋转发生在裁切之后，因此非零角度使用旋转外接矩形；
 * 这样编辑画布、项目尺寸和最终导出不会继续沿用原图宽高比而产生留白。
 */
export function cropOutputSize(sourceWidth: number, sourceHeight: number,
  margins: CropMargins, rotationDegrees: number = 0): CropOutputSize {
  const safeWidth = Math.max(1, Number.isFinite(sourceWidth) ? sourceWidth : 1);
  const safeHeight = Math.max(1, Number.isFinite(sourceHeight) ? sourceHeight : 1);
  const frame = cropFrameFromMargins(margins);
  const croppedWidth = safeWidth * (frame.right - frame.left);
  const croppedHeight = safeHeight * (frame.bottom - frame.top);
  const radians = (Number.isFinite(rotationDegrees) ? rotationDegrees : 0) * Math.PI / 180;
  const cosine = Math.abs(Math.cos(radians));
  const sine = Math.abs(Math.sin(radians));
  return {
    width: Math.max(1, Math.round(croppedWidth * cosine + croppedHeight * sine)),
    height: Math.max(1, Math.round(croppedWidth * sine + croppedHeight * cosine))
  };
}

export function normalizeCropFrame(frame: CropFrame, minimumSize: number = MINIMUM_FRAME_SIZE): CropFrame {
  const safeMinimum = clamp(minimumSize, 0.01, 0.5);
  const left = clamp(Math.min(frame.left, frame.right), 0, 1 - safeMinimum);
  const top = clamp(Math.min(frame.top, frame.bottom), 0, 1 - safeMinimum);
  const right = clamp(Math.max(frame.left, frame.right), left + safeMinimum, 1);
  const bottom = clamp(Math.max(frame.top, frame.bottom), top + safeMinimum, 1);
  return { left, top, right, bottom };
}

export function moveCropFrame(frame: CropFrame, deltaX: number, deltaY: number): CropFrame {
  const source = normalizeCropFrame(frame);
  const width = source.right - source.left;
  const height = source.bottom - source.top;
  const left = clamp(source.left + deltaX, 0, 1 - width);
  const top = clamp(source.top + deltaY, 0, 1 - height);
  return { left, top, right: left + width, bottom: top + height };
}

function resizeFree(frame: CropFrame, handle: CropFrameHandle,
  deltaX: number, deltaY: number, minimumSize: number): CropFrame {
  let left = frame.left;
  let top = frame.top;
  let right = frame.right;
  let bottom = frame.bottom;
  if (handle === 'left' || handle === 'top-left' || handle === 'bottom-left') {
    left = clamp(left + deltaX, 0, right - minimumSize);
  }
  if (handle === 'right' || handle === 'top-right' || handle === 'bottom-right') {
    right = clamp(right + deltaX, left + minimumSize, 1);
  }
  if (handle === 'top' || handle === 'top-left' || handle === 'top-right') {
    top = clamp(top + deltaY, 0, bottom - minimumSize);
  }
  if (handle === 'bottom' || handle === 'bottom-left' || handle === 'bottom-right') {
    bottom = clamp(bottom + deltaY, top + minimumSize, 1);
  }
  return { left, top, right, bottom };
}

function centeredRatioFrame(frame: CropFrame, nextWidth: number, nextHeight: number,
  horizontalAnchor: 'left' | 'right' | 'center', verticalAnchor: 'top' | 'bottom' | 'center'): CropFrame {
  let left = horizontalAnchor === 'left' ? frame.left :
    (horizontalAnchor === 'right' ? frame.right - nextWidth : (frame.left + frame.right - nextWidth) / 2);
  let top = verticalAnchor === 'top' ? frame.top :
    (verticalAnchor === 'bottom' ? frame.bottom - nextHeight : (frame.top + frame.bottom - nextHeight) / 2);
  left = clamp(left, 0, 1 - nextWidth);
  top = clamp(top, 0, 1 - nextHeight);
  return { left, top, right: left + nextWidth, bottom: top + nextHeight };
}

/**
 * ratio 是最终照片的像素宽高比；sourceAspect 是裁切前照片宽高比。
 * 两者相除后才是归一化裁切框应维持的宽高比。
 */
export function resizeCropFrame(frame: CropFrame, handle: CropFrameHandle,
  deltaX: number, deltaY: number, ratio: number = 0, sourceAspect: number = 1.5,
  minimumSize: number = MINIMUM_FRAME_SIZE): CropFrame {
  const source = normalizeCropFrame(frame, minimumSize);
  if (handle === 'move') return moveCropFrame(source, deltaX, deltaY);
  const normalizedRatio = ratio > 0 && sourceAspect > 0 ? ratio / sourceAspect : 0;
  if (!Number.isFinite(normalizedRatio) || normalizedRatio <= 0) {
    return resizeFree(source, handle, deltaX, deltaY, minimumSize);
  }

  const proposed = resizeFree(source, handle, deltaX, deltaY, minimumSize);
  let width = proposed.right - proposed.left;
  let height = proposed.bottom - proposed.top;
  const horizontalEdge = handle === 'left' || handle === 'right';
  const verticalEdge = handle === 'top' || handle === 'bottom';
  if (verticalEdge) width = height * normalizedRatio;
  else if (horizontalEdge) height = width / normalizedRatio;
  else if (Math.abs(deltaX) >= Math.abs(deltaY * normalizedRatio)) height = width / normalizedRatio;
  else width = height * normalizedRatio;

  const horizontalAnchor: 'left' | 'right' | 'center' =
    handle === 'right' || handle === 'top-right' || handle === 'bottom-right' ? 'left' :
      (handle === 'left' || handle === 'top-left' || handle === 'bottom-left' ? 'right' : 'center');
  const verticalAnchor: 'top' | 'bottom' | 'center' =
    handle === 'bottom' || handle === 'bottom-left' || handle === 'bottom-right' ? 'top' :
      (handle === 'top' || handle === 'top-left' || handle === 'top-right' ? 'bottom' : 'center');
  const centerX = (source.left + source.right) / 2;
  const centerY = (source.top + source.bottom) / 2;
  const maximumWidth = horizontalAnchor === 'left' ? 1 - source.left :
    (horizontalAnchor === 'right' ? source.right : 2 * Math.min(centerX, 1 - centerX));
  const maximumHeight = verticalAnchor === 'top' ? 1 - source.top :
    (verticalAnchor === 'bottom' ? source.bottom : 2 * Math.min(centerY, 1 - centerY));
  width = Math.min(width, maximumWidth, maximumHeight * normalizedRatio);
  height = width / normalizedRatio;
  const minimumWidth = Math.max(minimumSize, minimumSize * normalizedRatio);
  if (width < minimumWidth) {
    width = Math.min(minimumWidth, maximumWidth, maximumHeight * normalizedRatio);
    height = width / normalizedRatio;
  }
  return normalizeCropFrame(
    centeredRatioFrame(source, width, height, horizontalAnchor, verticalAnchor), minimumSize
  );
}
