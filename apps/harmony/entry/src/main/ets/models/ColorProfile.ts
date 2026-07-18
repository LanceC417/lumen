/**
 * 可交付成片使用的 RGB 色彩空间。
 *
 * 该类型属于领域契约，不能定义在渲染服务里；导出、工作流和 UI 都只能依赖这里，
 * 防止模型层反向引用具体实现。
 */
export type OutputColorProfile = 'sRGB' | 'Display P3' | 'Adobe RGB (1998)';

/** HarmonyOS ColorSpaceManager 使用的稳定键名。 */
export type SystemColorSpaceKey = 'SRGB' | 'DISPLAY_P3' | 'ADOBE_RGB_1998';

/** 需要执行输出色彩能力检查的文件容器。 */
export type ColorManagedOutputKind = 'JPEG' | 'PNG' | 'TIFF' | 'MP4';
