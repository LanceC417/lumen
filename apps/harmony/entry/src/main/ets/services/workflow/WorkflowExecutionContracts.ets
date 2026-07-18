import { WorkflowOutputCandidate } from '../../models/LandscapeWorkflow';

/**
 * 单个专项执行器交回总调度器的最小结果。
 *
 * 候选文件仍需由 WorkflowJobService.completeJob 统一做 stat 校验后才能成为正式输出，
 * 因而专项执行器不能自行把任务标记为成功。
 */
export interface WorkflowExecutionResult {
  candidates: WorkflowOutputCandidate[];
}
