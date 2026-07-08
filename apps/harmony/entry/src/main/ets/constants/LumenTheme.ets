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
  radiusSm: 6,
  radiusMd: 10,
  radiusLg: 14,
  radiusPill: 999,
  spaceXs: 4,
  spaceSm: 8,
  spaceMd: 12,
  spaceLg: 16,
  spaceXl: 24,
  iconSm: 16,
  iconMd: 22,
  iconLg: 28,
  fontXs: 11,
  fontSm: 12,
  fontMd: 13,
  fontLg: 15,
  fontXl: 20,
  fontTitle: 28,
  toolButton: 44,
  rowHeight: 44,
  topBarHeight: 52,
  railWidth: 64,
  sideWidth: 300
};

// 浅色主题：纸白灰阶，蓝色强调，对标 Pixelmator Pro 浅色。
export const LUMEN_LIGHT_THEME: LumenThemeTokens = {
  background: '#E9EDF2',
  panel: '#FFFFFF',
  panelStrong: '#F4F6F9',
  panelMuted: '#EEF2F6',
  panelElevated: '#FFFFFF',
  control: '#E4E9EF',
  controlActive: '#007AFF',
  topBar: '#FFFFFF',
  toolBar: '#F4F6F9',
  sideBar: '#FFFFFF',
  statusBar: '#F4F6F9',
  workspace: '#D7DDE4',
  canvas: '#FFFFFF',
  canvasCheckerA: '#E4E9EF',
  canvasCheckerB: '#CFD6DE',
  textPrimary: '#14181F',
  textSecondary: '#3D4654',
  textTertiary: '#69727F',
  textDisabled: '#9AA3AF',
  border: '#CFD6DE',
  borderStrong: '#E4E9EF',
  divider: '#EAEEF2',
  accent: '#007AFF',
  accentText: '#FFFFFF',
  selectionStroke: '#007AFF',
  layerRowActive: '#E0F0FF',
  layerThumb: '#E4E9EF',
  icon: '#3D4654',
  iconActive: '#007AFF',
  success: '#1A7F37',
  successBg: '#DCFCE7',
  warning: '#B45309',
  warningBg: '#FEF3C7',
  danger: '#D0342C',
  dangerBg: '#FDE8E8',
  infoBg: '#E0F0FF',
  infoText: '#0369A1',
  helperBg: '#F4F6F9',
  helperText: '#69727F',
  selectedTagBg: '#14181FCC',
  selectionOverlayBg: '#14181F',
  overlayBg: '#FFFFFFE6',
  shadow: '#14181F1A'
};

// 深色主题：近黑炭灰层次，蓝色强调，对标 Pixelmator Pro 深色。
export const LUMEN_DARK_THEME: LumenThemeTokens = {
  background: '#191C20',
  panel: '#252A31',
  panelStrong: '#2C323A',
  panelMuted: '#21262C',
  panelElevated: '#30363E',
  control: '#3A414A',
  controlActive: '#0A84FF',
  topBar: '#252A31',
  toolBar: '#1E2228',
  sideBar: '#252A31',
  statusBar: '#1E2228',
  workspace: '#101316',
  canvas: '#2C323A',
  canvasCheckerA: '#3A414A',
  canvasCheckerB: '#2C323A',
  textPrimary: '#F1F4F8',
  textSecondary: '#C0C8D2',
  textTertiary: '#8A939E',
  textDisabled: '#5A626C',
  border: '#3A414A',
  borderStrong: '#3A414A',
  divider: '#2C323A',
  accent: '#0A84FF',
  accentText: '#FFFFFF',
  selectionStroke: '#3DA0FF',
  layerRowActive: '#1B3A5C',
  layerThumb: '#3A414A',
  icon: '#C0C8D2',
  iconActive: '#3DA0FF',
  success: '#30D158',
  successBg: '#1B3A2A',
  warning: '#FFD60A',
  warningBg: '#4A3A12',
  danger: '#FF453A',
  dangerBg: '#3A1A18',
  infoBg: '#1B2E4A',
  infoText: '#6FB6FF',
  helperBg: '#2C323A',
  helperText: '#C0C8D2',
  selectedTagBg: '#0B0E12CC',
  selectionOverlayBg: '#F1F4F8',
  overlayBg: '#191C20E6',
  shadow: '#00000066'
};

// 便捷取色：根据是否深色返回对应主题。
export function resolveLumenTheme(isDarkMode: boolean): LumenThemeTokens {
  return isDarkMode ? LUMEN_DARK_THEME : LUMEN_LIGHT_THEME;
}
