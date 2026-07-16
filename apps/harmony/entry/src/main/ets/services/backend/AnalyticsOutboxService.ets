import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import {
  AnalyticsDeviceType,
  AnalyticsEvent,
  AnalyticsEventName,
  AnalyticsPropertyValue,
  createAnalyticsEvent,
  trimAnalyticsOutbox
} from './AnalyticsEventMath';
import { BackendService } from './BackendService';

export interface AnalyticsTrackInput {
  name: AnalyticsEventName;
  anonymousDeviceId: string;
  appVersion: string;
  deviceType: AnalyticsDeviceType;
  properties?: Record<string, AnalyticsPropertyValue>;
}

export interface PendingAnalyticsRecord {
  localId: string;
  event: AnalyticsEvent;
  attemptCount: number;
  lastAttemptAt: string;
}

export interface AnalyticsTrackResult {
  accepted: boolean;
  queued: boolean;
}

export interface AnalyticsFlushResult {
  sentCount: number;
  remainingCount: number;
  attemptedCount: number;
}

interface AnalyticsSettings {
  schemaVersion: number;
  collectionEnabled: boolean;
}

const OUTBOX_FILE_NAME: string = 'analytics-outbox-v1.json';
const SETTINGS_FILE_NAME: string = 'analytics-settings-v1.json';
const SETTINGS_SCHEMA_VERSION: number = 1;
const EVENT_RETENTION_MS: number = 366 * 24 * 60 * 60_000;
const MAX_FUTURE_SKEW_MS: number = 5 * 60_000;

/**
 * 最小化产品事件通道：
 * - 服务未部署时不落本地队列，避免单机演示积累无意义数据；
 * - 服务已部署但暂时断网时使用 200 条有界 FIFO；
 * - 用户关闭后立即清空待发送事件，并停止后续采集；
 * - 只接受 AnalyticsEventMath 校验通过的标量属性，不接受 URI、路径、图像或项目正文。
 */
export class AnalyticsOutboxService {
  private static appOpenRecorded: boolean = false;

  static isCollectionEnabled(context: common.Context): boolean {
    const path = `${context.filesDir}/${SETTINGS_FILE_NAME}`;
    if (!fileIo.accessSync(path)) {
      // 第一次启动没有用户选择记录时必须默认不采集；
      // 只有用户在服务与隐私面板主动打开后才写入 true。
      return false;
    }
    try {
      const parsed = JSON.parse(fileIo.readTextSync(path)) as AnalyticsSettings;
      return parsed.schemaVersion === SETTINGS_SCHEMA_VERSION && typeof parsed.collectionEnabled === 'boolean'
        ? parsed.collectionEnabled : false;
    } catch (_error) {
      // 设置文件损坏时不能 fail-open 开始采集。
      return false;
    }
  }

  static setCollectionEnabled(context: common.Context, enabled: boolean): void {
    AnalyticsOutboxService.writeJsonAtomic(context, SETTINGS_FILE_NAME, JSON.stringify({
      schemaVersion: SETTINGS_SCHEMA_VERSION,
      collectionEnabled: enabled
    } as AnalyticsSettings));
    if (!enabled) {
      AnalyticsOutboxService.writeOutbox(context, []);
      AnalyticsOutboxService.appOpenRecorded = false;
    }
  }

  static async record(context: common.Context, input: AnalyticsTrackInput): Promise<AnalyticsTrackResult> {
    if (!BackendService.isConfigured() || !AnalyticsOutboxService.isCollectionEnabled(context)) {
      return { accepted: false, queued: false };
    }
    const event = createAnalyticsEvent(
      input.name,
      input.anonymousDeviceId,
      input.appVersion,
      input.deviceType,
      new Date().toISOString(),
      input.properties
    );
    if (event === undefined) {
      return { accepted: false, queued: false };
    }
    if (await BackendService.submitAnalyticsEvent(event)) {
      return { accepted: true, queued: false };
    }
    AnalyticsOutboxService.enqueue(context, event);
    return { accepted: false, queued: true };
  }

  static async recordAppOpenOnce(
    context: common.Context,
    anonymousDeviceId: string,
    appVersion: string,
    deviceType: AnalyticsDeviceType
  ): Promise<AnalyticsTrackResult> {
    if (AnalyticsOutboxService.appOpenRecorded) {
      return { accepted: false, queued: false };
    }
    if (!BackendService.isConfigured() || !AnalyticsOutboxService.isCollectionEnabled(context)) {
      return { accepted: false, queued: false };
    }
    AnalyticsOutboxService.appOpenRecorded = true;
    return AnalyticsOutboxService.record(context, {
      name: 'app_open',
      anonymousDeviceId,
      appVersion,
      deviceType
    });
  }

