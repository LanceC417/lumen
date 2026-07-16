import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import {
  normalizeEntitlementToken,
  normalizeRemoteConfig,
  RemoteAccessSnapshot,
  RemoteConfig,
  SignedEntitlementToken
} from './RemoteAccessMath';

interface PersistedRemoteAccessState {
  schemaVersion: number;
  deviceId: string;
  remoteConfig?: RemoteConfig;
  entitlement?: SignedEntitlementToken;
  configReceivedAt: string;
  entitlementReceivedAt: string;
  lastRefreshAt: string;
  latestObservedAt: string;
}

const CACHE_FILE_NAME: string = 'remote-access-v1.json';
const CACHE_SCHEMA_VERSION: number = 1;

/** Persists only server-returned config/token data and the installation-scoped device identity. */
export class RemoteAccessRepositoryService {
  static load(context: common.Context, configured: boolean): RemoteAccessSnapshot {
    const path = RemoteAccessRepositoryService.path(context);
    const currentIso = new Date().toISOString();
    let persisted: PersistedRemoteAccessState | undefined = undefined;
    if (fileIo.accessSync(path)) {
      try {
        persisted = RemoteAccessRepositoryService.normalize(JSON.parse(fileIo.readTextSync(path)));
      } catch (_error) {
        persisted = undefined;
      }
      if (persisted === undefined) {
        RemoteAccessRepositoryService.quarantine(path);
      }
    }

    if (persisted === undefined) {
      persisted = {
        schemaVersion: CACHE_SCHEMA_VERSION,
        deviceId: `lumen-${util.generateRandomUUID()}`,
        configReceivedAt: '',
        entitlementReceivedAt: '',
        lastRefreshAt: '',
        latestObservedAt: currentIso
      };
      RemoteAccessRepositoryService.write(path, persisted);
    } else if (Date.parse(currentIso) > Date.parse(persisted.latestObservedAt)) {
      // Persist the highest observed wall clock so a later rollback cannot extend an offline Pro token.
      persisted.latestObservedAt = currentIso;
      RemoteAccessRepositoryService.write(path, persisted);
    }

    const snapshot: RemoteAccessSnapshot = {
      deviceId: persisted.deviceId,
      configured,
      status: configured ? 'offline' : 'unconfigured',
      configSource: persisted.remoteConfig === undefined ? 'none' : 'cache',
      entitlementSource: persisted.entitlement === undefined ? 'none' : 'cache',
      configReceivedAt: persisted.configReceivedAt,
      entitlementReceivedAt: persisted.entitlementReceivedAt,
      lastRefreshAt: persisted.lastRefreshAt,
      latestObservedAt: persisted.latestObservedAt,
      message: configured
        ? (persisted.remoteConfig === undefined && persisted.entitlement === undefined
          ? '等待首次同步'
          : '正在使用上次同步的本机缓存')
        : '服务尚未连接；现有本地功能保持可用'
    };
    if (persisted.remoteConfig !== undefined) {
      snapshot.config = persisted.remoteConfig;
    }
    if (persisted.entitlement !== undefined) {
      snapshot.entitlement = persisted.entitlement;
    }
    return snapshot;
  }

  static save(context: common.Context, snapshot: RemoteAccessSnapshot): void {
    const state: PersistedRemoteAccessState = {
      schemaVersion: CACHE_SCHEMA_VERSION,
      deviceId: snapshot.deviceId,
      configReceivedAt: snapshot.configReceivedAt,
      entitlementReceivedAt: snapshot.entitlementReceivedAt,
      lastRefreshAt: snapshot.lastRefreshAt,
      latestObservedAt: snapshot.latestObservedAt
    };
    if (snapshot.config !== undefined) {
      state.remoteConfig = snapshot.config;
    }
    if (snapshot.entitlement !== undefined) {
      state.entitlement = snapshot.entitlement;
    }
    RemoteAccessRepositoryService.write(RemoteAccessRepositoryService.path(context), state);
  }

  private static normalize(value: PersistedRemoteAccessState): PersistedRemoteAccessState | undefined {
    if (value === undefined || value === null || value.schemaVersion !== CACHE_SCHEMA_VERSION ||
      typeof value.deviceId !== 'string' || value.deviceId.length < 3 || value.deviceId.length > 160 ||
      !RemoteAccessRepositoryService.isTimestamp(value.latestObservedAt) ||
      !RemoteAccessRepositoryService.isOptionalTimestamp(value.configReceivedAt) ||
      !RemoteAccessRepositoryService.isOptionalTimestamp(value.entitlementReceivedAt) ||
      !RemoteAccessRepositoryService.isOptionalTimestamp(value.lastRefreshAt)) {
      return undefined;
    }
    const state: PersistedRemoteAccessState = {
      schemaVersion: CACHE_SCHEMA_VERSION,
      deviceId: value.deviceId,
      configReceivedAt: value.configReceivedAt,
      entitlementReceivedAt: value.entitlementReceivedAt,
      lastRefreshAt: value.lastRefreshAt,
      latestObservedAt: value.latestObservedAt
    };
    if (value.remoteConfig !== undefined) {
      const config = normalizeRemoteConfig(value.remoteConfig);
      if (config === undefined) {
        return undefined;
      }
      state.remoteConfig = config;
    }
    if (value.entitlement !== undefined) {
      const token = normalizeEntitlementToken(value.entitlement, value.deviceId);
      if (token === undefined) {
        return undefined;
      }
      state.entitlement = token;
    }
    return state;
  }

  private static isTimestamp(value: string): boolean {
    return typeof value === 'string' && value !== '' && Number.isFinite(Date.parse(value));
  }

  private static isOptionalTimestamp(value: string): boolean {
    return value === '' || RemoteAccessRepositoryService.isTimestamp(value);
  }

  private static path(context: common.Context): string {
    return `${context.filesDir}/${CACHE_FILE_NAME}`;
  }

  private static quarantine(path: string): void {
    if (!fileIo.accessSync(path)) {
      return;
    }
    try {
      fileIo.moveFileSync(path, `${path}.invalid-${Date.now()}`, 0);
    } catch (_error) {
      // If the corrupt file cannot be moved, the following atomic write still replaces it safely.
    }
  }

  private static write(path: string, state: PersistedRemoteAccessState): void {
    const temporaryPath = `${path}.tmp-${util.generateRandomUUID()}`;
    let file: fileIo.File | undefined = undefined;
    try {
      file = fileIo.openSync(
        temporaryPath,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      const encoded = new util.TextEncoder('utf-8').encodeInto(JSON.stringify(state));
      const written = fileIo.writeSync(file.fd, encoded.buffer);
      if (written !== encoded.byteLength) {
        throw new Error('权益缓存未完整写入');
      }
      fileIo.fsyncSync(file.fd);
      fileIo.closeSync(file);
      file = undefined;
      fileIo.moveFileSync(temporaryPath, path, 0);
    } catch (error) {
      if (file !== undefined) {
        try {
          fileIo.closeSync(file);
        } catch (_closeError) {
        }
      }
      if (fileIo.accessSync(temporaryPath)) {
        try {
          fileIo.unlinkSync(temporaryPath);
        } catch (_cleanupError) {
        }
      }
      throw new Error('无法保存服务与权益状态');
    }
  }
}
