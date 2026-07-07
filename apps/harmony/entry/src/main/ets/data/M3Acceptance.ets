import { M2AcceptanceTask } from './M2Acceptance';

export const M3_ACCEPTANCE_TASKS: M2AcceptanceTask[] = [
  {
    id: 'M3-001',
    title: 'M3 大图预览与图层排序',
    phase: 'M3',
    status: 'ready_for_test',
    entry: '编辑器中央画布区域。',
    operationSteps: '1. 先导入一张普通图片。\n2. 在“图层”面板确认有“图片/形状/文字”等图层。\n3. 观察中央画布是否可见完整图层叠加结果。\n4. 点击不同图层，在画布上确认被选中图层出现高亮边框。',
    passCriteria: '导入后中央画布显示图层合成结果，图层按会话顺序叠加；高亮边框跟随当前选中图层。',
    failRecord: '若画布只显示单图层、图层顺序错乱或点击图层不选中，判定失败。'
  },
  {
    id: 'M3-002',
    title: 'M3 画布缩放平移',
    phase: 'M3',
    status: 'ready_for_test',
    entry: '编辑器中央画布。',
    operationSteps: '1. 点击画布上方“+”和“-”调整缩放。\n2. 使用鼠标左键或单指拖动画布。\n3. 观察画布偏移值和图层是否同步移动。\n4. 点击“重置画布”。',
    passCriteria: '缩放和拖拽平滑，位移方向与手势方向一致；重置后偏移回 0 且缩放回到 100%。',
    failRecord: '若拖拽方向反、速度异常、重置无效或图层未随画布移动，判定失败。'
  },
  {
    id: 'M3-003',
    title: 'M3 图层显隐与透明度',
    phase: 'M3',
    status: 'ready_for_test',
    entry: '编辑器右侧“图层”面板。',
    operationSteps: '1. 在“图层”面板逐个点击“隐藏/显示”。\n2. 点击“+”和“-”调节透明度。\n3. 切换图层后观察中央画布变化。',
    passCriteria: '隐藏图层后中央画布立即消失该图层；透明度增加或降低时视觉变化与数值一致。',
    failRecord: '若控制无效、UI 卡住或画布未同步变化，判定失败。'
  },
];
