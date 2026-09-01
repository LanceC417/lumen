import {
  FormatCompatibilityCamera, FormatCompatibilityItem, FormatCompatibilityModel, FormatCompatibilityStatus
} from '../../models/FormatCompatibility';
import { isReleasePhotoExtension } from '../import/PhotoImportPolicy';
import { CLIPBOARD_RENDERED_IMAGE_EXTENSIONS } from '../import/ClipboardImageFormatPolicy';
import { RAW_CANDIDATE_EXTENSIONS, rawReleaseCameraEvidence, rawReleaseReady } from '../raw/RawFormatPolicy';
import { describeExportPrecision } from '../render/ExportPrecisionMath';
import { workflowInputExtensions } from '../workflow/WorkflowAssetPreflightMath';
import { WorkflowAvailabilityService } from '../workflow/WorkflowAvailabilityService';

/**
 * 只读发布合同，不探测文件、不调用解码器、不修改功能门禁。
 * 候选后缀、设备可解码和产品已验证是不同层级；未知设备能力不能在这里升级成“支持”。
 */
export class FormatCompatibilityService {
  static snapshot(): FormatCompatibilityModel {
    const rawReady = rawReleaseReady();
    const workflow = WorkflowAvailabilityService.entry();
    const workflowExtensions = workflowInputExtensions();
    const cameras: FormatCompatibilityCamera[] = [];
    const evidence = rawReleaseCameraEvidence();
    for (let index = 0; index < evidence.length; index += 1) {
      cameras.push({ make: evidence[index].normalizedMake, model: evidence[index].normalizedModel });
    }
    const tiff = describeExportPrecision('TIFF', 8);
    const workflowStatus: FormatCompatibilityStatus = workflow.canStart ? 'conditional' : 'unavailable';
    const rawStatus: FormatCompatibilityStatus = rawReady && cameras.length > 0 ? 'conditional' : 'unverified';
    return {
      rawReleaseReady: rawReady,
      verifiedCameras: cameras,
      requiresAdobeCameraRaw: false,
      sections: [
        {
          id: 'photos', title: '普通照片', note: '从图库、文件或单张系统分享打开的格式限制相同。',
          items: [
            FormatCompatibilityService.item('photo-jpeg-png', 'JPEG / PNG',
              isReleasePhotoExtension('jpg') && isReleasePhotoExtension('jpeg') && isReleasePhotoExtension('png')
                ? 'available' : 'unavailable',
              '可以打开；文件须完整、可读取，并能由当前设备解码。'),
            FormatCompatibilityService.item('photo-tiff-heif', 'TIFF / HEIF / HEIC',
              FormatCompatibilityService.photoStatus(['tif', 'tiff', 'heif', 'heic']),
              '可从图库或文件打开；具体 HEIF/HEIC 编码及 TIFF 位深仍取决于当前设备解码器。'),
            FormatCompatibilityService.item('photo-webp-gif-bmp', 'WebP / GIF / BMP',
              FormatCompatibilityService.photoStatus(['webp', 'gif', 'bmp']),
              '可导入当前设备能解码的静态图像；GIF/WebP 动画只读取首帧，不保留原编码往返编辑。')
          ]
        },
        {
          id: 'clipboard', title: '剪贴板', note: '仅在用户主动粘贴并取得本机内容访问权限后处理。',
          items: [
            FormatCompatibilityService.item('clipboard-pixels', '系统像素图', 'conditional',
              '系统提供可读取的图片时，保存为 PNG 后编辑；粘贴预览图不等于打开 RAW 原片。'),
            FormatCompatibilityService.item('clipboard-uri', FormatCompatibilityService.labels(CLIPBOARD_RENDERED_IMAGE_EXTENSIONS),
              'conditional', '取决于当前设备能否读取和解码本地图片；动画只读取首帧。RAW 原片必须从文件入口打开。')
          ]
        },
        {
          id: 'workflows', title: '风光工作流',
          note: workflow.canStart
            ? '可选择下列图片进行处理；不同格式和拍摄场景的兼容性仍需进一步验证。'
            : '此版本暂不支持风光工作流。下列图片格式尚需完成兼容性验证。',
          items: [
            FormatCompatibilityService.item('workflow-input', FormatCompatibilityService.labels(workflowExtensions),
              workflowStatus, '图片须可解码并满足素材要求；HEIF、HEIC、TIFF 的不同编码方式及高位深保真仍需验证。'),
            FormatCompatibilityService.item('workflow-webp', 'WebP / GIF / BMP',
              workflowExtensions.indexOf('webp') >= 0 ? workflowStatus : 'unavailable',
              '可在当前设备完成解码后加入工作流；动画仅使用首帧，不保留动画时序。'),
            FormatCompatibilityService.item('workflow-share', '多张系统分享', workflowStatus,
              '多张分享按工作流格式接收；单张分享执行与图库、文件入口相同的普通照片格式校验。')
          ]
        },
        {
          id: 'export', title: '导出', note: '文件容器位深不等于编辑过程中保留的有效精度。',
          items: [
            FormatCompatibilityService.item('export-jpeg-png', 'JPEG / PNG', 'available',
              '普通成片导出为 8 位/通道；PNG 可保留透明背景，JPEG 合成为不透明背景。'),
            FormatCompatibilityService.item('export-tiff', 'TIFF', 'available',
              `${tiff.containerBitsPerChannel} 位容器，当前有效精度 ${tiff.effectiveBitsPerChannel} 位；内嵌 sRGB，不会恢复已丢失的色阶。`),
            FormatCompatibilityService.item('export-other', 'DNG / WebP / HEIF', 'unavailable',
              '当前没有这些格式的成片编码出口；保存项目也不会把图像转换成 RAW。'),
            FormatCompatibilityService.item('export-gallery', '系统图库与分享', 'conditional',
              '以系统实际接收结果为准；TIFF 图库保存及外部应用兼容性尚未完成验证，建议保存到文件。'),
            FormatCompatibilityService.item('gallery-in-place', '图库原位非破坏保存', 'unavailable',
              '当前保存的是 Lumen 项目；存入图库会新建副本。尚不支持更新图库原照片并由图库保留可恢复的调整参数。'),
            FormatCompatibilityService.item('export-workflow', 'PNG 序列 / MP4 / PFM', workflowStatus,
              '工作流提供 PNG 成片与延时序列；MP4 依赖系统 H.264 编码器；HDR 32F 分支另有 PFM 数据，不是普通 RAW 或 TIFF 导出。')
          ]
        },
        {
          id: 'raw', title: 'RAW 与相机', note: 'Lumen 不需要安装 Adobe Camera Raw。文件扩展名不能代表相机兼容性已经验证。',
          items: [
            FormatCompatibilityService.item('raw-development', 'RAW 显影', rawStatus,
              (rawReady && cameras.length > 0 ? '已验证列表内的相机；其他机型仍会由 LibRaw 0.22.2 尝试解码。'
                : rawReady
                  ? '已启用 LibRaw 0.22.2 真实显影引擎；目前还没有机型完成 Lumen 样片与色彩标定，因此仅标记为“待验证”。'
                  : '当前安装包未提供 RAW 显影引擎。') +
                '显影把 RAW 传感器数据转换为图像，再调整颜色与亮度并输出 JPEG 或 PNG；原始 RAW 文件保持不变。'),
            FormatCompatibilityService.item('raw-candidates', FormatCompatibilityService.labels(RAW_CANDIDATE_EXTENSIONS), rawStatus,
              '这些是 LibRaw 的候选 RAW 容器；扩展名只代表会进入显影，最终是否可用由相机型号、文件结构和实际解码结果决定。'),
            FormatCompatibilityService.item('raw-cameras', '已验证相机', cameras.length > 0 ? 'conditional' : 'unverified',
              cameras.length > 0 ? '列表仅包含在 Lumen 中完成相机、色彩和设备验证的型号。'
                : '当前没有已验证相机型号；其他软件支持某台相机，不代表 Lumen 已经支持。')
          ]
        }
      ]
    };
  }

  private static item(id: string, label: string, status: FormatCompatibilityStatus,
    detail: string): FormatCompatibilityItem {
    return { id, label, status, detail };
  }

  private static photoStatus(extensions: string[]): FormatCompatibilityStatus {
    return extensions.every((extension: string): boolean => isReleasePhotoExtension(extension))
      ? 'conditional' : 'unavailable';
  }

  private static labels(extensions: readonly string[]): string {
    const names: string[] = [];
    for (let index = 0; index < extensions.length; index += 1) {
      const extension = extensions[index];
      const label = extension === 'jpg' || extension === 'jpeg' ? 'JPEG' :
        extension === 'tif' || extension === 'tiff' ? 'TIFF' : extension === 'webp' ? 'WebP' : extension.toUpperCase();
      if (names.indexOf(label) < 0) names.push(label);
    }
    return names.join(' / ');
  }
}
