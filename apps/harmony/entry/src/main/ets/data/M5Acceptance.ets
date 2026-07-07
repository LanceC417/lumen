import { M2AcceptanceTask } from './M2Acceptance';

// M5-M9 用于把当前可交付的闭环任务统一放到启动页的验收列表里，避免再开新项目文档。
export const M5_M9_ACCEPTANCE_TASKS: M2AcceptanceTask[] = [
  {
    id: 'M5-001',
    title: '会话持久化与恢复',
    phase: 'M5',
    status: 'ready_for_test',
    entry: '编辑器页面，当前项目有图层和修改时。',
    operationSteps: '1. 在编辑器进行一次可见改动，如图层透明度调整。\n2. 点击“保存会话”。\n3. 退出 App 再重新打开。\n4. 点击“恢复会话”。\n5. 对比画布内容和图层状态。',
    passCriteria: '会话保存成功后可恢复，恢复后图层显隐、透明度和选中层状态一致。',
    failRecord: '未恢复到上次状态、恢复后闪退、无法读取到会话文件。'
  },
  {
    id: 'M5-002',
    title: '项目历史记录（撤销/重做）',
    phase: 'M5',
    status: 'ready_for_test',
    entry: '编辑器，执行图层显隐、透明度或排序后。',
    operationSteps: '1. 连续修改至少两次图层参数。\n2. 点击“撤销”。\n3. 点击“重做”。\n4. 对比按钮状态和图层列表。',
    passCriteria: '撤销后状态回到上一步，重做后可回到执行后状态；按钮在边界时为禁用态。',
    failRecord: '无法回退、重做后不恢复、按钮状态不正确。'
  },
  {
    id: 'M5-003',
    title: '导出闭环与导出记录',
    phase: 'M5',
    status: 'ready_for_test',
    entry: '编辑器已导入任意图片后。',
    operationSteps: '1. 点击“导出 JPEG”。\n2. 查看“最近导出”。\n3. 再导出 PNG。\n4. 查看“最近导出”记录是否更新。',
    passCriteria: '导出按钮有返回路径；每次导出会更新记录列表。',
    failRecord: '导出无返回结果、路径为空、导出记录未更新。'
  },
  {
    id: 'M7-001',
    title: '反馈提交',
    phase: 'M7',
    status: 'ready_for_test',
    entry: '编辑器侧边“帮助”面板。',
    operationSteps: '1. 打开“帮助”面板。\n2. 选择“Bug”类型，填写标题与描述。\n3. 提交反馈。\n4. 记录成功反馈 ID。',
    passCriteria: '可提交反馈，返回反馈编号并在状态区显示成功。',
    failRecord: '提交无返回、反馈 ID 为空、请求失败仍显示成功。'
  },
  {
    id: 'M7-002',
    title: '远程配置读取',
    phase: 'M7',
    status: 'ready_for_test',
    entry: '编辑器首页。',
    operationSteps: '1. 打开编辑器页面。\n2. 观察“远程配置”区域。\n3. 点击“刷新配置”。',
    passCriteria: '能显示配置版本与功能开关状态（无配置时有兜底文案）。',
    failRecord: '按钮无反应、界面显示异常或一直空白。'
  },
  {
    id: 'M8-001',
    title: '订阅状态检查',
    phase: 'M8',
    status: 'ready_for_test',
    entry: '编辑器首页，登录态非必填。',
    operationSteps: '1. 在首页点击“刷新订阅”。\n2. 观察订阅计划与有效期。\n3. 切换到 Pro 按钮模拟输入。',
    passCriteria: '可拉取当前 token，并能在界面显示 plan 和 feature 列表。',
    failRecord: '订阅状态始终空白、重复请求无更新、计划字段乱码。'
  },
  {
    id: 'M8-002',
    title: '后台数据看板基础闭环',
    phase: 'M8',
    status: 'ready_for_test',
    entry: '运维后台首页。',
    operationSteps: '1. 登录或填写管理员口令。\n2. 点击“刷新”\n3. 确认下载量、DAU、反馈数有返回。\n4. 打开反馈列表检查至少有一条本机反馈。',
    passCriteria: '后台能读取看板与反馈列表，口令不正确会给明确错误。',
    failRecord: '看板接口 401、列表为空但未显示错误提示、反馈时间格式异常。'
  },
  {
    id: 'M8-003',
    title: '反馈流转与备注',
    phase: 'M8',
    status: 'ready_for_test',
    entry: '运维后台反馈列表。',
    operationSteps: '1. 找到一条反馈。\n2. 更新状态为“处理中”。\n3. 填写处理备注并保存。',
    passCriteria: '状态和备注可保存并可见。',
    failRecord: '更新后列表不变、备注不回传、接口报错。'
  },
  {
    id: 'M9-001',
    title: '发布前关键页签完整性',
    phase: 'M9',
    status: 'ready_for_test',
    entry: '首页与编辑器，快速切换主入口。',
    operationSteps: '1. 验证“新建”“导入”“编辑”“技术门禁”主流程。\n2. 验证“导入-保存-恢复-导出-反馈-刷新订阅”链路。\n3. 一次性扫描主要按钮是否被遮挡。',
    passCriteria: '核心入口可达，主流程无阻塞死链。',
    failRecord: '存在关键按钮不可点或出现遮挡，主流程无法走完。'
  }
];
