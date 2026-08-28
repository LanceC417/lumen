export interface CanvasPresentationLayer {
  id: string;
  visible: boolean;
  type: string;
  assetUri: string;
  x: number;
  y: number;
  width: number;
  height: number;
  scaleX: number;
  scaleY: number;
}

const CANVAS_WIDTH = 900;
const CANVAS_HEIGHT = 600;

/** 只识别 S0 唯一可见照片，复杂图层文档不做推断性修复。 */
export function singlePhotoCanvasRepairLayerId(layers: CanvasPresentationLayer[]): string {
  const photos = layers.filter((layer: CanvasPresentationLayer): boolean =>
    layer.visible && layer.type === '图片' && layer.assetUri.trim() !== '');
  if (photos.length !== 1) return '';
  const layer = photos[0];
  const needsRepair = Math.abs(layer.x) > 0.01 || Math.abs(layer.y) > 0.01 ||
    layer.width !== CANVAS_WIDTH || layer.height !== CANVAS_HEIGHT ||
    Math.abs(layer.scaleX - 1) > 0.0001 || Math.abs(layer.scaleY - 1) > 0.0001;
  return needsRepair ? layer.id : '';
}

/** 清理旧版浏览手势错误持久化的图层位移，不改变照片像素、裁切或调整参数。 */
export function repairSinglePhotoCanvasPresentation(layer: CanvasPresentationLayer): void {
  layer.x = 0; layer.y = 0;
  layer.width = CANVAS_WIDTH; layer.height = CANVAS_HEIGHT;
  layer.scaleX = 1; layer.scaleY = 1;
}
