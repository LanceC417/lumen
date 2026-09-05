import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { EditorSession } from '../../models/EditorSession';
import { CanvasExportService } from './CanvasExportService';

const PREVIEW_DIRECTORY_NAME: string = 'lumen-canvas-previews';
const PNG_SIGNATURE: number[] = [137, 80, 78, 71, 13, 10, 26, 10];
// 逻辑编辑工作区的比例；只在文档尺寸缺失或非法时作为回落，不再作为编码比例。
const LOGICAL_CANVAS_ASPECT: number = 1.5;

export interface CanvasCompositePreviewToken {
  version: number;
  requestId: number;
  cancelled: boolean;
}

export interface CanvasCompositePreviewResult {
  uri: string;
  width: number;
  height: number;
  version: number;
}

export class CanvasCompositePreviewError extends Error {
  code: string;

  constructor(code: string, message: string) {
    super(message);
    this.name = 'CanvasCompositePreviewError';
    this.code = code;
  }
}

/**
 * 用最终导出器生成低分辨率画布预览，保证图层组、调整图层、蒙版、混合模式和几何变换
 * 在编辑画布与成片中使用完全相同的像素语义。请求采用版本令牌；过期任务不会覆盖新预览。
 */
export class CanvasCompositePreviewService {
  private static requestCounter: number = 0;
  private static latestRequestId: number = 0;

  static createToken(version: number): CanvasCompositePreviewToken {
    if (!Number.isFinite(version) || version < 0) {
      throw new CanvasCompositePreviewError('INVALID_VERSION', '画布预览版本无效');
    }
    CanvasCompositePreviewService.requestCounter += 1;
    CanvasCompositePreviewService.latestRequestId = CanvasCompositePreviewService.requestCounter;
    return {
      version: Math.round(version),
      requestId: CanvasCompositePreviewService.requestCounter,
      cancelled: false
    };
  }

  static cancel(token: CanvasCompositePreviewToken): void {
    token.cancelled = true;
  }

  /** 文档比例是展示与编码共用的唯一事实；缺失或异常尺寸回落到逻辑工作区 3:2。 */
  private static documentAspect(session: EditorSession): number {
    if (session === undefined || session.document === undefined) return LOGICAL_CANVAS_ASPECT;
    const width = session.document.width;
    const height = session.document.height;
    if (!Number.isFinite(width) || !Number.isFinite(height) || width <= 0 || height <= 0) {
      return LOGICAL_CANVAS_ASPECT;
    }
    return Math.max(0.05, Math.min(20, width / height));
  }

  static async render(
    context: common.Context,
    session: EditorSession,
    targetWidth: number,
    token: CanvasCompositePreviewToken
  ): Promise<CanvasCompositePreviewResult> {
    const requestedWidth = Math.max(320, Math.min(1600, Math.round(targetWidth)));
    // 合成栅格必须使用文档真实宽高比。导出器的 documentRect 只是采样范围，不会在
    // 输出缓冲里补信箱留白；此前固定 2:3 会把方图和竖幅直接压成 3:2。信箱留白由
    // 展示层按同一份文档矩形放置，编码结果保持“一个文档像素对一个预览像素”。
    const aspect = CanvasCompositePreviewService.documentAspect(session);
    const width = aspect >= 1 ? requestedWidth : Math.max(1, Math.round(requestedWidth * aspect));
    const height = aspect >= 1
      ? Math.max(1, Math.round(requestedWidth / aspect)) : requestedWidth;
    const requestId = token.requestId;
    const directory = CanvasCompositePreviewService.directory(context);
    const baseName = `canvas-v${token.version}-${Date.now()}-${requestId}`;
    const temporaryPath = `${directory}/${baseName}.tmp.png`;
    const finalPath = `${directory}/${baseName}.png`;

    try {
      CanvasCompositePreviewService.assertCurrent(token);
      // 目录检查/创建也属于本次渲染的失败边界，不能绕过统一错误与清理路径。
      CanvasCompositePreviewService.ensureDirectory(context);
      await CanvasExportService.renderCanvas(
        session,
        temporaryPath,
        {
          format: 'PNG',
          quality: 100,
          width,
          height,
          transparentBackground: true,
          backgroundColor: '#00000000',
          metadataPolicy: '移除全部信息'
        },
        (): void => CanvasCompositePreviewService.assertCurrent(token),
        (): boolean => token.cancelled || token.requestId !== CanvasCompositePreviewService.latestRequestId,
        context
      );
      CanvasCompositePreviewService.assertCurrent(token);
      CanvasCompositePreviewService.verifyPng(temporaryPath);
      fileIo.moveFileSync(temporaryPath, finalPath, 0);
      CanvasCompositePreviewService.assertCurrent(token);
      // 完成编码不等于页面接受结果；旧的已显示文件由发布方确认替换后再清理。
      return { uri: finalPath, width, height, version: token.version };
    } catch (error) {
      CanvasCompositePreviewService.removeFileIfPresent(temporaryPath);
      CanvasCompositePreviewService.removeFileIfPresent(finalPath);
      if ((error as CanvasCompositePreviewError).code !== undefined) {
        throw error as CanvasCompositePreviewError;
      }
      const message = (error as Error).message;
      throw new CanvasCompositePreviewError(
        'RENDER_FAILED',
        message === '' ? '无法生成画布预览' : message
      );
    }
  }

