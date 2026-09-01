export interface ExportGeometryDraft {
  widthText: string;
  heightText: string;
}

export const GEOMETRY_EXPORT_WARNING_PIXELS = 32_000_000;

/** 弹窗只做保守预告；真实栅格仍由导出服务在分配像素前按图层精确检查。 */
export function geometryExportWarningVisible(draft: ExportGeometryDraft, documentWidth: number,
  documentHeight: number, hasGeometryAdjustment: boolean): boolean {
  if (!hasGeometryAdjustment || documentWidth <= 0 || documentHeight <= 0) return false;
  const requestedWidth = Number(draft.widthText);
  const requestedHeight = Number(draft.heightText);
  const width = Number.isFinite(requestedWidth) && requestedWidth > 0 ? requestedWidth :
    (Number.isFinite(requestedHeight) && requestedHeight > 0
      ? Math.max(1, Math.round(requestedHeight * documentWidth / documentHeight)) : documentWidth);
  const height = Number.isFinite(requestedHeight) && requestedHeight > 0 ? requestedHeight :
    (Number.isFinite(requestedWidth) && requestedWidth > 0
      ? Math.max(1, Math.round(requestedWidth * documentHeight / documentWidth)) : documentHeight);
  return width * height > GEOMETRY_EXPORT_WARNING_PIXELS;
}
