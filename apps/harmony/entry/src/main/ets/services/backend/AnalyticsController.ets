import { common } from '@kit.AbilityKit';
import {
  AnalyticsEventName,
  AnalyticsDeviceType,
  AnalyticsFailureCategory,
  AnalyticsPropertyValue,
  resolveAnalyticsFailureCategory
} from './AnalyticsEventMath';
import { AnalyticsOutboxService, AnalyticsTrackInput } from './AnalyticsOutboxService';
import { BackendService } from './BackendService';
import { RemoteAccessSnapshot } from './RemoteAccessMath';
import { RemoteAccessService } from './RemoteAccessService';

interface AnalyticsError extends Error {
  code?: string;
}

/**
 * 本地产品事件控制器。
 *
 * 页面只决定“发生了什么”，这里统一处理用户开关、后端配置、匿名设备 ID 与离线队列。
 * 任一事件失败都不得影响编辑、导出或工作流结果，因此 track 会吞掉遥测自身异常。
 */
export class AnalyticsController {
  static failureCategory(error: Error): AnalyticsFailureCategory {
    const coded = error as AnalyticsError;
    return resolveAnalyticsFailureCategory(`${coded.code ?? ''}`);
  }

  static track(context: common.Context, enabled: boolean, accessSnapshot: RemoteAccessSnapshot,
    appVersion: string, deviceType: AnalyticsDeviceType, name: AnalyticsEventName,
    properties?: Record<string, AnalyticsPropertyValue>): void {
    if (!enabled || !BackendService.isConfigured()) return;
    try {
      const access = accessSnapshot.deviceId === '' ? RemoteAccessService.load(context) : accessSnapshot;
      const input: AnalyticsTrackInput = {
        name,
        anonymousDeviceId: access.deviceId,
        appVersion,
        deviceType
      };
      if (properties !== undefined) input.properties = properties;
      void AnalyticsOutboxService.record(context, input);
    } catch (_error) {
      // 遥测是可选旁路，不能改变任何本地业务结果。
    }
  }

  static setCollectionEnabled(context: common.Context, enabled: boolean, accessSnapshot: RemoteAccessSnapshot,
    appVersion: string, deviceType: AnalyticsDeviceType): void {
    AnalyticsOutboxService.setCollectionEnabled(context, enabled);
    if (!enabled || !BackendService.isConfigured()) return;
    const access = accessSnapshot.deviceId === '' ? RemoteAccessService.load(context) : accessSnapshot;
    void AnalyticsOutboxService.flush(context).then(() =>
      AnalyticsOutboxService.recordAppOpenOnce(context, access.deviceId, appVersion, deviceType)
    );
  }
}
