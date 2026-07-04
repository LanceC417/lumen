import { SpikeTask } from '../models/SpikeTask';

// 启动台只保留可点击任务和当前状态，完整门禁说明统一维护在项目文档。
export const M0_M1_SPIKES: SpikeTask[] = [
  {
    id: 'M0-001',
    title: 'Harmony API 23+ 工程配置',
    phase: 'M0',
    status: 'done'
  },
  {
    id: 'M1-001',
    title: 'Pro 12.2 / Pro 13.2 启动与窗口适配',
    phase: 'M1',
    status: 'done'
  },
  {
    id: 'M1-002',
    title: '图库和文件导入 Spike',
    phase: 'M1',
    status: 'done'
  },
  {
    id: 'M1-003',
    title: 'RAW 解码与 EXIF Spike',
    phase: 'M1',
    status: 'done'
  },
  {
    id: 'M1-004',
    title: '画布缩放和平移 Spike',
    phase: 'M1',
    status: 'done'
  },
  {
    id: 'M1-005',
    title: '基础图层合成 Spike',
    phase: 'M1',
    status: 'done'
  },
  {
    id: 'M1-006',
    title: '项目文件读写 Spike',
    phase: 'M1',
    status: 'done'
  }
];
