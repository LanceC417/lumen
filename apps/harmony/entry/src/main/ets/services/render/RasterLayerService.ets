import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { drawing } from '@kit.ArkGraphics2D';
import {
  alignedLineX,
  createArrowGeometry,
  GeneralTextStyle,
  measureSpacedLine,
  normalizeGeneralTextStyle
} from '../editor/GeneralLayerMath';

const ASSET_DIRECTORY_NAME: string = 'lumen-assets';
const MIN_FONT_SIZE: number = 8;
const MAX_FONT_SIZE: number = 240;
const MAX_TEXT_LENGTH: number = 512;
const MAX_TEXT_LINES: number = 16;
const MIN_RASTER_SIZE: number = 1;
const MAX_RASTER_SIZE: number = 4096;

export interface TextRasterSpec {
  content: string;
  fontSize: number;
  color: string;
  fontFamily?: string;
  fontUri?: string;
  fontSource?: string;
  fontWeight: string;
  alignment: string;
  letterSpacing: number;
  lineHeight: number;
  shadowEnabled: boolean;
  shadowColor: string;
  shadowBlur: number;
  shadowOffsetX: number;
  shadowOffsetY: number;
}

export interface ShapeRasterSpec {
  shapeType: string;
  fillColor: string;
  width: number;
  height: number;
  strokeColor: string;
  strokeWidth: number;
}

export interface RasterAssetResult {
  assetUri: string;
  width: number;
  height: number;
}

interface RgbaColor {
  alpha: number;
  red: number;
  green: number;
  blue: number;
}

/**
 * 通用图层的真实像素栅格器。
 *
 * 每次创建或更新都生成一个新的、带透明通道的 PNG。它不会覆盖旧 URI，
 * 因而复制图层共享旧资产时不会被另一图层的再次编辑意外改写。
 */
export class RasterLayerService {
  static async rasterizeText(context: common.Context, spec: TextRasterSpec): Promise<RasterAssetResult> {
    RasterLayerService.assertTextSpec(spec);
    const lines = spec.content.split('\n');
    if (lines.length > MAX_TEXT_LINES) {
      throw new Error(`文字最多支持 ${MAX_TEXT_LINES} 行`);
    }

    const font = new drawing.Font();
    font.setSize(spec.fontSize);
    font.enableSubpixel(true);
    RasterLayerService.applyTypeface(font, spec.fontUri);
    const style = normalizeGeneralTextStyle(
      spec.fontWeight,
      spec.alignment,
      spec.letterSpacing,
      spec.lineHeight,
      spec.shadowBlur,
      spec.shadowOffsetX,
      spec.shadowOffsetY
    );
    font.enableEmbolden(style.fontWeight === 'bold');
    const shadowPadding = spec.shadowEnabled
      ? Math.ceil(style.shadowBlur * 2 + Math.max(Math.abs(style.shadowOffsetX), Math.abs(style.shadowOffsetY)))
      : 0;
    const padding = Math.max(8, Math.ceil(spec.fontSize * 0.3)) + shadowPadding;
    const lineHeight = Math.ceil(spec.fontSize * style.lineHeight);
    const lineWidths: number[] = [];
    let measuredWidth = 0;
    for (let index = 0; index < lines.length; index += 1) {
      const lineWidth = RasterLayerService.measureTextLine(font, lines[index], style.letterSpacing);
      lineWidths.push(lineWidth);
      measuredWidth = Math.max(measuredWidth, Math.ceil(lineWidth));
    }
    const width = Math.max(1, measuredWidth + padding * 2);
    const height = Math.max(1, lineHeight * lines.length + padding * 2);
    RasterLayerService.assertRasterSize(width, height, '文字');

    const pixelMap = await RasterLayerService.createTransparentPixelMap(width, height);
    try {
      const canvas = new drawing.Canvas(pixelMap);
      const brush = new drawing.Brush();
      const color = RasterLayerService.parseColor(spec.color);
      brush.setColor(color.alpha, color.red, color.green, color.blue);
      if (spec.shadowEnabled && style.shadowBlur > 0) {
        const shadowColor = RasterLayerService.parseColor(spec.shadowColor);
        brush.setShadowLayer(drawing.ShadowLayer.create(
          Math.max(0.1, style.shadowBlur),
          style.shadowOffsetX,
          style.shadowOffsetY,
          shadowColor
        ));
      }
      canvas.attachBrush(brush);
      for (let index = 0; index < lines.length; index += 1) {
        const line = lines[index];
        if (line === '') {
          continue;
        }
        const lineX = alignedLineX(style.alignment, measuredWidth, lineWidths[index], padding);
        const lineY = padding + spec.fontSize + lineHeight * index;
        if (spec.shadowEnabled && style.shadowBlur === 0) {
          const shadowBrush = new drawing.Brush();
          const shadowColor = RasterLayerService.parseColor(spec.shadowColor);
          shadowBrush.setColor(shadowColor.alpha, shadowColor.red, shadowColor.green, shadowColor.blue);
          canvas.detachBrush();
          canvas.attachBrush(shadowBrush);
          RasterLayerService.drawTextLine(
            canvas,
            font,
            line,
            lineX + style.shadowOffsetX,
            lineY + style.shadowOffsetY,
            style.letterSpacing,
            style.fontWeight === 'medium'
          );
          canvas.detachBrush();
          canvas.attachBrush(brush);
        }
        RasterLayerService.drawTextLine(
          canvas,
          font,
          line,
          lineX,
          lineY,
          style.letterSpacing,
          style.fontWeight === 'medium'
        );
      }
      canvas.detachBrush();
      const assetUri = await RasterLayerService.packPixelMap(context, pixelMap, 'text');
      return { assetUri, width, height };
    } catch (error) {
      throw RasterLayerService.asRasterError(error as Error, '无法生成文字图层');
    } finally {
      try {
        await pixelMap.release();
      } catch (_error) {
      }
    }
  }

