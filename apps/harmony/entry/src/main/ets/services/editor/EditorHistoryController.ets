import { EditorSession } from '../../models/EditorSession';
import { EditorSessionService } from './EditorSessionService';

export interface EditorHistoryRestore {
  session: EditorSession;
  index: number;
  total: number;
}

/**
 * 编辑历史控制器。
 *
 * 页面只观察“能否撤销/重做”和恢复结果，不再直接维护数组、游标、截断分支。
 * 每个入口都会显式深复制会话，防止后续图层修改反向污染已经记录的历史节点。
 */
export class EditorHistoryController {
  private snapshotsValue: EditorSession[] = [];
  private cursorValue: number = -1;
  private readonly maximumSteps: number;

  constructor(maximumSteps: number) {
    if (!Number.isInteger(maximumSteps) || maximumSteps < 2) {
      throw new Error('编辑历史上限必须是至少 2 的整数');
    }
    this.maximumSteps = maximumSteps;
  }

  reset(session: EditorSession): void {
    this.snapshotsValue = [EditorSessionService.cloneSession(session)];
    this.cursorValue = 0;
  }

  push(session: EditorSession): void {
    if (this.cursorValue < this.snapshotsValue.length - 1) {
      this.snapshotsValue = this.snapshotsValue.slice(0, this.cursorValue + 1);
    }
    this.snapshotsValue.push(EditorSessionService.cloneSession(session));
    if (this.snapshotsValue.length > this.maximumSteps) {
      this.snapshotsValue.splice(0, this.snapshotsValue.length - this.maximumSteps);
    }
    this.cursorValue = this.snapshotsValue.length - 1;
  }

  /** 项目恢复与工作流交付使用同一入口，游标一定会被夹在有效范围内。 */
  replaceAll(snapshots: EditorSession[], cursor: number, currentSession?: EditorSession): void {
    const removedCount = Math.max(0, snapshots.length - this.maximumSteps);
    const copied: EditorSession[] = [];
    for (let index = 0; index < snapshots.length; index += 1) {
      copied.push(EditorSessionService.cloneSession(snapshots[index]));
    }
    while (copied.length > this.maximumSteps) {
      copied.shift();
    }
    if (copied.length === 0) {
      if (currentSession === undefined) {
        this.snapshotsValue = [];
        this.cursorValue = -1;
        return;
      }
      this.reset(currentSession);
      return;
    }
    this.snapshotsValue = copied;
    // 丢弃头部历史后，游标必须同步平移；非整数/非有限游标不能成为数组的字符串属性。
    const adjustedCursor = Number.isInteger(cursor) ? cursor - removedCount : 0;
    this.cursorValue = Math.max(0, Math.min(adjustedCursor, copied.length - 1));
    if (currentSession !== undefined) {
      this.snapshotsValue[this.cursorValue] = EditorSessionService.cloneSession(currentSession);
    }
  }

  replaceCurrent(session: EditorSession): void {
    if (this.cursorValue < 0 || this.cursorValue >= this.snapshotsValue.length) {
      this.reset(session);
      return;
    }
    this.snapshotsValue[this.cursorValue] = EditorSessionService.cloneSession(session);
  }

  undo(): EditorHistoryRestore | undefined {
    return this.restoreAt(this.cursorValue - 1);
  }

  redo(): EditorHistoryRestore | undefined {
    return this.restoreAt(this.cursorValue + 1);
  }

  restoreAt(index: number): EditorHistoryRestore | undefined {
    if (!Number.isInteger(index) || index < 0 || index >= this.snapshotsValue.length) {
      return undefined;
    }
    this.cursorValue = index;
    return {
      session: EditorSessionService.cloneSession(this.snapshotsValue[index]),
      index,
      total: this.snapshotsValue.length
    };
  }

  /** 用户确认从旧节点继续后立即截断未来分支，避免下一次编辑再静默删除。 */
  truncateFuture(): number {
    if (this.cursorValue < 0 || this.cursorValue >= this.snapshotsValue.length - 1) return 0;
    const removed = this.snapshotsValue.length - this.cursorValue - 1;
    this.snapshotsValue = this.snapshotsValue.slice(0, this.cursorValue + 1);
    return removed;
  }

  canUndo(): boolean {
    return this.cursorValue > 0;
  }

  canRedo(): boolean {
    return this.cursorValue >= 0 && this.cursorValue < this.snapshotsValue.length - 1;
  }

  length(): number {
    return this.snapshotsValue.length;
  }

  cursor(): number {
    return this.cursorValue;
  }

  latest(): EditorSession | undefined {
    return this.snapshotsValue.length === 0
      ? undefined : this.snapshotsValue[this.snapshotsValue.length - 1];
  }

  /** 仓储层只序列化，不会修改数组；因此这里返回稳定只读视图，避免保存时再次复制大图层树。 */
  snapshotsForPersistence(): EditorSession[] {
    return this.snapshotsValue;
  }
}
