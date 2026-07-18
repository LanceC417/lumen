import { common } from '@kit.AbilityKit';
import { UIContext } from '@kit.ArkUI';
import { fileIo, picker } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { util } from '@kit.ArkTS';
import { FeedbackAttachmentUpload } from '../../contracts/LumenContracts';
import {
  isJpegAttachment,
  isPngAttachment,
  MAX_FEEDBACK_ATTACHMENTS,
  MAX_FEEDBACK_DIAGNOSTIC_BYTES,
  MAX_FEEDBACK_IMAGE_BYTES,
  sanitizeFeedbackAttachmentFileName,
  validateFeedbackAttachments
} from './FeedbackAttachmentMath';

const FEEDBACK_IMAGE_FILTER = '反馈图片|jpg,jpeg,png';

/**
 * 反馈附件只在用户主动点击截图、诊断或选择图片时创建。服务不会遍历项目目录、
 * 读取原片或自动抓取日志；调用方应把最终附件清单展示给用户后再随反馈提交。
 */
export class FeedbackAttachmentService {
  static async pickImages(context: common.Context): Promise<FeedbackAttachmentUpload[]> {
    const options = new picker.DocumentSelectOptions();
    options.fileSuffixFilters = [FEEDBACK_IMAGE_FILTER];
    options.maxSelectNumber = MAX_FEEDBACK_ATTACHMENTS;
    const uris = await new picker.DocumentViewPicker(context).select(options);
    const attachments: FeedbackAttachmentUpload[] = [];
    for (let index = 0; index < uris.length; index += 1) {
      attachments.push(FeedbackAttachmentService.readImageAttachment(uris[index]));
    }
    validateFeedbackAttachments(attachments);
    return attachments;
  }

  /** 捕获指定 ArkUI 组件；调用方必须传入已经设置 `.id(...)` 的当前应用根容器。 */
  static async captureComponent(
    uiContext: UIContext,
    componentId: string,
    displayName: string = 'Lumen-当前界面.jpg'
  ): Promise<FeedbackAttachmentUpload> {
    if (componentId.trim() === '') {
      throw new Error('无法定位要截图的应用界面');
    }
    let pixelMap: image.PixelMap | undefined = undefined;
    let packer: image.ImagePacker | undefined = undefined;
    try {
      pixelMap = await uiContext.getComponentSnapshot().get(componentId, {
        waitUntilRenderFinished: true
      });
      packer = image.createImagePacker();
      const buffer = await packer.packToData(pixelMap, {
        format: 'image/jpeg',
        quality: 80,
        needsPackProperties: false
      });
      const bytes = new Uint8Array(buffer);
      if (!isJpegAttachment(bytes)) {
        throw new Error('应用截图编码失败');
      }
      if (bytes.byteLength > MAX_FEEDBACK_IMAGE_BYTES) {
        throw new Error('应用截图超过 5 MiB，请改用裁剪后的图片');
      }
      const attachment: FeedbackAttachmentUpload = {
        clientAttachmentId: FeedbackAttachmentService.createClientId(),
        kind: 'screenshot',
        fileName: sanitizeFeedbackAttachmentFileName(displayName, 'Lumen-当前界面.jpg'),
        mediaType: 'image/jpeg',
        byteLength: bytes.byteLength,
        dataBase64: new util.Base64Helper().encodeToStringSync(bytes)
      };
      validateFeedbackAttachments([attachment]);
      return attachment;
    } finally {
      if (packer !== undefined) {
        try {
          await packer.release();
        } catch (_error) {
        }
      }
      if (pixelMap !== undefined) {
        try {
          await pixelMap.release();
        } catch (_error) {
        }
      }
    }
  }

  /** summary 必须是 UI 已向用户展示并由用户确认的最小诊断摘要。 */
  static createDiagnosticAttachment(summary: string): FeedbackAttachmentUpload {
    const normalized = summary.trim();
    if (normalized === '') {
      throw new Error('诊断摘要为空');
    }
    const bytes = new util.TextEncoder('utf-8').encodeInto(`${normalized}\n`);
    if (bytes.byteLength > MAX_FEEDBACK_DIAGNOSTIC_BYTES) {
      throw new Error('诊断摘要超过 128 KiB');
    }
    const attachment: FeedbackAttachmentUpload = {
      clientAttachmentId: FeedbackAttachmentService.createClientId(),
      kind: 'diagnostic',
      fileName: 'Lumen-诊断摘要.txt',
      mediaType: 'text/plain',
      byteLength: bytes.byteLength,
      dataBase64: new util.Base64Helper().encodeToStringSync(bytes)
    };
    validateFeedbackAttachments([attachment]);
    return attachment;
  }

  static combine(
    current: FeedbackAttachmentUpload[],
    additions: FeedbackAttachmentUpload[]
  ): FeedbackAttachmentUpload[] {
    const next: FeedbackAttachmentUpload[] = [];
    for (let index = 0; index < current.length; index += 1) {
      next.push(current[index]);
    }
    for (let index = 0; index < additions.length; index += 1) {
      next.push(additions[index]);
    }
    validateFeedbackAttachments(next);
    return next;
  }

  private static readImageAttachment(uri: string): FeedbackAttachmentUpload {
    let source: fileIo.File | undefined = undefined;
    try {
      source = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      const metadata = fileIo.statSync(source.fd);
      if (metadata.size < 1 || metadata.size > MAX_FEEDBACK_IMAGE_BYTES) {
        throw new Error('所选图片必须小于 5 MiB');
      }
      const buffer = new ArrayBuffer(metadata.size);
      const bytesRead = fileIo.readSync(source.fd, buffer, { offset: 0, length: metadata.size });
      if (bytesRead !== metadata.size) {
        throw new Error('所选图片没有完整读取');
      }
      const bytes = new Uint8Array(buffer);
      let mediaType: 'image/jpeg' | 'image/png';
      let fallbackName: string;
      if (isPngAttachment(bytes)) {
        mediaType = 'image/png';
        fallbackName = '反馈图片.png';
      } else if (isJpegAttachment(bytes)) {
        mediaType = 'image/jpeg';
        fallbackName = '反馈图片.jpg';
      } else {
        throw new Error('所选文件不是有效的 JPEG 或 PNG 图片');
      }
      const attachment: FeedbackAttachmentUpload = {
        clientAttachmentId: FeedbackAttachmentService.createClientId(),
        kind: 'image',
        fileName: sanitizeFeedbackAttachmentFileName(
          FeedbackAttachmentService.fileNameFromUri(uri),
          fallbackName
        ),
        mediaType,
        byteLength: bytes.byteLength,
        dataBase64: new util.Base64Helper().encodeToStringSync(bytes)
      };
      validateFeedbackAttachments([attachment]);
      return attachment;
    } finally {
      if (source !== undefined) {
        try {
          fileIo.closeSync(source);
        } catch (_error) {
        }
      }
    }
  }

  private static fileNameFromUri(uri: string): string {
    const clean = uri.split('?')[0].split('#')[0];
    const segments = clean.split('/');
    const last = segments.length === 0 ? '' : segments[segments.length - 1];
    try {
      return decodeURIComponent(last);
    } catch (_error) {
      return last;
    }
  }

  private static createClientId(): string {
    return `client_${util.generateRandomUUID().replace(/-/g, '')}`;
  }
}
