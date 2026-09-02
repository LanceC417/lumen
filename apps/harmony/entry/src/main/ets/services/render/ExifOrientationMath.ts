export const F16_EXIF_ORIENTATION_VERSION: string = 'F16_EXIF_ORIENTED_REGION_V1';
export type SupportedF16ExifOrientation = 1 | 3 | 6 | 8;

export interface ExifOrientationRect { x: number; y: number; width: number; height: number; }
export interface ExifStoredCoordinate { x: number; y: number; }
export interface ExifOrientedRegionPlan {
  version: string;
  orientation: SupportedF16ExifOrientation;
  storageWidth: number;
  storageHeight: number;
  orientedWidth: number;
  orientedHeight: number;
  oriented: ExifOrientationRect;
  stored: ExifOrientationRect;
}

export function isSupportedF16ExifOrientation(value: number): boolean {
  return value === 1 || value === 3 || value === 6 || value === 8;
}

export function orientedExifSize(storageWidth: number, storageHeight: number,
  orientation: number): { width: number; height: number } {
  assertStorageSize(storageWidth, storageHeight);
  assertSupported(orientation);
  return orientation === 6 || orientation === 8 ?
    { width: storageHeight, height: storageWidth } : { width: storageWidth, height: storageHeight };
}

/** 把已经归一为视觉正向的整数像素坐标映回文件存储坐标。 */
export function mapOrientedExifPixelToStored(x: number, y: number, storageWidth: number,
  storageHeight: number, orientation: number): ExifStoredCoordinate {
  const size = orientedExifSize(storageWidth, storageHeight, orientation);
  if (!Number.isInteger(x) || !Number.isInteger(y) || x < 0 || y < 0 ||
    x >= size.width || y >= size.height) throw new Error('EXIF 正向像素坐标越界');
  if (orientation === 3) return { x: storageWidth - 1 - x, y: storageHeight - 1 - y };
  if (orientation === 6) return { x: y, y: storageHeight - 1 - x };
  if (orientation === 8) return { x: storageWidth - 1 - y, y: x };
  return { x, y };
}

/** output/geometry 只看正向坐标；这里一次求出 ImageKit 应读取的存储区域。 */
export function planExifOrientedRegion(storageWidth: number, storageHeight: number,
  orientation: number, oriented: ExifOrientationRect): ExifOrientedRegionPlan {
  const size = orientedExifSize(storageWidth, storageHeight, orientation);
  assertRect(oriented, size.width, size.height);
  const corners = [
    mapOrientedExifPixelToStored(oriented.x, oriented.y, storageWidth, storageHeight, orientation),
    mapOrientedExifPixelToStored(oriented.x + oriented.width - 1, oriented.y,
      storageWidth, storageHeight, orientation),
    mapOrientedExifPixelToStored(oriented.x, oriented.y + oriented.height - 1,
      storageWidth, storageHeight, orientation),
    mapOrientedExifPixelToStored(oriented.x + oriented.width - 1,
      oriented.y + oriented.height - 1, storageWidth, storageHeight, orientation)
  ];
  let minimumX = corners[0].x;
  let maximumX = corners[0].x;
  let minimumY = corners[0].y;
  let maximumY = corners[0].y;
  for (let index = 1; index < corners.length; index += 1) {
    minimumX = Math.min(minimumX, corners[index].x);
    maximumX = Math.max(maximumX, corners[index].x);
    minimumY = Math.min(minimumY, corners[index].y);
    maximumY = Math.max(maximumY, corners[index].y);
  }
  return {
    version: F16_EXIF_ORIENTATION_VERSION,
    orientation: orientation as SupportedF16ExifOrientation,
    storageWidth, storageHeight, orientedWidth: size.width, orientedHeight: size.height,
    oriented: { ...oriented },
    stored: { x: minimumX, y: minimumY,
      width: maximumX - minimumX + 1, height: maximumY - minimumY + 1 }
  };
}

/** 区域解码后只重排索引，不做插值；方向 1/3/6/8 因而可逐位保持 F16。 */
export function orientRgbaF16Region(storedPixels: Uint16Array,
  plan: ExifOrientedRegionPlan): Uint16Array {
  if (storedPixels.length !== plan.stored.width * plan.stored.height * 4) {
    throw new Error('EXIF 存储区域像素尺寸与计划不一致');
  }
  const result = new Uint16Array(plan.oriented.width * plan.oriented.height * 4);
  for (let localY = 0; localY < plan.oriented.height; localY += 1) {
    for (let localX = 0; localX < plan.oriented.width; localX += 1) {
      const mapped = mapOrientedExifPixelToStored(plan.oriented.x + localX,
        plan.oriented.y + localY, plan.storageWidth, plan.storageHeight, plan.orientation);
      const sourceOffset = ((mapped.y - plan.stored.y) * plan.stored.width +
        mapped.x - plan.stored.x) * 4;
      const targetOffset = (localY * plan.oriented.width + localX) * 4;
      result[targetOffset] = storedPixels[sourceOffset];
      result[targetOffset + 1] = storedPixels[sourceOffset + 1];
      result[targetOffset + 2] = storedPixels[sourceOffset + 2];
      result[targetOffset + 3] = storedPixels[sourceOffset + 3];
    }
  }
  return result;
}

function assertSupported(orientation: number): void {
  if (!isSupportedF16ExifOrientation(orientation)) {
    throw new Error('F16 分块仅支持 EXIF 方向 1、3、6、8；镜像方向继续失败关闭');
  }
}

function assertStorageSize(width: number, height: number): void {
  if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0) {
    throw new Error('EXIF 存储尺寸无效');
  }
}

function assertRect(rect: ExifOrientationRect, width: number, height: number): void {
  if (!Number.isInteger(rect.x) || !Number.isInteger(rect.y) || !Number.isInteger(rect.width) ||
    !Number.isInteger(rect.height) || rect.x < 0 || rect.y < 0 || rect.width <= 0 || rect.height <= 0 ||
    rect.x + rect.width > width || rect.y + rect.height > height) {
    throw new Error('EXIF 正向区域越界');
  }
}