  static async rasterizeShape(context: common.Context, spec: ShapeRasterSpec): Promise<RasterAssetResult> {
    RasterLayerService.assertShapeSpec(spec);
    const width = Math.round(spec.width);
    const height = Math.round(spec.height);
    const pixelMap = await RasterLayerService.createTransparentPixelMap(width, height);
    try {
      const canvas = new drawing.Canvas(pixelMap);
      const inset = Math.max(0, spec.strokeWidth / 2);
      if (spec.shapeType === 'rectangle' || spec.shapeType === 'circle') {
        const fill = RasterLayerService.parseColor(spec.fillColor);
        if (fill.alpha > 0) {
          const brush = new drawing.Brush();
          brush.setColor(fill.alpha, fill.red, fill.green, fill.blue);
          canvas.attachBrush(brush);
          if (spec.shapeType === 'circle') {
            canvas.drawOval({ left: inset, top: inset, right: width - inset, bottom: height - inset });
          } else {
            canvas.drawRect(inset, inset, width - inset, height - inset);
          }
          canvas.detachBrush();
        }
      }
      if (spec.strokeWidth > 0) {
        const stroke = RasterLayerService.parseColor(spec.strokeColor);
        if (stroke.alpha > 0) {
          const pen = new drawing.Pen();
          pen.setAntiAlias(true);
          pen.setStrokeWidth(spec.strokeWidth);
          pen.setColor(stroke.alpha, stroke.red, stroke.green, stroke.blue);
          canvas.attachPen(pen);
          if (spec.shapeType === 'circle') {
            canvas.drawOval({ left: inset, top: inset, right: width - inset, bottom: height - inset });
          } else if (spec.shapeType === 'rectangle') {
            canvas.drawRect(inset, inset, width - inset, height - inset);
          } else if (spec.shapeType === 'line') {
            canvas.drawLine(inset, height / 2, width - inset, height / 2);
          } else {
            const arrow = createArrowGeometry(width, height, spec.strokeWidth);
            canvas.drawLine(arrow.startX, arrow.startY, arrow.endX, arrow.endY);
            canvas.drawLine(arrow.endX, arrow.endY, arrow.headLeftX, arrow.headLeftY);
            canvas.drawLine(arrow.endX, arrow.endY, arrow.headRightX, arrow.headRightY);
          }
          canvas.detachPen();
        }
      }
      const assetUri = await RasterLayerService.packPixelMap(context, pixelMap, 'shape');
      return { assetUri, width, height };
    } catch (error) {
      throw RasterLayerService.asRasterError(error as Error, '无法生成形状图层');
    } finally {
      try {
        await pixelMap.release();
      } catch (_error) {
      }
    }
  }

  private static async createTransparentPixelMap(width: number, height: number): Promise<image.PixelMap> {
    const pixels = new ArrayBuffer(width * height * 4);
    return image.createPixelMap(pixels, {
      size: { width, height },
      srcPixelFormat: image.PixelMapFormat.RGBA_8888,
      pixelFormat: image.PixelMapFormat.RGBA_8888,
      editable: true,
      alphaType: image.AlphaType.UNPREMUL
    });
  }