  static clearCache(context: common.Context): number {
    // 清缓存也使仍在解码/编码的任务失效，防止其稍后重新发布已清理项目的画面。
    CanvasCompositePreviewService.latestRequestId = ++CanvasCompositePreviewService.requestCounter;
    const directory = CanvasCompositePreviewService.directory(context);
    if (!fileIo.accessSync(directory)) {
      return 0;
    }
    const names = fileIo.listFileSync(directory);
    let removed = 0;
    for (let index = 0; index < names.length; index += 1) {
      if (CanvasCompositePreviewService.removeFileIfPresent(`${directory}/${names[index]}`)) {
        removed += 1;
      }
    }
    return removed;
  }

  static retainPublishedPreview(context: common.Context, previewPath: string): void {
    const directory = CanvasCompositePreviewService.directory(context);
    if (!previewPath.startsWith(`${directory}/`)) return;
    try {
      if (!fileIo.accessSync(previewPath)) return;
      CanvasCompositePreviewService.removeOtherPreviews(directory, previewPath);
    } catch (_error) {
      // 页面已接纳新帧；旧文件清理只能尽力完成，失败不能把成功预览倒置为失败。
    }
  }

  static discardUnpublishedPreview(result: CanvasCompositePreviewResult): void {
    if (/\/lumen-canvas-previews\/canvas-v[0-9]+-[0-9]+-[0-9]+\.png$/.test(result.uri)) {
      CanvasCompositePreviewService.removeFileIfPresent(result.uri);
    }
  }

  private static assertCurrent(token: CanvasCompositePreviewToken): void {
    if (token.cancelled) {
      throw new CanvasCompositePreviewError('CANCELLED', '画布预览已取消');
    }
    if (token.requestId !== CanvasCompositePreviewService.latestRequestId) {
      throw new CanvasCompositePreviewError('STALE_REQUEST', '画布预览请求已过期');
    }
  }

  private static directory(context: common.Context): string {
    return `${context.cacheDir}/${PREVIEW_DIRECTORY_NAME}`;
  }

  private static ensureDirectory(context: common.Context): string {
    const directory = CanvasCompositePreviewService.directory(context);
    if (!fileIo.accessSync(directory)) {
      fileIo.mkdirSync(directory);
    }
    return directory;
  }

  private static verifyPng(path: string): void {
    const stat = fileIo.statSync(path);
    if (stat.size <= PNG_SIGNATURE.length) {
      throw new CanvasCompositePreviewError('EMPTY_PREVIEW', '画布预览文件为空');
    }
    const file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
    try {
      const signature = new ArrayBuffer(PNG_SIGNATURE.length);
      const bytesRead = fileIo.readSync(file.fd, signature, { offset: 0, length: PNG_SIGNATURE.length });
      if (bytesRead !== PNG_SIGNATURE.length) {
        throw new CanvasCompositePreviewError('INVALID_PNG', '画布预览文件不完整');
      }
      const bytes = new Uint8Array(signature);
      for (let index = 0; index < PNG_SIGNATURE.length; index += 1) {
        if (bytes[index] !== PNG_SIGNATURE[index]) {
          throw new CanvasCompositePreviewError('INVALID_PNG', '画布预览编码校验失败');
        }
      }
    } finally {
      fileIo.closeSync(file);
    }
  }

  private static removeOtherPreviews(directory: string, keepPath: string): void {
    const names = fileIo.listFileSync(directory);
    for (let index = 0; index < names.length; index += 1) {
      const path = `${directory}/${names[index]}`;
      // 不触碰其他任务的临时文件，只回收本服务已完成但不再展示的预览。
      if (path !== keepPath && /^canvas-v[0-9]+-[0-9]+-[0-9]+\.png$/.test(names[index])) {
        CanvasCompositePreviewService.removeFileIfPresent(path);
      }
    }
  }

  private static removeFileIfPresent(path: string): boolean {
    if (path === '') {
      return false;
    }
    try {
      // accessSync 同样可能因权限/提供方异常抛错；清理不能覆盖原始渲染错误。
      if (!fileIo.accessSync(path)) return false;
      fileIo.unlinkSync(path);
      return true;
    } catch (_error) {
      return false;
    }
  }
}
