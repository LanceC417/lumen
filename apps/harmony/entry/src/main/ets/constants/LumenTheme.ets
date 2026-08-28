// 主题配色定义：为浅色/深色两套系统自动切换做统一入口。
// 对标 Pixelmator Pro 的视觉层次：窗口底 → 面板 → 工作区 → 画布，逐层分明，让画布浮起。
// 所有 UI 颜色必须走本文件 token，禁止在页面内硬编码十六进制色值。
export interface LumenThemeTokens {
  // 背景层次
  background: string;       // 应用窗口最外层底色
  panel: string;            // 标准面板/卡片底色
  panelStrong: string;      // 面板内强调区（信息块）
  panelMuted: string;       // 面板内次要区（行底）
  panelElevated: string;    // 浮层/弹层底色
  control: string;          // 默认控件底色
  controlActive: string;    // 激活/选中控件底色
  // 功能区底色
  topBar: string;           // 顶部栏
  toolBar: string;          // 左侧工具栏
  sideBar: string;          // 右侧面板
  statusBar: string;        // 底部状态栏
  workspace: string;        // 画布外工作区（最深/最暗衬底，让画布浮起）
  canvas: string;           // 画布纸面底色
  canvasCheckerA: string;   // 棋盘格透明背景亮格
  canvasCheckerB: string;   // 棋盘格透明背景暗格
  // 文字
  textPrimary: string;
  textSecondary: string;
  textTertiary: string;
  textDisabled: string;
  // 描边与分隔
  border: string;
  borderStrong: string;
  divider: string;
  // 强调与状态
  accent: string;
  accentText: string;
  selectionStroke: string;  // 选中图层描边
  layerRowActive: string;   // 图层行选中底色
  layerThumb: string;       // 图层缩略图占位底色
  icon: string;             // 默认图标色
  iconActive: string;       // 激活图标色
  success: string;
  successBg: string;
  warning: string;
  warningBg: string;
  danger: string;
  dangerBg: string;
  infoBg: string;
  infoText: string;
  helperBg: string;
  helperText: string;
  selectedTagBg: string;
  selectionOverlayBg: string;
  overlayBg: string;
  shadow: string;           // 阴影色（带透明度）
}

// 尺寸语言：统一间距、圆角、字号，避免各处魔数。
export interface LumenMetricsType {
  radiusSm: number;
  radiusMd: number;
  radiusLg: number;
  radiusPill: number;
  spaceXs: number;
  spaceSm: number;
  spaceMd: number;
  spaceLg: number;
  spaceXl: number;
  iconSm: number;
  iconMd: number;
  iconLg: number;
  fontXs: number;
  fontSm: number;
  fontMd: number;
  fontLg: number;
  fontXl: number;
  fontTitle: number;
  toolButton: number;   // 工具栏按钮尺寸
  rowHeight: number;     // 列表行高
  topBarHeight: number;  // 顶部栏高度
  railWidth: number;     // 左工具栏宽度
  sideWidth: number;     // 右面板宽度
}

export const LUMEN_METRICS: LumenMetricsType = {
  radiusSm: 10,
  radiusMd: 14,
  radiusLg: 20,
  radiusPill: 999,
  spaceXs: 4,
  spaceSm: 8,
  spaceMd: 12,
  spaceLg: 16,
  spaceXl: 24,
  iconSm: 24,
  iconMd: 26,
  iconLg: 32,
  fontXs: 11,
  fontSm: 12,
  fontMd: 13,
  fontLg: 15,
  fontXl: 20,
  fontTitle: 28,
  toolButton: 48,
  rowHeight: 44,
  topBarHeight: 60,
  railWidth: 68,
  sideWidth: 320
};

// 浅色主题：接近 Apple 系统材料的冷灰层级，以照片而不是控件颜色成为视觉中心。
export const LUMEN_LIGHT_THEME: LumenThemeTokens = {
  background: '#F2F2F7',
  panel: '#F2FFFFFF',
  panelStrong: '#F7F7FA',
  panelMuted: '#F2F2F7',
  panelElevated: '#F7FFFFFF',
  control: '#E9E9EF',
  controlActive: '#007AFF',
  topBar: '#FFFFFF',
  toolBar: '#F7F7FA',
  sideBar: '#F2FFFFFF',
  statusBar: '#F7F7FA',
  workspace: '#D1D1D6',
  canvas: '#E5E5EA',
  canvasCheckerA: '#E5E5EA',
  canvasCheckerB: '#D1D1D6',
  textPrimary: '#1C1C1E',
  textSecondary: '#3A3A3C',
  textTertiary: '#636366',
  textDisabled: '#AEAEB2',
  border: '#C7C7CC',
  borderStrong: '#D1D1D6',
  divider: '#E5E5EA',
  accent: '#007AFF',
  accentText: '#FFFFFF',
  selectionStroke: '#007AFF',
  layerRowActive: '#DCEEFF',
  layerThumb: '#E5E5EA',
  icon: '#3A3A3C',
  iconActive: '#007AFF',
  success: '#1A7F37',
  successBg: '#DCFCE7',
  warning: '#B45309',
  warningBg: '#FEF3C7',
  danger: '#D0342C',
  dangerBg: '#FDE8E8',
  infoBg: '#E0F0FF',
  infoText: '#0369A1',
  helperBg: '#F2F2F7',
  helperText: '#636366',
  selectedTagBg: '#CC1C1C1E',
  selectionOverlayBg: '#1C1C1E',
  overlayBg: '#E62C2C2E',
  shadow: '#20000000'
};

// 深色主题：使用系统蓝和中性炭黑，移除大面积暖黄，避免影响照片白平衡判断。
export const LUMEN_DARK_THEME: LumenThemeTokens = {
  background: '#000000',
  panel: '#F21C1C1E',
  panelStrong: '#2C2C2E',
  panelMuted: '#242426',
  panelElevated: '#F71C1C1E',
  control: '#3A3A3C',
  controlActive: '#0A84FF',
  topBar: '#1C1C1E',
  toolBar: '#161618',
  sideBar: '#1C1C1E',
  statusBar: '#1C1C1E',
  workspace: '#101012',
  canvas: '#2C2C2E',
  canvasCheckerA: '#3A3A3C',
  canvasCheckerB: '#2C2C2E',
  textPrimary: '#F5F5F7',
  textSecondary: '#D1D1D6',
  textTertiary: '#8E8E93',
  textDisabled: '#636366',
  border: '#48484A',
  borderStrong: '#545458',
  divider: '#38383A',
  accent: '#0A84FF',
  accentText: '#FFFFFF',
  selectionStroke: '#0A84FF',
  layerRowActive: '#2E0A84FF',
  layerThumb: '#3A3A3C',
  icon: '#D1D1D6',
  iconActive: '#64B5FF',
  success: '#30D158',
  successBg: '#1B3A2A',
  warning: '#FFD60A',
  warningBg: '#3D3500',
  danger: '#FF453A',
  dangerBg: '#3A1A18',
  infoBg: '#0A3A66',
  infoText: '#64B5FF',
  helperBg: '#2C2C2E',
  helperText: '#D1D1D6',
  selectedTagBg: '#CC000000',
  selectionOverlayBg: '#F5F5F7',
  overlayBg: '#E62C2C2E',
  shadow: '#66000000'
};

// 便捷取色：根据是否深色返回对应主题。
export function resolveLumenTheme(isDarkMode: boolean): LumenThemeTokens {
  return isDarkMode ? LUMEN_DARK_THEME : LUMEN_LIGHT_THEME;
}
