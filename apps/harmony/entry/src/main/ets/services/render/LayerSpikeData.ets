import { LayerPreviewItem } from '../../models/M1SpikeResult';

export const M1_LAYER_PREVIEW_ITEMS: LayerPreviewItem[] = [
  { id: 'background', name: '背景图层', visible: true, opacity: 1, color: '#CBD5E1', x: 20, y: 18, width: 320, height: 210 },
  { id: 'photo', name: '图片图层', visible: true, opacity: 0.88, color: '#60A5FA', x: 68, y: 48, width: 260, height: 170 },
  { id: 'adjustment', name: '调整图层', visible: true, opacity: 0.52, color: '#FDE047', x: 104, y: 72, width: 230, height: 145 },
  { id: 'mask', name: '蒙版图层', visible: true, opacity: 0.42, color: '#34D399', x: 146, y: 96, width: 190, height: 116 },
  { id: 'text', name: '文字图层', visible: true, opacity: 0.92, color: '#F97316', x: 184, y: 126, width: 150, height: 72 },
  { id: 'shape-a', name: '形状图层 A', visible: true, opacity: 0.78, color: '#A78BFA', x: 60, y: 176, width: 130, height: 54 },
  { id: 'shape-b', name: '形状图层 B', visible: true, opacity: 0.64, color: '#F43F5E', x: 212, y: 38, width: 112, height: 84 },
  { id: 'grain', name: '颗粒图层', visible: true, opacity: 0.35, color: '#64748B', x: 246, y: 154, width: 92, height: 82 },
  { id: 'vignette', name: '暗角图层', visible: true, opacity: 0.28, color: '#111827', x: 36, y: 38, width: 304, height: 190 },
  { id: 'export-mark', name: '导出标记图层', visible: true, opacity: 0.84, color: '#22D3EE', x: 134, y: 198, width: 176, height: 34 }
];
