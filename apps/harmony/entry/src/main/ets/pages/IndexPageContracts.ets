import { image } from '@kit.ImageKit';
import { EditorLayer } from '../models/EditorSession';
import { ImportedAsset } from '../models/ImportedAsset';
import { RawProbeResult } from '../models/ImageProbeContracts';
import { LandscapeWorkflowKind } from '../models/LandscapeWorkflow';
import { LayerMaskDescriptor } from '../models/LayerMaskContracts';
import { RemoteAccessSnapshot } from '../services/backend/RemoteAccessMath';
import { LuminanceHistogram } from '../services/render/HistogramMath';

/**
 * Index 页面的默认值和内部展示契约。
 * 这些类型没有 ArkUI 节点，也不执行文件、网络或像素副作用；集中后新人可以先理解
 * 页面状态形状，再进入 1 万行协调器追踪具体业务动作。
 */

export const LUMEN_APP_VERSION: string = '0.1.4';
export const MAX_EDITOR_HISTORY_STEPS: number = 24;

export const EMPTY_IMPORTED_ASSET: ImportedAsset = {
  source: '文件',
  uri: '',
  fileName: '',
  extension: '',
  isRawCandidate: false,
  sizeText: '',
  sizeBytes: 0,
  modifiedTimeText: '',
  isOriginalPhoto: false
};

export const EMPTY_RAW_RESULT: RawProbeResult = {
  status: '尚未读取照片信息',
  imageInfo: '尚未读取',
  previewStatus: '尚未读取',
  exifItems: []
};

export const EMPTY_REMOTE_ACCESS_SNAPSHOT: RemoteAccessSnapshot = {
  deviceId: '',
  configured: false,
  status: 'unconfigured',
  configSource: 'none',
  entitlementSource: 'none',
  configReceivedAt: '',
  entitlementReceivedAt: '',
  lastRefreshAt: '',
  latestObservedAt: new Date(0).toISOString(),
  message: '服务状态尚未读取'
};

export type IndexWorkflowEntryKind = LandscapeWorkflowKind | 'single-raw' | 'deep-space-info';

export interface WorkflowCardDefinition {
  kind: IndexWorkflowEntryKind;
  title: string;
  input: string;
  result: string;
  icon: string;
}

export const WORKFLOW_CARDS: WorkflowCardDefinition[] = [
  { kind: 'single-raw', title: '单张风光 RAW', input: '1 张相机或手机 RAW', result: '非破坏显影项目', icon: 'folder' },
  { kind: 'hdr', title: 'HDR / 曝光融合', input: '2–9 张包围曝光', result: '自然高动态结果', icon: 'slider' },
  { kind: 'focus-stack', title: '景深合成', input: '2–200 张焦点序列', result: '全景深合成', icon: 'layers' },
  { kind: 'stack', title: '降噪 / 长曝光 / 轨迹', input: '2–500 张同机位照片', result: '堆栈合成', icon: 'copy' },
  { kind: 'panorama', title: '全景拼接', input: '2–100 张重叠照片', result: '宽幅全景', icon: 'move' },
  { kind: 'milky-way-star-reduction', title: '银河堆栈与缩星', input: '1–100 张星野照片', result: '对齐降噪并保护背景缩星', icon: 'magic' },
  { kind: 'timelapse', title: '延时摄影', input: '2–500 张连续序列', result: 'H.264 视频或去闪序列', icon: 'redo' },
  { kind: 'deep-space-info', title: '深空摄影', input: 'Light / Dark / Flat / Bias', result: '查看专业路线说明', icon: 'help' }
];

export interface AdjustmentPreviewEntry {
  layerId: string;
  sourceUri: string;
  uri: string;
  pixelMap?: image.PixelMap;
  frameKey: string;
  version: number;
  width: number;
  height: number;
  /** 精确帧只在参数签名仍匹配时覆盖实时代理，避免显示上一组参数。 */
  signature: string;
  histogram?: LuminanceHistogram;
}

export interface LayerDisplayItem {
  layer: EditorLayer;
  depth: number;
}

export interface LayerMaskClipboardEntry {
  descriptor: LayerMaskDescriptor;
  enabled: boolean;
  inverted: boolean;
  density: number;
}

export interface AnalyticsCodedError extends Error {
  code?: string;
}
