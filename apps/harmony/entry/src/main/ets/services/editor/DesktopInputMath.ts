export interface DesktopViewportState {
  zoom: number;
  offsetX: number;
  offsetY: number;
}

export interface DesktopAxisMotion {
  panX: number;
  panY: number;
  zoomFactor: number;
}

export interface EditorCanvasFrame {
  fitScale: number;
  centerOffsetX: number;
  centerOffsetY: number;
}

const MIN_DESKTOP_ZOOM = 0.25;
const MAX_DESKTOP_ZOOM = 4;

function clamp(value: number, minimum: number, maximum: number): number {
  return Math.max(minimum, Math.min(maximum, value));
}

export function clampDesktopZoom(value: number): number {
  return clamp(value, MIN_DESKTOP_ZOOM, MAX_DESKTOP_ZOOM);
}

export function fitEditorCanvasScale(viewportWidth: number, viewportHeight: number): number {
  const horizontal = Math.max(0.2, viewportWidth / 900);
  const vertical = Math.max(0.2, viewportHeight / 600);
  return Math.min(horizontal, vertical);
}

/**
 * 在浮动顶栏、底部工具和检查器之外计算照片的完整可视区域。
 * 检查器展开时画布向左居中，避免“100%”仍被面板遮住而看似裁切不全。
 */
export function resolveEditorCanvasFrame(viewportWidth: number, viewportHeight: number,
  inspectorWidth: number, inspectorVisible: boolean): EditorCanvasFrame {
  const horizontalMargin = 12;
  const topInset = 72;
  const bottomInset = 84;
  const reservedInspectorWidth = inspectorVisible ? Math.max(0, inspectorWidth) + horizontalMargin : 0;
  const availableWidth = Math.max(180, viewportWidth - reservedInspectorWidth - horizontalMargin * 2);
  const availableHeight = Math.max(160, viewportHeight - topInset - bottomInset);
  return {
    fitScale: fitEditorCanvasScale(availableWidth, availableHeight),
    centerOffsetX: inspectorVisible ? -reservedInspectorWidth / 2 : 0,
    centerOffsetY: (topInset - bottomInset) / 2
  };
}

export function resolveEditorInspectorWidth(viewportWidth: number): number {
  return Math.min(340, Math.max(288, viewportWidth * 0.245));
}

export function resolveEditorDockWidth(viewportWidth: number, expanded: boolean): number {
  const availableWidth = Math.max(360, viewportWidth - 32);
  return expanded ? Math.min(760, availableWidth) : Math.min(480, availableWidth);
}

export function resolveResponsiveModalDimension(
  preferred: number,
  viewportDimension: number,
  margin: number,
  minimum: number
): number {
  return Math.max(minimum, Math.min(preferred, viewportDimension - margin));
}

/**
 * Keeps the document point below the pointer stable while zooming. Offsets are
 * expressed in viewport coordinates, matching EditorSession.viewport.
 */
export function zoomDesktopViewportAroundPointer(
  viewport: DesktopViewportState,
  requestedZoom: number,
  pointerX: number,
  pointerY: number,
  panelWidth: number,
  panelHeight: number
): DesktopViewportState {
  const currentZoom = clampDesktopZoom(viewport.zoom);
  const nextZoom = clampDesktopZoom(requestedZoom);
  const relativeX = pointerX - Math.max(0, panelWidth) / 2;
  const relativeY = pointerY - Math.max(0, panelHeight) / 2;
  const ratio = nextZoom / currentZoom;
  return {
    zoom: nextZoom,
    offsetX: relativeX - (relativeX - viewport.offsetX) * ratio,
    offsetY: relativeY - (relativeY - viewport.offsetY) * ratio
  };
}

/**
 * Resolves a mouse-wheel/trackpad axis sample into either canvas panning or
 * zooming. Values are deliberately bounded because wheel hardware reports
 * different physical units across devices.
 */
export function resolveDesktopAxisMotion(
  verticalAxis: number,
  horizontalAxis: number,
  scrollStep: number | undefined,
  zoomModifierPressed: boolean,
  shiftPressed: boolean,
  pinchScale: number
): DesktopAxisMotion {
  if (Number.isFinite(pinchScale) && pinchScale > 0 && Math.abs(pinchScale - 1) > 0.0001) {
    return {
      panX: 0,
      panY: 0,
      zoomFactor: clamp(pinchScale, 0.72, 1.38)
    };
  }

  if (zoomModifierPressed && Math.abs(verticalAxis) > 0.0001) {
    const normalized = clamp(verticalAxis, -1, 1);
    return {
      panX: 0,
      panY: 0,
      zoomFactor: Math.exp(-normalized * 0.12)
    };
  }

  const step = clamp(
    scrollStep === undefined || !Number.isFinite(scrollStep) ? 32 : Math.abs(scrollStep),
    8,
    48
  );
  const vertical = clamp(verticalAxis, -3, 3) * step;
  const horizontal = clamp(horizontalAxis, -3, 3) * step;
  if (shiftPressed) {
    return {
      panX: 0 - horizontal - vertical,
      panY: 0,
      zoomFactor: 1
    };
  }
  return {
    panX: 0 - horizontal,
    panY: 0 - vertical,
    zoomFactor: 1
  };
}