  private static async packPixelMap(context: common.Context, pixelMap: image.PixelMap,
    prefix: string): Promise<string> {
    const directory = `${context.filesDir}/${ASSET_DIRECTORY_NAME}`;
    if (!fileIo.accessSync(directory)) {
      fileIo.mkdirSync(directory);
    }
    const path = RasterLayerService.createAvailablePath(directory, prefix);
    let packer: image.ImagePacker | undefined = undefined;
    let target: fileIo.File | undefined = undefined;
    try {
      target = fileIo.openSync(path, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      packer = image.createImagePacker();
      await packer.packToFile(pixelMap, target.fd, { format: 'image/png', quality: 100 });
      fileIo.fsyncSync(target.fd);
      const stat = fileIo.statSync(path);
      if (stat.size <= 0) {
        throw new Error('生成的 PNG 文件为空');
      }
      return path;
    } catch (error) {
      if (fileIo.accessSync(path)) {
        try {
          fileIo.unlinkSync(path);
        } catch (_cleanupError) {
        }
      }
      throw RasterLayerService.asRasterError(error as Error, '无法写入图层像素文件');
    } finally {
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_error) {
        }
      }
      if (packer !== undefined) {
        try {
          await packer.release();
        } catch (_error) {
        }
      }
    }
  }

  private static createAvailablePath(directory: string, prefix: string): string {
    const base = `${directory}/${prefix}-${Date.now()}`;
    let path = `${base}.png`;
    let suffix = 1;
    while (fileIo.accessSync(path)) {
      path = `${base}-${suffix}.png`;
      suffix += 1;
    }
    return path;
  }

  private static assertTextSpec(spec: TextRasterSpec): void {
    if (spec.content.trim() === '') {
      throw new Error('文字内容不能为空');
    }
    if (spec.content.length > MAX_TEXT_LENGTH) {
      throw new Error(`文字最多支持 ${MAX_TEXT_LENGTH} 个字符`);
    }
    if (!Number.isFinite(spec.fontSize) || spec.fontSize < MIN_FONT_SIZE || spec.fontSize > MAX_FONT_SIZE) {
      throw new Error(`字号范围为 ${MIN_FONT_SIZE} 到 ${MAX_FONT_SIZE}`);
    }
    RasterLayerService.parseColor(spec.color);
    RasterLayerService.parseColor(spec.shadowColor);
    if (spec.fontSource !== undefined && spec.fontSource !== 'default' &&
      spec.fontSource !== 'system' && spec.fontSource !== 'imported') {
      throw new Error('字体来源无效');
    }
    if (spec.fontSource !== undefined && spec.fontSource !== 'default' &&
      (spec.fontUri === undefined || spec.fontUri.trim() === '')) {
      throw new Error('所选字体文件不可用，请重新选择字体');
    }
    normalizeGeneralTextStyle(
      spec.fontWeight,
      spec.alignment,
      spec.letterSpacing,
      spec.lineHeight,
      spec.shadowBlur,
      spec.shadowOffsetX,
      spec.shadowOffsetY
    );
  }

  private static assertShapeSpec(spec: ShapeRasterSpec): void {
    if (spec.shapeType !== 'rectangle' && spec.shapeType !== 'circle' &&
      spec.shapeType !== 'line' && spec.shapeType !== 'arrow') {
      throw new Error('仅支持矩形、圆形、线和箭头');
    }
    RasterLayerService.assertRasterSize(spec.width, spec.height, '形状');
    if (Math.floor(spec.width) !== spec.width || Math.floor(spec.height) !== spec.height) {
      throw new Error('形状尺寸必须是整数像素');
    }
    RasterLayerService.parseColor(spec.fillColor);
    RasterLayerService.parseColor(spec.strokeColor);
    if (!Number.isFinite(spec.strokeWidth) || spec.strokeWidth < 0 || spec.strokeWidth > 128) {
      throw new Error('描边宽度范围为 0 到 128');
    }
    if ((spec.shapeType === 'line' || spec.shapeType === 'arrow') && spec.strokeWidth <= 0) {
      throw new Error('线和箭头必须设置大于 0 的线宽');
    }
  }

  private static measureTextLine(font: drawing.Font, line: string, letterSpacing: number): number {
    if (line === '') {
      return 0;
    }
    if (letterSpacing === 0) {
      return font.measureText(line, drawing.TextEncoding.TEXT_ENCODING_UTF8);
    }
    const widths: number[] = [];
    for (let index = 0; index < line.length; index += 1) {
      widths.push(font.measureText(line.charAt(index), drawing.TextEncoding.TEXT_ENCODING_UTF8));
    }
    return measureSpacedLine(widths, letterSpacing);
  }

  private static applyTypeface(font: drawing.Font, fontUri?: string): void {
    if (fontUri === undefined || fontUri.trim() === '') {
      return;
    }
    const normalizedUri = fontUri.trim();
    if (!fileIo.accessSync(normalizedUri)) {
      throw new Error('所选字体已不可用，请重新选择或导入字体');
    }
    try {
      const typeface = drawing.Typeface.makeFromFile(normalizedUri);
      if (typeface.getFamilyName().trim() === '') {
        throw new Error('字体族名称为空');
      }
      font.setTypeface(typeface);
    } catch (_error) {
      throw new Error('所选字体无法加载，请重新选择 TTF / OTF 字体');
    }
  }

  private static drawTextLine(canvas: drawing.Canvas, font: drawing.Font, line: string,
    x: number, y: number, letterSpacing: number, mediumWeight: boolean): void {
    if (letterSpacing === 0) {
      const blob = drawing.TextBlob.makeFromString(line, font, drawing.TextEncoding.TEXT_ENCODING_UTF8);
      canvas.drawTextBlob(blob, x, y);
      if (mediumWeight) {
        canvas.drawTextBlob(blob, x + 0.35, y);
      }
      return;
    }
    let cursorX = x;
    for (let index = 0; index < line.length; index += 1) {
      const glyph = line.charAt(index);
      const blob = drawing.TextBlob.makeFromString(glyph, font, drawing.TextEncoding.TEXT_ENCODING_UTF8);
      canvas.drawTextBlob(blob, cursorX, y);
      if (mediumWeight) {
        canvas.drawTextBlob(blob, cursorX + 0.35, y);
      }
      cursorX += font.measureText(glyph, drawing.TextEncoding.TEXT_ENCODING_UTF8) + letterSpacing;
    }
  }

  private static assertRasterSize(width: number, height: number, label: string): void {
    if (!Number.isFinite(width) || !Number.isFinite(height) || width < MIN_RASTER_SIZE || height < MIN_RASTER_SIZE ||
      width > MAX_RASTER_SIZE || height > MAX_RASTER_SIZE) {
      throw new Error(`${label}像素尺寸超出 ${MIN_RASTER_SIZE} 到 ${MAX_RASTER_SIZE} 的范围`);
    }
  }

  private static parseColor(value: string): RgbaColor {
    if (!value.startsWith('#') || (value.length !== 7 && value.length !== 9)) {
      throw new Error('颜色格式应为 #RRGGBB 或 #AARRGGBB');
    }
    if (value.length === 7) {
      return {
        alpha: 255,
        red: RasterLayerService.parseHexPair(value, 1),
        green: RasterLayerService.parseHexPair(value, 3),
        blue: RasterLayerService.parseHexPair(value, 5)
      };
    }
    return {
      alpha: RasterLayerService.parseHexPair(value, 1),
      red: RasterLayerService.parseHexPair(value, 3),
      green: RasterLayerService.parseHexPair(value, 5),
      blue: RasterLayerService.parseHexPair(value, 7)
    };
  }

  private static parseHexPair(value: string, offset: number): number {
    const high = RasterLayerService.parseHexDigit(value.charCodeAt(offset));
    const low = RasterLayerService.parseHexDigit(value.charCodeAt(offset + 1));
    if (high < 0 || low < 0) {
      throw new Error('颜色包含无效的十六进制字符');
    }
    return high * 16 + low;
  }

  private static parseHexDigit(code: number): number {
    if (code >= 48 && code <= 57) {
      return code - 48;
    }
    if (code >= 65 && code <= 70) {
      return code - 55;
    }
    if (code >= 97 && code <= 102) {
      return code - 87;
    }
    return -1;
  }

  private static asRasterError(error: Error, fallback: string): Error {
    return new Error(error.message === '' ? fallback : `${fallback}：${error.message}`);
  }
}

// render 子系统的公共入口；保持预览服务处于正式编译图中，避免未接 UI 前失去 ArkTS 校验。
export {
  AdjustmentPreviewError,
  AdjustmentPreviewResult,
  AdjustmentPreviewService,
  AdjustmentPreviewToken
} from './AdjustmentPreviewService';

export {
  LocalRepairCancelToken,
  LocalRepairCapability,
  LocalRepairError,
  LocalRepairPixelMapResult,
  LocalRepairService
} from '../editor/LocalRepairService';

export {
  LocalRepairDocumentCancelToken,
  LocalRepairDocumentCapability,
  LocalRepairDocumentError,
  LocalRepairDocumentPhase,
  LocalRepairDocumentProbe,
  LocalRepairDocumentProgress,
  LocalRepairDocumentProgressHandler,
  LocalRepairDocumentRequest,
  LocalRepairDocumentResult,
  LocalRepairDocumentService
} from '../editor/LocalRepairDocumentService';
