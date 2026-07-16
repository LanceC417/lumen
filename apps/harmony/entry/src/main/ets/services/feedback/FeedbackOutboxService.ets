import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { FeedbackCreateRequest } from '../../contracts/LumenContracts';
import { BackendService } from '../backend/BackendService';
import {
  feedbackRequestAttachmentBytes,
  MAX_FEEDBACK_OUTBOX_BYTES,
  MAX_FEEDBACK_OUTBOX_RECORDS,
  validateFeedbackAttachments
} from './FeedbackAttachmentMath';

export interface PendingFeedbackRecord {
  localId: string;
  createdAt: string;
  request: FeedbackCreateRequest;
  attemptCount: number;
  lastAttemptAt: string;
}

export interface FeedbackOutboxFlushResult {
  sentCount: number;
  remainingCount: number;
  attemptedCount: number;
}

const OUTBOX_FILE_NAME = 'feedback-outbox.json';

// 网络不可用时把用户原始输入完整保存在本机；不伪造服务端编号或“提交成功”。
export class FeedbackOutboxService {
  static enqueue(context: common.Context, request: FeedbackCreateRequest): PendingFeedbackRecord {
    const records = FeedbackOutboxService.load(context);
    validateFeedbackAttachments(request.attachments ?? []);
    if (records.length >= MAX_FEEDBACK_OUTBOX_RECORDS) {
      throw new Error('本机待发送反馈已满，请联网重发后再提交');
    }
    let queuedBytes = feedbackRequestAttachmentBytes(request);
    for (let index = 0; index < records.length; index += 1) {
      queuedBytes += feedbackRequestAttachmentBytes(records[index].request);
    }
    if (queuedBytes > MAX_FEEDBACK_OUTBOX_BYTES) {
      throw new Error('本机待发送附件已达到 24 MiB，请联网重发后再提交');
    }
    const record: PendingFeedbackRecord = {
      localId: `L${Date.now()}-${util.generateRandomUUID()}`,
      createdAt: new Date().toISOString(),
      request,
      attemptCount: 0,
      lastAttemptAt: ''
    };
    records.push(record);
    if (!FeedbackOutboxService.write(context, records)) {
      throw new Error('无法写入本地反馈队列');
    }
    return record;
  }

  static load(context: common.Context): PendingFeedbackRecord[] {
    try {
      const text = fileIo.readTextSync(`${context.filesDir}/${OUTBOX_FILE_NAME}`);
      const parsed = JSON.parse(text) as PendingFeedbackRecord[];
      if (!Array.isArray(parsed)) {
        return [];
      }
      const records: PendingFeedbackRecord[] = [];
      let queuedBytes = 0;
      for (let index = 0; index < parsed.length; index += 1) {
        const record = parsed[index];
        if (record === undefined || typeof record.localId !== 'string' ||
          typeof record.createdAt !== 'string' || record.request === undefined) {
          continue;
        }
        try {
          validateFeedbackAttachments(record.request.attachments ?? []);
        } catch (_error) {
          continue;
        }
        const attachmentBytes = feedbackRequestAttachmentBytes(record.request);
        if (records.length >= MAX_FEEDBACK_OUTBOX_RECORDS
          || queuedBytes + attachmentBytes > MAX_FEEDBACK_OUTBOX_BYTES) {
          continue;
        }
        queuedBytes += attachmentBytes;
        records.push({
          localId: record.localId,
          createdAt: record.createdAt,
          request: record.request,
          attemptCount: typeof record.attemptCount === 'number' && record.attemptCount >= 0
            ? Math.floor(record.attemptCount) : 0,
          lastAttemptAt: typeof record.lastAttemptAt === 'string' ? record.lastAttemptAt : ''
        });
      }
      return records;
    } catch (_error) {
      return [];
    }
  }

  /**
   * 按入队顺序重发。首个请求仍不可达时停止，避免启动阶段连续等待多个网络超时；
   * 已收到服务端成功回执的记录才会从本机队列原子删除。
   */
  static async flush(context: common.Context): Promise<FeedbackOutboxFlushResult> {
    const records = FeedbackOutboxService.load(context);
    const remaining: PendingFeedbackRecord[] = [];
    let sentCount = 0;
    let attemptedCount = 0;
    let networkUnavailable = false;
    for (let index = 0; index < records.length; index += 1) {
      const record = records[index];
      if (networkUnavailable) {
        remaining.push(record);
        continue;
      }
      attemptedCount += 1;
      const response = await BackendService.submitFeedback(record.request);
      if (response === undefined) {
        record.attemptCount += 1;
        record.lastAttemptAt = new Date().toISOString();
        remaining.push(record);
        networkUnavailable = true;
      } else {
        sentCount += 1;
      }
    }
    if (!FeedbackOutboxService.write(context, remaining)) {
      throw new Error('无法更新本地反馈队列');
    }
    return {
      sentCount,
      remainingCount: remaining.length,
      attemptedCount
    };
  }

  private static write(context: common.Context, records: PendingFeedbackRecord[]): boolean {
    const path = `${context.filesDir}/${OUTBOX_FILE_NAME}`;
    const temporaryPath = `${path}.tmp-${Date.now()}`;
    let target: fileIo.File | undefined = undefined;
    try {
      target = fileIo.openSync(
        temporaryPath,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      const encoded = new util.TextEncoder('utf-8').encodeInto(JSON.stringify(records));
      const written = fileIo.writeSync(target.fd, encoded.buffer);
      if (written !== encoded.byteLength) {
        throw new Error('反馈队列未完整写入');
      }
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      fileIo.moveFileSync(temporaryPath, path, 0);
      return true;
    } catch (_error) {
      return false;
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
