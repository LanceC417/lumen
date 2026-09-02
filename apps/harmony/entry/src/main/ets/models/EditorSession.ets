import { ImportedAsset } from './ImportedAsset';
import { LayerMaskKind } from './LayerMaskContracts';
import { GeometryTransformParameters } from './GeometryContracts';
import { SelectionDescriptor } from './SelectionContracts';
import { LayerLutSettings } from './CubeLut';
import { LayerParameterSyncSelection } from './LayerParameterSyncContracts';
import { WorkflowEditableResultMetadata } from './WorkflowEditableResult';
import { LayerMaskGradientEdit } from './LayerMaskGradientEditMath';
import { DocumentColorPipeline } from './DocumentColorPipeline';

// 精调参数始终保存在项目文档中，像素资产保持不变。数值采用相对调整量，0 为中性值。
// 曲线坐标使用 0...1，便于同一配方在 8/16 bit 输出之间复用。
export interface ToneCurvePoint {
  input: number;
  output: number;
}

export interface HslChannelAdjustment {
  hue: number;
  saturation: number;
  luminance: number;
}

export interface HslAdjustments {
  red: HslChannelAdjustment;
  orange: HslChannelAdjustment;
  yellow: HslChannelAdjustment;
  green: HslChannelAdjustment;
  aqua: HslChannelAdjustment;
  blue: HslChannelAdjustment;
  purple: HslChannelAdjustment;
  magenta: HslChannelAdjustment;
}

/** 主曲线继续由 toneCurve 保存；这里的三条曲线只改变对应 RGB 输出通道。 */
export interface RgbCurveAdjustments {
  red: ToneCurvePoint[];
  green: ToneCurvePoint[];
  blue: ToneCurvePoint[];
}

/** 三向分级的单个亮度区域。色相以角度保存，饱和度与明度使用 0...100 / -100...100。 */
export interface ColorGradingZoneAdjustment {
  hue: number;
  saturation: number;
  luminance: number;
}

export interface ColorGradingAdjustments {
  shadows: ColorGradingZoneAdjustment;
  midtones: ColorGradingZoneAdjustment;
  highlights: ColorGradingZoneAdjustment;
  /** 负值把更多画面交给高光，正值把更多画面交给阴影。 */
  balance: number;
  /** 控制三个亮度区域的交叠宽度，避免硬分区色带。 */
  blending: number;
}

export interface LayerAdjustments {
  /** 缺省表示旧版 RGB 配方；2 为保色明暗引擎。打开旧项目不得隐式升级。 */
  toneModelVersion?: number;
  /** 缺省固定旧版盒模糊；2 为透明度感知的分尺度细节，独立于明暗引擎版本。 */
  spatialModelVersion?: number;
  /** 缺省保留旧 HSL；2 为无色/低色度保护，避免灰阶误入红色段。 */
  hslModelVersion?: number;
  exposure: number;
  contrast: number;
  highlights: number;
  shadows: number;
  whites: number;
  blacks: number;
  temperature: number;
  tint: number;
  vibrance: number;
  saturation: number;
  texture: number;
  clarity: number;
  dehaze: number;
  sharpening: number;
  noiseReduction: number;
  vignette: number;
  toneCurve: ToneCurvePoint[];
  rgbCurves: RgbCurveAdjustments;
  colorGrading: ColorGradingAdjustments;
  hsl: HslAdjustments;
}

