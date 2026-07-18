/**
 * 像素工具预览窗口的尺寸与坐标换算。
 *
 * 选区、局部修复和来源帧画笔以前各自维护一套“等比缩放 + 居中 + 坐标反投影”
 * 公式，边界修复很容易只改到其中一个工具。现在统一由纯函数计算，页面只选择尺寸策略。
 */

export interface EditorToolViewportPolicy {
  minimumWidth: number;
  maximumWidth: number;
  widthInset: number;
  minimumHeight: number;
  maximumHeight: number;
  heightInset: number;
}

export interface EditorToolViewportPresentation {
  previewWidth: number;
  previewHeight: number;
  imageWidth: number;
  imageHeight: number;
  scale: number;
  renderedWidth: number;
  renderedHeight: number;
  offsetX: number;
  offsetY: number;
}

export interface EditorToolImagePoint {
  x: number;
  y: number;
}

export interface EditorToolPreviewRect {
  left: number;
  top: number;
  width: number;
  height: number;
}

export const SELECTION_TOOL_VIEWPORT: EditorToolViewportPolicy = {
  minimumWidth: 420, maximumWidth: 700, widthInset: 390,
  minimumHeight: 320, maximumHeight: 620, heightInset: 150
};

export const LOCAL_REPAIR_TOOL_VIEWPORT: EditorToolViewportPolicy = {
  minimumWidth: 440, maximumWidth: 700, widthInset: 430,
  minimumHeight: 320, maximumHeight: 480, heightInset: 210
};

export const SOURCE_FRAME_TOOL_VIEWPORT: EditorToolViewportPolicy = {
  minimumWidth: 440, maximumWidth: 760, widthInset: 390,
  minimumHeight: 340, maximumHeight: 650, heightInset: 150
};

function boundedViewportSize(total: number, inset: number, minimum: number, maximum: number): number {
  return Math.min(maximum, Math.max(minimum, total - inset));
}

export function resolveEditorToolViewport(
  viewportWidth: number,
  viewportHeight: number,
  imageWidth: number,
  imageHeight: number,
  policy: EditorToolViewportPolicy
): EditorToolViewportPresentation {
  const previewWidth = boundedViewportSize(
    viewportWidth, policy.widthInset, policy.minimumWidth, policy.maximumWidth
  );
  const previewHeight = boundedViewportSize(
    viewportHeight, policy.heightInset, policy.minimumHeight, policy.maximumHeight
  );
  const safeWidth = Math.max(1, imageWidth);
  const safeHeight = Math.max(1, imageHeight);
  const scale = Math.min(previewWidth / safeWidth, previewHeight / safeHeight);
  const renderedWidth = imageWidth * scale;
  const renderedHeight = imageHeight * scale;
  return {
    previewWidth,
    previewHeight,
    imageWidth,
    imageHeight,
    scale,
    renderedWidth,
    renderedHeight,
    offsetX: (previewWidth - renderedWidth) / 2,
    offsetY: (previewHeight - renderedHeight) / 2
  };
}

/** 把预览坐标反投影到原图；落在留白区时返回 undefined，防止误画到边缘。 */
export function editorToolImagePoint(
  presentation: EditorToolViewportPresentation,
  previewX: number,
  previewY: number
): EditorToolImagePoint | undefined {
  const localX = previewX - presentation.offsetX;
  const localY = previewY - presentation.offsetY;
  if (localX < 0 || localY < 0 || localX > presentation.renderedWidth ||
    localY > presentation.renderedHeight) return undefined;
  return {
    x: Math.max(0, Math.min(presentation.imageWidth - 1,
      localX / Math.max(1, presentation.renderedWidth) * presentation.imageWidth)),
    y: Math.max(0, Math.min(presentation.imageHeight - 1,
      localY / Math.max(1, presentation.renderedHeight) * presentation.imageHeight))
  };
}

export function editorToolPreviewPoint(
  presentation: EditorToolViewportPresentation,
  imageX: number,
  imageY: number
): EditorToolImagePoint {
  return {
    x: presentation.offsetX + imageX / Math.max(1, presentation.imageWidth) * presentation.renderedWidth,
    y: presentation.offsetY + imageY / Math.max(1, presentation.imageHeight) * presentation.renderedHeight
  };
}

export function editorToolPreviewRect(
  presentation: EditorToolViewportPresentation,
  startX: number,
  startY: number,
  endX: number,
  endY: number
): EditorToolPreviewRect {
  const start = editorToolPreviewPoint(presentation, startX, startY);
  const end = editorToolPreviewPoint(presentation, endX, endY);
  return {
    left: Math.min(start.x, end.x),
    top: Math.min(start.y, end.y),
    width: Math.abs(end.x - start.x),
    height: Math.abs(end.y - start.y)
  };
}
