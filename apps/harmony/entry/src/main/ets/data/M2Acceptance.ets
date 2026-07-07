export interface M2AcceptanceTask {
  id: string;
  title: string;
  phase: string;
  status: string;
  entry: string;
  operationSteps: string;
  passCriteria: string;
  failRecord: string;
}

// M2 从技术门禁进入正式编辑器壳层，这里只记录可被真机验收的产品级任务。
export const M2_ACCEPTANCE_TASKS: M2AcceptanceTask[] = [
  {
    id: 'M2-001',
    title: '首页项目入口',
    phase: 'M2',
    status: 'ready_for_test',
    entry: '应用启动后的 M2 首页。',
    operationSteps: '1. 启动应用。\n2. 确认默认停留在 M2 首页。\n3. 点击“新建项目”。\n4. 返回首页后再点击“图库导入并新建”或“文件 / RAW 导入并新建”。',
    passCriteria: '首页可见最近项目、M2 验收任务和顶部导航；“新建项目”能进入编辑器；导入入口能打开系统选择器或给出明确中文提示。',
    failRecord: '记录无法点击的按钮、是否闪退、是否没有进入编辑器、是否出现白边或遮挡。'
  },
  {
    id: 'M2-002',
    title: '编辑器主布局',
    phase: 'M2',
    status: 'ready_for_test',
    entry: '首页点击“新建项目”或顶部“编辑器”。',
    operationSteps: '1. 进入编辑器。\n2. 横屏观察顶部工具栏、左侧工具区、中央画布、右侧面板、底部状态栏。\n3. 点击顶部“返回首页”，再进入编辑器。',
    passCriteria: '五个编辑区都可见；核心按钮不被系统栏或悬浮控制条遮挡；返回首页和再次进入编辑器正常。',
    failRecord: '记录缺失区域、遮挡位置、文字溢出、无法返回或重新进入的问题。'
  },
  {
    id: 'M2-003',
    title: '画布容器与基础缩放平移',
    phase: 'M2',
    status: 'ready_for_test',
    entry: '编辑器中央画布区域。',
    operationSteps: '1. 点击画布上方“+”和“-”。\n2. 单指或鼠标拖动画布。\n3. 点击“重置画布”。\n4. 观察底部缩放比例和画布左上 offset。',
    passCriteria: '缩放比例随按钮变化；拖动画布时 offset 连续变化且方向一致；重置后缩放回 100%，offset 回到 0 附近。',
    failRecord: '记录缩放无反应、拖拽方向反、移动过快、重置无效或画布被拖出后无法找回。'
  },
  {
    id: 'M2-004',
    title: '工具栏与右侧面板',
    phase: 'M2',
    status: 'ready_for_test',
    entry: '编辑器左侧工具区和右侧面板。',
    operationSteps: '1. 依次点击左侧“移动、裁剪、画笔、蒙版、文字、形状、选区、修复”。\n2. 观察选中按钮颜色和底部状态。\n3. 依次点击右侧“图层、属性、流转、碰一碰”。',
    passCriteria: '左侧工具选中态会切换；底部状态显示当前工具；右侧四个面板内容能切换且不遮挡画布。',
    failRecord: '记录无选中态、状态不更新、面板打不开、面板内容错乱或按钮过小难点。'
  },
  {
    id: 'M2-005',
    title: '自由流转状态占位',
    phase: 'M2',
    status: 'ready_for_test',
    entry: '编辑器右侧“流转”面板。',
    operationSteps: '1. 进入编辑器，拖动画布或切换一个工具。\n2. 打开右侧“流转”面板。\n3. 点击“保存现场”。\n4. 再切换工具或拖动画布。\n5. 点击“恢复现场”。',
    passCriteria: '保存后显示项目、工具、面板、素材引用、生成时间；恢复后工具、面板、画布状态回到保存时的现场；失败时有中文提示。',
    failRecord: '记录保存后字段是否为空、恢复是否无效、是否破坏当前项目状态。'
  },
  {
    id: 'M2-006',
    title: '碰一碰导入入口占位',
    phase: 'M2',
    status: 'ready_for_test',
    entry: '先导入素材，再进入编辑器右侧“碰一碰”面板。',
    operationSteps: '1. 在首页或编辑器点击“文件 / RAW 导入”或“图库导入”。\n2. 选择一张图片或 RAW。\n3. 进入编辑器右侧“碰一碰”面板。\n4. 点击“模拟接收最近导入素材”。\n5. 分别测试“创建新项目”和“追加为图层”。',
    passCriteria: '面板显示来源设备、文件名、格式、大小、建议动作；创建新项目会进入新项目；追加为图层后图层数增加。',
    failRecord: '记录未显示文件信息、按钮无反应、追加后图层数不变或导入状态串到 M1 页面。'
  },
  {
    id: 'M2-007',
    title: 'M1验收入口保留',
    phase: 'M2',
    status: 'ready_for_test',
    entry: '首页右上“技术门禁”。',
    operationSteps: '1. 在应用首页点击“技术门禁”。\n2. 确认进入 M0/M1 启动台。\n3. 随机打开 M1-002 到 M1-006 任一任务，确认页面内容不变。',
    passCriteria: '技术门禁按钮可点；启动台可见且可切换任务；原有 M1 验收流程在此入口下正常访问。',
    failRecord: '记录按钮不可点、启动台无法打开、返回首页后卡死或入口被遮挡。'
  }
];

// M4 是完整图层 Alpha，先覆盖到同一套验收表，便于同一视图里统一触发和记录。
export const M4_ACCEPTANCE_TASKS: M2AcceptanceTask[] = [
  {
    id: 'M4-001',
    title: '图层模型与锁定',
    phase: 'M4',
    status: 'ready_for_test',
    entry: '编辑器右侧“图层”面板。',
    operationSteps: '1. 导入任意图片进入编辑器。\n2. 在“图层”面板点击“锁定”。\n3. 再尝试点击“隐藏/显示”或“加深/淡化”或上下移动。\n4. 点击“解锁”后再进行一次操作。',
    passCriteria: '锁定后图层应拒绝显隐、透明度和排序修改；解锁后恢复可修改。图层元数据应显示锁定状态。',
    failRecord: '若锁定状态下仍可改动，或解锁后仍不可操作，判定失败。'
  },
  {
    id: 'M4-002',
    title: '图层排序与可视化',
    phase: 'M4',
    status: 'ready_for_test',
    entry: '编辑器中央画布及右侧“图层”列表。',
    operationSteps: '1. 选择一个非顶层图层点击“上移”。\n2. 观察该图层在列表中的位置变化。\n3. 再点击“下移”。\n4. 观察画布叠加显示是否与列表顺序一致。',
    passCriteria: '图层上下移动后列表顺序变化；画布渲染顺序按列表顺序变化，能看见前后关系变化。',
    failRecord: '若列表变化无效、画布顺序不变，或按钮一直灰显，判定失败。'
  },
  {
    id: 'M4-003',
    title: '基础混合模式切换',
    phase: 'M4',
    status: 'ready_for_test',
    entry: '编辑器右侧“图层”面板。',
    operationSteps: '1. 在图层面板点击“混合:xxx”。\n2. 观察按钮文本变化。\n3. 切换至另一图层再返回测试。',
    passCriteria: '同一图层可循环切换到不同混合模式并显示当前模式。当前为占位实现时允许仅保存到模型，不要求真实混合视觉差异。',
    failRecord: '若按钮不可点、无法循环、状态不持久化，判定失败。'
  }
];