  /**
   * 未捕获异常回调里不能等待网络，也不能保留异常正文或堆栈。这里只把一个固定分类事件
   * 同步写入有界队列，等下次正常启动时再由 flush() 发送。
   */
  static recordCrashMarker(
    context: common.Context,
    anonymousDeviceId: string,
    appVersion: string,
    deviceType: AnalyticsDeviceType
  ): boolean {
    if (!BackendService.isConfigured() || !AnalyticsOutboxService.isCollectionEnabled(context)) {
      return false;
    }
    const event = createAnalyticsEvent(
      'crash_report',
      anonymousDeviceId,
      appVersion,
      deviceType,
      new Date().toISOString(),
      {
        stage: 'runtime',
        failureCategory: 'unknown'
      }
    );
    if (event === undefined) {
      return false;
    }
    AnalyticsOutboxService.enqueue(context, event);
    return true;
  }

  static load(context: common.Context): PendingAnalyticsRecord[] {
    const path = `${context.filesDir}/${OUTBOX_FILE_NAME}`;
    if (!fileIo.accessSync(path)) {
      return [];
    }
    try {
      const parsed = JSON.parse(fileIo.readTextSync(path)) as PendingAnalyticsRecord[];
      if (!Array.isArray(parsed)) {
        return [];
      }
      const now = Date.now();
      const result: PendingAnalyticsRecord[] = [];
      for (let index = 0; index < parsed.length; index += 1) {
        const item = parsed[index];
        if (item === undefined || typeof item.localId !== 'string' || item.event === undefined) {
          continue;
        }
        const event = createAnalyticsEvent(
          item.event.name,
          item.event.anonymousDeviceId,
          item.event.appVersion,
          item.event.deviceType,
          item.event.occurredAt,
          item.event.properties
        );
        if (event === undefined) {
          continue;
        }
        const occurredAt = Date.parse(event.occurredAt);
        if (occurredAt < now - EVENT_RETENTION_MS || occurredAt > now + MAX_FUTURE_SKEW_MS) {
          continue;
        }
        result.push({
          localId: item.localId,
          event,
          attemptCount: typeof item.attemptCount === 'number' && item.attemptCount >= 0
            ? Math.floor(item.attemptCount) : 0,
          lastAttemptAt: typeof item.lastAttemptAt === 'string' ? item.lastAttemptAt : ''
        });
      }
      return trimAnalyticsOutbox(result);
    } catch (_error) {
      return [];
    }
  }

  /** 按 FIFO 重发；首个请求不可达即停止，避免启动阶段串行等待多个网络超时。 */
  static async flush(context: common.Context): Promise<AnalyticsFlushResult> {
    if (!BackendService.isConfigured() || !AnalyticsOutboxService.isCollectionEnabled(context)) {
      return { sentCount: 0, remainingCount: AnalyticsOutboxService.load(context).length, attemptedCount: 0 };
    }
    const records = AnalyticsOutboxService.load(context);
    const remaining: PendingAnalyticsRecord[] = [];
    let sentCount = 0;
    let attemptedCount = 0;
    let unavailable = false;
    for (let index = 0; index < records.length; index += 1) {
      const record = records[index];
      if (unavailable) {
        remaining.push(record);
        continue;
      }
      attemptedCount += 1;
      if (await BackendService.submitAnalyticsEvent(record.event)) {
        sentCount += 1;
      } else {
        record.attemptCount += 1;
        record.lastAttemptAt = new Date().toISOString();
        remaining.push(record);
        unavailable = true;
      }
    }
    AnalyticsOutboxService.writeOutbox(context, remaining);
    return { sentCount, remainingCount: remaining.length, attemptedCount };
  }

  private static enqueue(context: common.Context, event: AnalyticsEvent): void {
    const records = AnalyticsOutboxService.load(context);
    records.push({
      localId: `A${Date.now()}-${util.generateRandomUUID()}`,
      event,
      attemptCount: 0,
      lastAttemptAt: ''
    });
    AnalyticsOutboxService.writeOutbox(context, trimAnalyticsOutbox(records));
  }

  private static writeOutbox(context: common.Context, records: PendingAnalyticsRecord[]): void {
    AnalyticsOutboxService.writeJsonAtomic(context, OUTBOX_FILE_NAME, JSON.stringify(records));
  }

  private static writeJsonAtomic(context: common.Context, fileName: string, value: string): void {
    const path = `${context.filesDir}/${fileName}`;
    const temporaryPath = `${path}.tmp-${util.generateRandomUUID()}`;
    let target: fileIo.File | undefined = undefined;
    try {
      target = fileIo.openSync(
        temporaryPath,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      const encoded = new util.TextEncoder('utf-8').encodeInto(value);
      const written = fileIo.writeSync(target.fd, encoded.buffer);
      if (written !== encoded.byteLength) {
        throw new Error('事件队列未完整写入');
      }
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      fileIo.moveFileSync(temporaryPath, path, 0);
    } catch (_error) {
      throw new Error('无法保存产品事件设置');
    } finally {
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_error) {
        }
      }
      if (fileIo.accessSync(temporaryPath)) {
        try {
          fileIo.unlinkSync(temporaryPath);
        } catch (_error) {
        }
      }
    }
  }
}
