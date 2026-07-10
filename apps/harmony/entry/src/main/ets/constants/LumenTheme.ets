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
  radiusMd: 8,
  radiusLg: 8,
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
  canvas: '#F7F8FA',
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

// 深色主题：采用设计稿的炭黑层级与暖金强调色，保持画布优先的专业工作区观感。
export const LUMEN_DARK_THEME: LumenThemeTokens = {
  background: '#0E1011',
  panel: '#17191B',
  panelStrong: '#262A2D',
  panelMuted: '#212427',
  panelElevated: '#212427',
  control: '#2C3033',
  controlActive: '#E3A65B',
  topBar: '#1D2022',
  toolBar: '#17191B',
  sideBar: '#212427',
  statusBar: '#1D2022',
  workspace: '#101315',
  canvas: '#262A2D',
  canvasCheckerA: '#33383C',
  canvasCheckerB: '#262A2D',
  textPrimary: '#F2EFEA',
  textSecondary: '#ACB0B2',
  textTertiary: '#6D7275',
  textDisabled: '#4F5558',
  border: '#34393D',
  borderStrong: '#34393D',
  divider: '#2A2E31',
  accent: '#E3A65B',
  accentText: '#241705',
  selectionStroke: '#E3A65B',
  layerRowActive: '#3A3024',
  layerThumb: '#33383C',
  icon: '#ACB0B2',
  iconActive: '#F2C589',
  success: '#30D158',
  successBg: '#1B3A2A',
  warning: '#F2C589',
  warningBg: '#3A3024',
  danger: '#FF453A',
  dangerBg: '#3A1A18',
  infoBg: '#34302A',
  infoText: '#F2C589',
  helperBg: '#262A2D',
  helperText: '#ACB0B2',
  selectedTagBg: '#0E1011CC',
  selectionOverlayBg: '#F2EFEA',
  overlayBg: '#17191BE6',
  shadow: '#00000066'
};

// 便捷取色：根据是否深色返回对应主题。
export function resolveLumenTheme(isDarkMode: boolean): LumenThemeTokens {
  return isDarkMode ? LUMEN_DARK_THEME : LUMEN_LIGHT_THEME;
}
