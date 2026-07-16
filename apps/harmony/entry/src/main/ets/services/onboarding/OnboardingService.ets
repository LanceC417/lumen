import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import {
  isValidOnboardingRecord,
  OnboardingCompletionRecord,
  shouldPresentOnboarding
} from './OnboardingMath';

const ONBOARDING_FILE_NAME = 'lumen-onboarding.json';

// 版本 2 对应横屏全画布、常驻分组工具坞、多选和风光专项工作流。
export const CURRENT_ONBOARDING_VERSION: number = 2;

export class OnboardingService {
  static shouldPresent(context: common.Context): boolean {
    const record = OnboardingService.load(context);
    return shouldPresentOnboarding(record === undefined ? undefined : record.completedVersion,
      CURRENT_ONBOARDING_VERSION);
  }

  static markCompleted(context: common.Context): void {
    const record: OnboardingCompletionRecord = {
      completedVersion: CURRENT_ONBOARDING_VERSION,
      completedAt: new Date().toISOString()
    };
    OnboardingService.atomicWrite(context, JSON.stringify(record));
  }

  static load(context: common.Context): OnboardingCompletionRecord | undefined {
    const path = `${context.filesDir}/${ONBOARDING_FILE_NAME}`;
    try {
      if (!fileIo.accessSync(path)) {
        return undefined;
      }
      const record = JSON.parse(fileIo.readTextSync(path)) as OnboardingCompletionRecord;
      return isValidOnboardingRecord(record) ? record : undefined;
    } catch (_error) {
      return undefined;
    }
  }

  private static atomicWrite(context: common.Context, content: string): void {
    const path = `${context.filesDir}/${ONBOARDING_FILE_NAME}`;
    const temporaryPath = `${path}.tmp-${Date.now()}`;
    let target: fileIo.File | undefined = undefined;
    try {
      target = fileIo.openSync(
        temporaryPath,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      const encoded = new util.TextEncoder('utf-8').encodeInto(content);
      const written = fileIo.writeSync(target.fd, encoded.buffer);
      if (written !== encoded.byteLength) {
        throw new Error('新手引导状态未完整写入');
      }
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      fileIo.moveFileSync(temporaryPath, path, 0);
    } catch (error) {
      throw new Error(`无法保存新手引导状态：${(error as Error).message}`);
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
