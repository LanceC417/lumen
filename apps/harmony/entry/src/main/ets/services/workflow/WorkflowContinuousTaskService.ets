import { common, wantAgent } from '@kit.AbilityKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';

export interface WorkflowContinuousTaskLease {
  active: boolean;
  released: boolean;
}

/**
 * 长工作流的系统持续任务租约。
 *
 * taskKeeping 只保证 UIAbility 退到后台后可继续当前同进程计算；进程被系统终止后仍由
 * WorkflowJobService 的持久化 checkpoint 恢复重算，不能把它表述为“杀进程后原地续算”。
 */
export class WorkflowContinuousTaskService {
  private static activeLeaseCount: number = 0;
  private static backgroundActive: boolean = false;
  private static activationPromise: Promise<boolean> | undefined = undefined;
  private static deactivationPromise: Promise<void> | undefined = undefined;

  static async acquire(context: common.Context): Promise<WorkflowContinuousTaskLease> {
    if (WorkflowContinuousTaskService.deactivationPromise !== undefined) {
      await WorkflowContinuousTaskService.deactivationPromise;
    }
    if (WorkflowContinuousTaskService.backgroundActive) {
      WorkflowContinuousTaskService.activeLeaseCount += 1;
      return { active: true, released: false };
    }
    if (WorkflowContinuousTaskService.activationPromise === undefined) {
      WorkflowContinuousTaskService.activationPromise = WorkflowContinuousTaskService.start(context);
    }
    let active = false;
    try {
      active = await WorkflowContinuousTaskService.activationPromise;
    } finally {
      WorkflowContinuousTaskService.activationPromise = undefined;
    }
    if (active) {
      WorkflowContinuousTaskService.backgroundActive = true;
      WorkflowContinuousTaskService.activeLeaseCount += 1;
    }
    return { active, released: false };
  }

  static async release(context: common.Context, lease: WorkflowContinuousTaskLease): Promise<void> {
    if (lease.released) {
      return;
    }
    lease.released = true;
    if (!lease.active) {
      return;
    }
    WorkflowContinuousTaskService.activeLeaseCount = Math.max(
      0, WorkflowContinuousTaskService.activeLeaseCount - 1
    );
    if (WorkflowContinuousTaskService.activeLeaseCount > 0 ||
      !WorkflowContinuousTaskService.backgroundActive) {
      return;
    }
    if (WorkflowContinuousTaskService.deactivationPromise === undefined) {
      WorkflowContinuousTaskService.deactivationPromise = WorkflowContinuousTaskService.stop(context);
    }
    try {
      await WorkflowContinuousTaskService.deactivationPromise;
    } finally {
      WorkflowContinuousTaskService.backgroundActive = false;
      WorkflowContinuousTaskService.deactivationPromise = undefined;
    }
  }

  private static async start(context: common.Context): Promise<boolean> {
    try {
      const uiContext = context as common.UIAbilityContext;
      const abilityInfo = uiContext.abilityInfo;
      const agent = await wantAgent.getWantAgent({
        wants: [{
          bundleName: abilityInfo.bundleName,
          moduleName: abilityInfo.moduleName,
          abilityName: abilityInfo.name
        }],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 9017,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      });
      await backgroundTaskManager.startBackgroundRunning(context, ['taskKeeping'], agent);
      return true;
    } catch (_error) {
      // 某些设备不支持 taskKeeping，或系统拒绝创建持续任务通知。工作流仍可在前台安全执行，
      // 调用方会把降级状态写进作业进度，而不是把申请失败伪装成后台能力。
      return false;
    }
  }

  private static async stop(context: common.Context): Promise<void> {
    try {
      await backgroundTaskManager.stopBackgroundRunning(context);
    } catch (_error) {
      // 系统可能已随 Ability 生命周期回收通知；释放保持幂等，不能反向把已完成作业标成失败。
    }
  }
}
