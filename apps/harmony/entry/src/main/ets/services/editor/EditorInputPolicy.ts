/** 当前发行仅接入平板触控；桌面输入的底层实现保留，不能由接入外设自行启用。 */
export function desktopEditorInputEnabled(): boolean {
  return false;
}

/** 暂未接入压感能力，手指和手写笔都以固定强度绘制，避免设备压力报告改变笔触。 */
export function editorBrushPressure(_reportedPressure?: number): number {
  return 1;
}
