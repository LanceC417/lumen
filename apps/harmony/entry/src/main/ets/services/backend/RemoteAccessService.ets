import { common } from '@kit.AbilityKit';
import { BackendFetchResult, BackendService } from './BackendService';
import {
  RemoteAccessSnapshot,
  RemoteConfig,
  SignedEntitlementToken
} from './RemoteAccessMath';
import { RemoteAccessRepositoryService } from './RemoteAccessRepositoryService';

export interface RemoteAccessRefreshIdentity {
  authorization?: string;
}

/** Coordinates real config/entitlement requests while preserving last known server data offline. */
export class RemoteAccessService {
  static load(context: common.Context): RemoteAccessSnapshot {
    return RemoteAccessRepositoryService.load(context, BackendService.isConfigured());
  }

  static async refresh(context: common.Context, _appVersion: string,
    identity?: RemoteAccessRefreshIdentity): Promise<RemoteAccessSnapshot> {
    const snapshot = RemoteAccessRepositoryService.load(context, BackendService.isConfigured());
    const attemptAt = new Date().toISOString();
    snapshot.lastRefreshAt = attemptAt;
    snapshot.latestObservedAt = RemoteAccessService.maximumTimestamp(snapshot.latestObservedAt, attemptAt);
    if (!BackendService.isConfigured()) {
      snapshot.status = 'unconfigured';
      snapshot.message = '服务尚未连接；现有本地功能保持可用';
      RemoteAccessRepositoryService.save(context, snapshot);
      return snapshot;
    }

    const cachedAnonymousId = snapshot.entitlement?.anonymousDeviceId;
    const configResult: BackendFetchResult<RemoteConfig> = await BackendService.fetchRemoteConfig();
    const entitlementResult: BackendFetchResult<SignedEntitlementToken> = await BackendService.fetchCurrentEntitlement({
      deviceId: snapshot.deviceId,
      anonymousDeviceId: cachedAnonymousId,
      authorization: identity?.authorization
    });

    let configUpdated = false;
    let entitlementUpdated = false;
    let configMessage = '';
    let entitlementMessage = '';

    if (configResult.value !== undefined) {
      if (snapshot.config !== undefined && configResult.value.version < snapshot.config.version) {
        configMessage = '配置版本未更新，已继续使用上次同步结果';
      } else {
        snapshot.config = configResult.value;
        snapshot.configSource = 'network';
        snapshot.configReceivedAt = attemptAt;
        configUpdated = true;
      }
    } else {
      configMessage = configResult.errorMessage;
    }

    if (entitlementResult.value !== undefined) {
      if (RemoteAccessService.isOlderEntitlement(entitlementResult.value, snapshot.entitlement)) {
        entitlementMessage = '权益版本未更新，已继续使用上次同步结果';
      } else {
        snapshot.entitlement = entitlementResult.value;
        snapshot.entitlementSource = 'network';
        snapshot.entitlementReceivedAt = attemptAt;
        snapshot.latestObservedAt = RemoteAccessService.maximumTimestamp(
          snapshot.latestObservedAt,
          entitlementResult.value.issuedAt
        );
        entitlementUpdated = true;
      }
    } else {
      entitlementMessage = entitlementResult.errorMessage;
    }

    if (configUpdated && entitlementUpdated) {
      snapshot.status = 'online';
      snapshot.message = '配置与权益已同步';
    } else if (configUpdated || entitlementUpdated) {
      snapshot.status = 'partial';
      snapshot.message = RemoteAccessService.joinMessages(configMessage, entitlementMessage,
        '已同步部分状态，其余继续使用本机缓存');
    } else {
      snapshot.status = 'offline';
      snapshot.message = RemoteAccessService.joinMessages(configMessage, entitlementMessage,
        '暂时无法连接服务，已继续使用本机缓存');
    }

    RemoteAccessRepositoryService.save(context, snapshot);
    return snapshot;
  }

  private static isOlderEntitlement(next: SignedEntitlementToken,
    current: SignedEntitlementToken | undefined): boolean {
    if (current === undefined) {
      return false;
    }
    if (next.entitlementVersion !== current.entitlementVersion) {
      return next.entitlementVersion < current.entitlementVersion;
    }
    return Date.parse(next.issuedAt) < Date.parse(current.issuedAt);
  }

  private static maximumTimestamp(left: string, right: string): string {
    const leftValue = Date.parse(left);
    const rightValue = Date.parse(right);
    if (!Number.isFinite(leftValue)) {
      return right;
    }
    if (!Number.isFinite(rightValue)) {
      return left;
    }
    return rightValue > leftValue ? right : left;
  }

  private static joinMessages(first: string, second: string, fallback: string): string {
    const messages: string[] = [];
    if (first.trim() !== '') {
      messages.push(first.trim());
    }
    if (second.trim() !== '' && second.trim() !== first.trim()) {
      messages.push(second.trim());
    }
    return messages.length === 0 ? fallback : messages.join('；');
  }
}