export interface EditorLayer {
  id: string;
  name: string;
  type: string;
  visible: boolean;
  locked: boolean;
  opacity: number;
  assetUri: string;
  /** 仅供编辑器显示/交互预览使用，不替换非破坏性的原始 assetUri。 */
  displayAssetUri?: string;
  /** 只控制编辑器棋盘格诊断背景，不改变像素或导出。 */
  hasTransparency?: boolean;
  color: string;
  x: number;
  y: number;
  width: number;
  height: number;
  rotation: number;
  scaleX: number;
  scaleY: number;
  blendMode: string;
  /** 仅使用同一父组中最近的下方可见兄弟图层 Alpha；无有效基底时安全显示为空。 */
  clipToBelow?: boolean;
  // V1 图层树仍保留底到顶的扁平数组，可选父组引用只表达层级。
  // 旧工程没有 parentGroupId 时等价于根图层，无需破坏性迁移。
  parentGroupId?: string;
  // 折叠是面板查看状态，不改变子图层的实际可见性或导出结果。
  groupCollapsed?: boolean;
  exposure?: number;
  temperature?: number;
  tint?: number;
  brightness?: number;
  contrast?: number;
  saturation?: number;
  /** 旧项目的 glow 即 Orton 柔光强度；保留字段名以无损迁移既有项目。 */
  glow?: number;
  /** 只扩散高亮区域，避免整幅画面泛白。0...100。 */
  highlightBloom?: number;
  /** 对低梯度区域做边缘保护平滑并加入轻微抖动，减轻天空/雾气色带。0...100。 */
  gradientSmoothing?: number;
  cropPercent?: number;
  // V1.1 起统一使用 adjustments；上方 flat 字段继续保留，用于无损读取早期项目与当前 UI。
  adjustments?: LayerAdjustments;
  // 文字与形状均以真实透明 PNG 参与预览和导出；下列字段保存可再次编辑的源参数。
  // rasterWidth / rasterHeight 是该 PNG 的固有像素尺寸，不能从经过裁剪或变换后的 width / height 反推。
  rasterWidth?: number;
  rasterHeight?: number;
  textContent?: string;
  fontSize?: number;
  textColor?: string;
  /** 字体族用于项目 UI；URI 指向系统字体文件或已复制进沙箱的 TTF / OTF。 */
  textFontFamily?: string;
  textFontUri?: string;
  textFontSource?: string;
  textFontWeight?: string;
  textAlignment?: string;
  textLetterSpacing?: number;
  textLineHeight?: number;
  textShadowEnabled?: boolean;
  textShadowColor?: string;
  textShadowBlur?: number;
  textShadowOffsetX?: number;
  textShadowOffsetY?: number;
  shapeType?: string;
  fillColor?: string;
  strokeColor?: string;
  strokeWidth?: number;
  // RAW 显影结果仍保存原片引用和显影配方，用户可重新显影而不覆盖原文件。
  rawSourceUri?: string;
  rawSourceFileName?: string;
  rawExposureEv?: number;
  rawTemperatureKelvin?: number;
  rawTint?: number;
  rawHighlightProtection?: number;
  rawWorkingPrecision?: string;
  rawWorkingPrimaries?: string;
  rawWorkingTransfer?: string;
  rawWorkingProfileId?: string;
  rawWorkingProfileVerified?: boolean;
  rawOutputBitsPerChannel?: number;
  // 局部蒙版引用不可变的沙箱 PNG；启用、反转只改文档元数据，不覆盖蒙版像素资产。
  // 旧项目没有这些可选字段时等价于“未附加蒙版”。
  maskUri?: string;
  maskEnabled?: boolean;
  maskInverted?: boolean;
  /** 0...1；0 等价于暂时不限制图层，1 使用蒙版原始覆盖率。旧项目缺失时按 1。 */
  maskDensity?: number;
  maskWidth?: number;
  maskHeight?: number;
  maskKind?: LayerMaskKind;
  maskGradientEdit?: LayerMaskGradientEdit;
  // 镜头、色差、地平线和透视统一在一次逆向重采样中处理；缺失时严格等价于恒等变换。
  geometry?: GeometryTransformParameters;
  // LUT 是不可变本地文档的非破坏引用；旧项目缺失该字段时等价于未套用 LUT。
  lut?: LayerLutSettings;
  // 专项工作流结果的稳定来源标识。两者必须同时存在；项目恢复和任务对账以此去重，
  // 不使用图层名称或文件路径推断，避免重试保存时重复挂接同一结果。
  sourceWorkflowJobId?: string;
  sourceArtifactId?: string;
  // 完成时固化的任务 / 素材 / 参考帧 / 算法配方和辅助产物快照。
  // 旧项目可只保留上方两个 ID，迁移时由仍存在的本地任务事实重建。
  workflowResult?: WorkflowEditableResultMetadata;
}

export interface RawDevelopmentLayerSource {
  asset: ImportedAsset;
  rawSourceUri: string;
  rawSourceFileName?: string;
  exposureEv: number;
  temperatureKelvin: number;
  tint: number;
  highlightProtection: number;
  workingPrecision: string;
  workingPrimaries?: string;
  workingTransfer?: string;
  workingProfileId?: string;
  workingProfileVerified?: boolean;
  outputBitsPerChannel?: number;
}

export interface TextLayerSource {
  assetUri: string;
  width: number;
  height: number;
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

export interface ShapeLayerSource {
  assetUri: string;
  width: number;
  height: number;
  shapeType: string;
  fillColor: string;
  strokeColor: string;
  strokeWidth: number;
}

export interface CanvasViewport {
  zoom: number;
  offsetX: number;
  offsetY: number;
  rotation: number;
}

export interface EditorDocument {
  projectId: string;
  projectName: string;
  documentVersion: number;
  width: number;
  height: number;
  colorProfile: string;
  /** 输出 profile 之外的内部工作域；缺失严格解释为旧版 8-bit sRGB。 */
  colorPipeline?: DocumentColorPipeline;
  hasImportedAsset: boolean;
  importedAsset: ImportedAsset;
  layers: EditorLayer[];
  /** 当前活动选区的非破坏操作描述；缺失表示“无活动选区”，即像素工具作用于整层。 */
  selection?: SelectionDescriptor;
  /** 上次确认的同组同步类别；旧项目缺失时由安全默认值初始化。 */
  lastParameterSyncSelection?: LayerParameterSyncSelection;
}

export interface EditorSession {
  document: EditorDocument;
  viewport: CanvasViewport;
  selectedLayerId: string;
  // selectedLayerId 仍是检查器的主图层；数组用于桌面多选、成组移动与对齐。
  // 读取旧工程时若字段缺失，服务层会自动迁移为 [selectedLayerId]。
  selectedLayerIds: string[];
  activeTool: string;
  activePanel: string;
  dirty: boolean;
}
