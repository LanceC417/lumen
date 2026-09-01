/** 兼容性只读展示合同；组件不反向导入文件、解码或发布门禁服务。 */
export type FormatCompatibilityStatus = 'available' | 'conditional' | 'unavailable' | 'unverified';

export interface FormatCompatibilityItem {
  id: string;
  label: string;
  status: FormatCompatibilityStatus;
  detail: string;
}

export interface FormatCompatibilitySection {
  id: string;
  title: string;
  note: string;
  items: FormatCompatibilityItem[];
}

export interface FormatCompatibilityCamera {
  make: string;
  model: string;
}

export interface FormatCompatibilityModel {
  sections: FormatCompatibilitySection[];
  rawReleaseReady: boolean;
  verifiedCameras: FormatCompatibilityCamera[];
  requiresAdobeCameraRaw: boolean;
}
