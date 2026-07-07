// 主题配色定义：为浅色/深色两套系统自动切换做统一入口。
// 注意：保留语义化名字，避免后续“替换颜色”变成全文件字符串替换。
export interface LumenThemeTokens {
  background: string;
  panel: string;
  panelStrong: string;
  panelMuted: string;
  panelElevated: string;
  control: string;
  controlActive: string;
  textPrimary: string;
  textSecondary: string;
  textTertiary: string;
  textDisabled: string;
  border: string;
  borderStrong: string;
  accent: string;
  accentText: string;
  success: string;
  successBg: string;
  warning: string;
  warningBg: string;
  infoBg: string;
  infoText: string;
  helperBg: string;
  helperText: string;
  selectedTagBg: string;
  selectionOverlayBg: string;
  overlayBg: string;
}

export const LUMEN_LIGHT_THEME: LumenThemeTokens = {
  background: '#F1F5F9',
  panel: '#FFFFFF',
  panelStrong: '#F8FAFC',
  panelMuted: '#E0F2FE',
  panelElevated: '#DBEAFE',
  control: '#E2E8F0',
  controlActive: '#0B63F6',
  textPrimary: '#0F172A',
  textSecondary: '#334155',
  textTertiary: '#475569',
  textDisabled: '#64748B',
  border: '#94A3B8',
  borderStrong: '#E2E8F0',
  accent: '#0B63F6',
  accentText: '#FFFFFF',
  success: '#166534',
  successBg: '#DCFCE7',
  warning: '#B45309',
  warningBg: '#FEF3C7',
  infoBg: '#E0F2FE',
  infoText: '#0369A1',
  helperBg: '#F8FAFC',
  helperText: '#64748B',
  selectedTagBg: '#0F172ACC',
  selectionOverlayBg: '#0F172A',
  overlayBg: '#FFFFFFCC'
};

export const LUMEN_DARK_THEME: LumenThemeTokens = {
  background: '#0F172A',
  panel: '#111827',
  panelStrong: '#1F2937',
  panelMuted: '#1E3A8A',
  panelElevated: '#1E293B',
  control: '#334155',
  controlActive: '#60A5FA',
  textPrimary: '#F8FAFC',
  textSecondary: '#CBD5E1',
  textTertiary: '#94A3B8',
  textDisabled: '#64748B',
  border: '#475569',
  borderStrong: '#334155',
  accent: '#60A5FA',
  accentText: '#F8FAFC',
  success: '#4ADE80',
  successBg: '#14532D',
  warning: '#F59E0B',
  warningBg: '#7C2D12',
  infoBg: '#0F2A52',
  infoText: '#A5F3FC',
  helperBg: '#1F2937',
  helperText: '#CBD5E1',
  selectedTagBg: '#0B1220CC',
  selectionOverlayBg: '#F8FAFC',
  overlayBg: '#0F172ACC'
};
