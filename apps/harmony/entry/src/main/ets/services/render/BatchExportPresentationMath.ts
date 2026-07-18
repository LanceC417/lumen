/**
 * 批量导出界面的无副作用投影规则。
 *
 * 队列文件读写和实际渲染仍由 BatchExportService 负责；本文件只处理选择、名称、
 * 进度快照替换和错误摘要，方便在 Node 环境精确回归，也避免页面重复手写数组循环。
 */

export interface BatchProjectPresentationInput {
  projectId: string;
  name: string;
}

export interface BatchQueuePresentationInput {
  queueId: string;
}

export interface BatchFailurePresentationInput {
  status: string;
  sourceProjectName: string;
  failure?: { message: string };
}

export function batchProjectSelected(selectedProjectIds: string[], projectId: string): boolean {
  return selectedProjectIds.indexOf(projectId) >= 0;
}

export function selectedBatchProjects<T extends BatchProjectPresentationInput>(
  projects: T[],
  selectedProjectIds: string[]
): T[] {
  const selected: T[] = [];
  for (let index = 0; index < projects.length; index += 1) {
    if (batchProjectSelected(selectedProjectIds, projects[index].projectId)) {
      selected.push(projects[index]);
    }
  }
  return selected;
}

export function batchRequestedNames<T extends BatchProjectPresentationInput>(
  projects: T[],
  format: string
): string[] {
  const extension = format === 'PNG' ? 'png' : format === 'TIFF' ? 'tif' : 'jpg';
  const names: string[] = [];
  for (let index = 0; index < projects.length; index += 1) {
    const safeName = projects[index].name.trim().replace(/[\\/:*?"<>|]/g, '-').substring(0, 48) || 'Lumen-照片';
    names.push(`${safeName}-${index + 1}.${extension}`);
  }
  return names;
}

/** 新快照放在最前；已有队列保持原来的可视顺序。 */
export function upsertBatchQueue<T extends BatchQueuePresentationInput>(queues: T[], queue: T): T[] {
  const updated: T[] = [];
  let replaced = false;
  for (let index = 0; index < queues.length; index += 1) {
    if (queues[index].queueId === queue.queueId) {
      updated.push(queue);
      replaced = true;
    } else {
      updated.push(queues[index]);
    }
  }
  if (!replaced) {
    updated.unshift(queue);
  }
  return updated;
}

export function batchFailedItems<T extends BatchFailurePresentationInput>(items: T[]): T[] {
  const failures: T[] = [];
  for (let index = 0; index < items.length; index += 1) {
    if (items[index].status === 'failed') {
      failures.push(items[index]);
    }
  }
  return failures;
}

export function batchFailureDescription(items: BatchFailurePresentationInput[]): string {
  const failures = batchFailedItems(items);
  let description = `批量导出：${failures.length} 项失败`;
  for (let index = 0; index < failures.length; index += 1) {
    const reason = failures[index].failure === undefined ? '导出未完成' : failures[index].failure?.message;
    description += `\n${failures[index].sourceProjectName}：${reason}`;
  }
  return description;
}
