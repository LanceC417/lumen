/** 只翻译兼容性展示文案；支持状态与格式清单仍来自实际导入、导出和 RAW 合同。 */
export const LUMEN_COMPATIBILITY_TRANSLATIONS: Record<string, string> = {
  '图库原位非破坏保存': 'Non-destructive saving to the original gallery photo',
  '当前保存的是 Lumen 项目；存入图库会新建副本。尚不支持更新图库原照片并由图库保留可恢复的调整参数。':
    'Save currently stores a Lumen project. Saving to Gallery creates a copy; updating the original gallery photo with recoverable adjustments is not yet supported.',
  '普通照片': 'Photos',
  '从图库、文件或单张系统分享打开的格式限制相同。':
    'The same format limits apply to photos opened from the gallery, files, or a single-image system share.',
  '可以打开；文件须完整、可读取，并能由当前设备解码。':
    'Can be opened if the file is complete, accessible, and decodable on this device.',
  '此版本暂不支持从普通图库和文件入口打开；工作流与剪贴板的支持范围不同。':
    'This version cannot open these formats from the regular gallery or file picker. Workflows and clipboard import have different limits.',
  '此版本暂不支持普通文件导入，也不支持动画、多页或保留原编码往返编辑。':
    'Regular file import is not supported in this version. Animation, multi-page files, and editing that preserves the original encoding are also unsupported.',
  '剪贴板': 'Clipboard',
  '仅在用户主动粘贴并取得本机内容访问权限后处理。':
    'Processed only when you choose to paste and access to the content on this device is granted.',
  '系统像素图': 'System-provided image pixels',
  '系统提供可读取的图片时，保存为 PNG 后编辑；粘贴预览图不等于打开 RAW 原片。':
    'Readable images provided by the system are saved as PNG for editing. Pasting a preview does not open the original RAW file.',
  '取决于当前设备能否读取和解码本地图片。WebP 等格式仍需进一步验证，不等于支持从文件入口打开。':
    'Depends on this device being able to read and decode the local image. Formats such as WebP need further validation; this does not imply support in the file picker.',
  '风光工作流': 'Landscape workflows',
  '可选择下列图片进行处理；不同格式和拍摄场景的兼容性仍需进一步验证。':
    'The following image formats can be selected for processing. Compatibility across formats and shooting conditions still needs further validation.',
  '此版本暂不支持风光工作流。下列图片格式尚需完成兼容性验证。':
    'Landscape workflows are not supported in this version. Compatibility validation of the following image formats is not yet complete.',
  '图片须可解码并满足素材要求；HEIF、HEIC、TIFF 的不同编码方式及高位深保真仍需验证。':
    'Images must be decodable and meet the workflow requirements. HEIF, HEIC, and TIFF encoding variants and high-bit-depth fidelity still need validation.',
  '此版本不支持把这些格式加入风光工作流。':
    'These formats cannot be added to landscape workflows in this version.',
  '多张系统分享': 'Multi-image system share',
  '多张分享按工作流格式接收；单张分享最终仍执行普通照片的 JPEG / PNG 限制。':
    'Multiple shared images use the workflow format rules. A single shared image remains limited to JPEG / PNG, like regular photo import.',
  '导出': 'Export',
  '文件容器位深不等于编辑过程中保留的有效精度。':
    'The file container bit depth is not the same as the effective precision retained during editing.',
  '普通成片导出为 8 位/通道；PNG 可保留透明背景，JPEG 合成为不透明背景。':
    'Regular image exports use 8 bits per channel. PNG can preserve transparency; JPEG is composited onto an opaque background.',
  '当前没有这些格式的成片编码出口；保存项目也不会把图像转换成 RAW。':
    'Finished images cannot currently be encoded in these formats. Saving a project does not convert an image to RAW.',
  '系统图库与分享': 'System gallery & sharing',
  '以系统实际接收结果为准；TIFF 图库保存及外部应用兼容性尚未完成验证，建议保存到文件。':
    'Acceptance depends on the system. TIFF gallery saving and compatibility with other apps have not been fully validated; saving to Files is recommended.',
  'PNG 序列 / MP4 / PFM': 'PNG sequence / MP4 / PFM',
  '工作流提供 PNG 成片与延时序列；MP4 依赖系统 H.264 编码器；HDR 32F 分支另有 PFM 数据，不是普通 RAW 或 TIFF 导出。':
    'Workflows produce PNG images and timelapse sequences. MP4 requires the system H.264 encoder. The HDR 32F path also produces PFM data, not regular RAW or TIFF exports.',
  'RAW 与相机': 'RAW & cameras',
  'Lumen 不需要安装 Adobe Camera Raw。文件扩展名不能代表相机兼容性已经验证。':
    'Lumen does not require Adobe Camera Raw. A file extension does not establish that camera compatibility has been validated.',
  'RAW 显影': 'RAW development',
  '仅支持列表中的相机，并取决于当前设备的处理能力。显影把 RAW 传感器数据转换为图像，再调整颜色与亮度并输出 JPEG 或 PNG；原始 RAW 文件保持不变。':
    'Only listed cameras are supported, subject to this device’s processing capabilities. RAW development converts sensor data into an image, adjusts color and brightness, and outputs JPEG or PNG. The original RAW file stays unchanged.',
  '此版本不支持 RAW 原片。相机兼容性与色彩准确性尚未验证完成。显影把 RAW 传感器数据转换为图像，再调整颜色与亮度并输出 JPEG 或 PNG；原始 RAW 文件保持不变。':
    'This version does not support original RAW files. Camera compatibility and color accuracy have not been fully validated. RAW development converts sensor data into an image, adjusts color and brightness, and outputs JPEG or PNG. The original RAW file stays unchanged.',
  '这些都属于 RAW 文件。转换为 DNG 不会使当前版本支持该原片。':
    'These are all RAW formats. Converting to DNG does not make the original image supported in this version.',
  '已验证相机': 'Validated cameras',
  '列表仅包含在 Lumen 中完成相机、色彩和设备验证的型号。':
    'Only models that have completed camera, color, and device validation in Lumen appear in this list.',
  '当前没有已验证相机型号；其他软件支持某台相机，不代表 Lumen 已经支持。':
    'No camera models have been validated yet. Support for a camera in other software does not imply support in Lumen.',
  '此版本不支持 RAW 原片，请先显影为 JPEG 或 PNG 后打开。':
    'This version does not support original RAW files. Develop the image as JPEG or PNG before opening it.'
};
