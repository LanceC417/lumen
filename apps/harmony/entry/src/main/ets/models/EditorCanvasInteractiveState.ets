/**
 * 画布高频调节的可观察 GPU 状态。
 *
 * 它与项目会话分离：滑轨 Moving 只改这些小标量，常驻 Image 节点通过 @ObjectLink
 * 直接观察变化；松手后才提交 EditorSession 和精确像素预览。
 */
@Observed
export class EditorCanvasInteractiveState {
  active: boolean = false;
  layerId: string = '';
  brightness: number = 1;
  contrast: number = 1;
  saturation: number = 1;
  blur: number = 0;
  glow: number = 0;
  highlightBloom: number = 0;
  gradientSmoothing: number = 0;
  x: number = 0;
  y: number = 0;
  scaleX: number = 1;
  scaleY: number = 1;
  rotation: number = 0;
  opticalScaleX: number = 1;
  opticalScaleY: number = 1;
  opticalOffsetX: number = 0;
  opticalOffsetY: number = 0;
  opticalRotation: number = 0;
  colorMatrix: number[] = [
    1, 0, 0, 0, 0,
    0, 1, 0, 0, 0,
    0, 0, 1, 0, 0,
    0, 0, 0, 1, 0
  ];
}
