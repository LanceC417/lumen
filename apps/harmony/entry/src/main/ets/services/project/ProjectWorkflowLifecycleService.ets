import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import {
  LUMEN_PROJECT_WORKFLOW_DELETION_FILE_KIND,
  LUMEN_PROJECT_WORKFLOW_DELETION_SCHEMA_VERSION,
  ProjectWorkflowDeletionIssue,
  ProjectWorkflowDeletionJournal,
  ProjectWorkflowDeletionReconcileReport,
  ProjectWorkflowDeletionResult
} from '../../models/ProjectWorkflowDeletion';
import { AssetSetRepositoryService } from '../workflow/AssetSetRepositoryService';
import {
  canDeleteWorkflowAssetSet,
  canDeleteWorkflowOutput,
  uniqueNonEmptyValues
} from '../workflow/WorkflowOutputDeliveryMath';
import { WorkflowJobService, WorkflowProjectRecordSnapshot } from '../workflow/WorkflowJobService';
import { WorkflowResultDeliveryService } from '../workflow/WorkflowResultDeliveryService';
import { ProjectHistoryRepositoryService } from './ProjectHistoryRepositoryService';
import { ProjectRepositoryService } from './ProjectRepositoryService';

const WORKFLOW_DIRECTORY_NAME: string = 'lumen-workflows';
const DELETION_DIRECTORY_NAME: string = 'project-deletions';
const DELETION_FILE_SUFFIX: string = '.project-deletion.json';
const WORKFLOW_OUTPUT_DIRECTORY_NAME: string = 'lumen-workflow-outputs';
const MAX_SAFE_ID_LENGTH: number = 128;

interface WorkflowOutputDeletionSummary {
  deletedCount: number;
  retainedCount: number;
}

/** 删除日志已经生效后的失败；页面必须按正文状态处理，不能一律保留旧编辑会话。 */
export class ProjectWorkflowDeletionError extends Error {
  projectId: string;
  projectState: 'deleted' | 'retained' | 'unknown';

  constructor(projectId: string, projectState: 'deleted' | 'retained' | 'unknown', detail: string) {
    const summary = projectState === 'deleted' ? '项目已删除，关联清理待重试'
      : projectState === 'retained' ? '项目正文仍保留，删除请求待重试' : '删除状态暂时无法确认，删除请求待重试';
    super(`${summary}：${detail}`);
    this.name = 'ProjectWorkflowDeletionError';
    this.projectId = projectId;
    this.projectState = projectState;
  }
}

/** 项目主体、任务记录、素材集、输出和交付回执的可恢复级联边界。 */
export class ProjectWorkflowLifecycleService {
  private static inFlight: Map<string, Promise<ProjectWorkflowDeletionResult>> =
    new Map<string, Promise<ProjectWorkflowDeletionResult>>();
  private static deletedProjectIds: Set<string> = new Set<string>();

  static isProjectSaveBlocked(context: common.Context, projectId: string): boolean {
    // 日志完成后可能仍有旧异步快照返回；本进程墓碑继续阻止它重建相同 ID。
    return ProjectWorkflowLifecycleService.deletedProjectIds.has(projectId) ||
      ProjectWorkflowLifecycleService.hasPendingDeletion(context, projectId);
  }

  /** 包含等待交付屏障的事务和跨进程日志；损坏日志也不能被新保存悄悄覆盖。 */
  static hasPendingDeletion(context: common.Context, projectId: string): boolean {
    ProjectWorkflowLifecycleService.assertSafeId(projectId, '项目');
    if (ProjectWorkflowLifecycleService.inFlight.has(projectId)) return true;
    try {
      return fileIo.accessSync(ProjectWorkflowLifecycleService.journalPath(context, projectId));
    } catch (error) {
      // 日志状态未知时中止保存；错误必须交给页面反馈，不能按“不在删除中”继续写入。
      throw new Error(`无法读取项目删除状态：${ProjectWorkflowLifecycleService.errorMessage(error as Error)}`);
    }
  }

  static async deleteProjectCascade(context: common.Context,
    projectId: string): Promise<ProjectWorkflowDeletionResult> {
    const normalizedProjectId = ProjectWorkflowLifecycleService.assertSafeId(projectId, '项目');
    const existing = ProjectWorkflowLifecycleService.inFlight.get(normalizedProjectId);
    if (existing !== undefined) {
      return existing;
    }
    const operation = ProjectWorkflowLifecycleService.prepareAndDelete(context, normalizedProjectId);
    ProjectWorkflowLifecycleService.inFlight.set(normalizedProjectId, operation);
    try {
      return await operation;
    } finally {
      ProjectWorkflowLifecycleService.inFlight.delete(normalizedProjectId);
    }
  }

  /** 启动时继续用户已经确认、但上次进程未完成的删除事务。 */
  static async reconcilePendingProjectDeletions(
    context: common.Context
  ): Promise<ProjectWorkflowDeletionReconcileReport> {
    ProjectWorkflowLifecycleService.ensureDirectories(context);
    const report: ProjectWorkflowDeletionReconcileReport = { completedCount: 0, issues: [] };
    const directory = ProjectWorkflowLifecycleService.deletionDirectory(context);
    const names = fileIo.listFileSync(directory);
    for (let index = 0; index < names.length; index += 1) {
      const name = names[index];
      if (!name.endsWith(DELETION_FILE_SUFFIX)) {
        continue;
      }
      const journal = ProjectWorkflowLifecycleService.readJournal(`${directory}/${name}`);
      if (journal === undefined) {
        report.issues.push({ projectId: '', message: `删除日志损坏：${name}` });
        continue;
      }
      try {
        await WorkflowResultDeliveryService.beginProjectDeletion(journal.projectId);
        try {
          const result = await ProjectWorkflowLifecycleService.performDeletion(context, journal);
          if (result.retainedAssetSetCount === 0 && result.retainedOutputCount === 0) {
            report.completedCount += 1;
          }
        } finally {
          WorkflowResultDeliveryService.endProjectDeletion(journal.projectId);
        }
      } catch (error) {
        const issue: ProjectWorkflowDeletionIssue = {
          projectId: journal.projectId,
          message: ProjectWorkflowLifecycleService.errorMessage(error as Error)
        };
        report.issues.push(issue);
      }
    }
    return report;
  }

  private static async prepareAndDelete(context: common.Context,
    projectId: string): Promise<ProjectWorkflowDeletionResult> {
    ProjectWorkflowLifecycleService.ensureDirectories(context);
    await WorkflowResultDeliveryService.beginProjectDeletion(projectId);
    try {
      let journal = ProjectWorkflowLifecycleService.loadJournal(context, projectId);
      if (journal === undefined) {
        const snapshot = WorkflowJobService.collectProjectRecords(context, projectId);
        if (snapshot.hasActiveExecution) {
          throw new Error('项目仍有正在执行的工作流，请先停止任务再删除');
        }
        journal = ProjectWorkflowLifecycleService.createJournal(snapshot);
        ProjectWorkflowLifecycleService.writeJournal(context, journal);
      }
      return await ProjectWorkflowLifecycleService.performDeletion(context, journal);
    } finally {
      WorkflowResultDeliveryService.endProjectDeletion(projectId);
    }
  }

  private static async performDeletion(context: common.Context,
    journal: ProjectWorkflowDeletionJournal): Promise<ProjectWorkflowDeletionResult> {
    try {
      const projectExisted = ProjectRepositoryService.projectExists(context, journal.projectId);
      // 历史先删除，避免目标项目自己的撤销快照阻止它的专属资产被回收。
      ProjectHistoryRepositoryService.delete(context, journal.projectId);
      if (projectExisted && !ProjectRepositoryService.deleteProject(context, journal.projectId)) {
        throw new Error('项目主体删除失败');
      }
      ProjectWorkflowLifecycleService.deletedProjectIds.add(journal.projectId);
      return await ProjectWorkflowLifecycleService.cleanupDeletedProject(context, journal, projectExisted);
    } catch (error) {
      let projectState: 'deleted' | 'retained' | 'unknown' = 'unknown';
      try {
        // unlink 之后索引更新也可能抛错，必须重新确认正文，不能只看 deleteProject 返回值。
        projectState = ProjectRepositoryService.projectExists(context, journal.projectId) ? 'retained' : 'deleted';
      } catch (_statusError) {
        // 存储不可访问时不猜测；日志继续阻止保存，用户会话仍保留。
      }
      if (projectState === 'deleted') ProjectWorkflowLifecycleService.deletedProjectIds.add(journal.projectId);
      throw new ProjectWorkflowDeletionError(journal.projectId, projectState,
        ProjectWorkflowLifecycleService.errorMessage(error as Error));
    }
  }

  private static async cleanupDeletedProject(context: common.Context,
    journal: ProjectWorkflowDeletionJournal, projectExisted: boolean): Promise<ProjectWorkflowDeletionResult> {
    WorkflowJobService.deleteRecordFiles(context, journal.taskIds, journal.jobIds);
    WorkflowResultDeliveryService.deleteReceiptsForJobs(context, journal.jobIds);

    const referencedUris = ProjectWorkflowLifecycleService.collectAllReferencedAssetUris(context);
    let deletedAssetSetCount = 0;
    let retainedAssetSetCount = 0;
    for (let index = 0; index < journal.assetSetIds.length; index += 1) {
      const assetSetId = journal.assetSetIds[index];
      const localUris = ProjectWorkflowLifecycleService.collectAssetSetPayloadUris(context, assetSetId);
      const canDelete = canDeleteWorkflowAssetSet(
        localUris,
        referencedUris,
        WorkflowJobService.isAssetSetReferenced(context, assetSetId)
      );
      if (!canDelete) {
        retainedAssetSetCount += 1;
        continue;
      }
      if (!AssetSetRepositoryService.delete(context, assetSetId)) {
        throw new Error(`素材集 ${assetSetId} 未能完整删除`);
      }
      deletedAssetSetCount += 1;
    }

    const remainingJobOutputUris = WorkflowJobService.collectOutputUris(context);
    const outputResult = ProjectWorkflowLifecycleService.deleteWorkflowOutputs(
      context, journal.outputUris, referencedUris, remainingJobOutputUris
    );
    const result: ProjectWorkflowDeletionResult = {
      projectId: journal.projectId,
      projectExisted,
      deletedTaskCount: journal.taskIds.length,
      deletedJobCount: journal.jobIds.length,
      deletedAssetSetCount,
      retainedAssetSetCount,
      deletedOutputCount: outputResult.deletedCount,
      retainedOutputCount: outputResult.retainedCount
    };
    if (retainedAssetSetCount === 0 && outputResult.retainedCount === 0) {
      ProjectWorkflowLifecycleService.removeJournal(context, journal.projectId);
    } else {
      journal.updatedAt = new Date().toISOString();
      ProjectWorkflowLifecycleService.writeJournal(context, journal);
    }
    return result;
  }

  private static createJournal(snapshot: WorkflowProjectRecordSnapshot): ProjectWorkflowDeletionJournal {
    const outputUris: string[] = [];
    for (let index = 0; index < snapshot.outputs.length; index += 1) {
      outputUris.push(snapshot.outputs[index].uri);
    }
    const now = new Date().toISOString();
    return {
      kind: LUMEN_PROJECT_WORKFLOW_DELETION_FILE_KIND,
      schemaVersion: LUMEN_PROJECT_WORKFLOW_DELETION_SCHEMA_VERSION,
      projectId: snapshot.projectId,
      taskIds: uniqueNonEmptyValues(snapshot.taskIds),
      jobIds: uniqueNonEmptyValues(snapshot.jobIds),
      assetSetIds: uniqueNonEmptyValues(snapshot.assetSetIds),
      outputUris: uniqueNonEmptyValues(outputUris),
      createdAt: now,
      updatedAt: now
    };
  }

  private static collectAllReferencedAssetUris(context: common.Context): string[] {
    const values = ProjectRepositoryService.collectReferencedAssetUris(context);
    const historyValues = ProjectHistoryRepositoryService.collectReferencedAssetUris(context);
    for (let index = 0; index < historyValues.length; index += 1) {
      values.push(historyValues[index]);
    }
    return uniqueNonEmptyValues(values);
  }

  private static collectAssetSetPayloadUris(context: common.Context, assetSetId: string): string[] {
    const result: string[] = [];
    const assetSet = AssetSetRepositoryService.load(context, assetSetId);
    if (assetSet !== undefined) {
      for (let index = 0; index < assetSet.assets.length; index += 1) {
        result.push(assetSet.assets[index].localUri);
        if (assetSet.assets[index].rawSourceUri !== undefined) {
          result.push(assetSet.assets[index].rawSourceUri as string);
        }
      }
    }
    const payloadDirectory = `${context.filesDir}/${WORKFLOW_DIRECTORY_NAME}/assets/${assetSetId}`;
    if (fileIo.accessSync(payloadDirectory)) {
      const names = fileIo.listFileSync(payloadDirectory);
      for (let index = 0; index < names.length; index += 1) {
        result.push(`${payloadDirectory}/${names[index]}`);
      }
    }
    return uniqueNonEmptyValues(result);
  }

  private static deleteWorkflowOutputs(context: common.Context, candidates: string[], referencedUris: string[],
    remainingJobOutputUris: string[]): WorkflowOutputDeletionSummary {
    const uniqueCandidates = uniqueNonEmptyValues(candidates);
    const outputRoot = `${context.filesDir}/${WORKFLOW_OUTPUT_DIRECTORY_NAME}`;
    const candidateDirectories: string[] = [];
    let deletedCount = 0;
    let retainedCount = 0;
    for (let index = 0; index < uniqueCandidates.length; index += 1) {
      const uri = uniqueCandidates[index];
      const directory = ProjectWorkflowLifecycleService.parentDirectory(uri);
      if (directory !== '' && candidateDirectories.indexOf(directory) < 0) {
        candidateDirectories.push(directory);
      }
      if (!uri.startsWith(`${outputRoot}/`) ||
        !canDeleteWorkflowOutput(uri, referencedUris, remainingJobOutputUris)) {
        retainedCount += 1;
        continue;
      }
      if (fileIo.accessSync(uri)) {
        try {
          fileIo.unlinkSync(uri);
        } catch (error) {
          throw new Error(`工作流输出删除失败：${ProjectWorkflowLifecycleService.errorMessage(error as Error)}`);
        }
      }
      deletedCount += 1;
    }
    for (let index = 0; index < candidateDirectories.length; index += 1) {
      ProjectWorkflowLifecycleService.cleanupOutputDirectory(
        candidateDirectories[index], outputRoot, referencedUris, remainingJobOutputUris
      );
    }
    const result: WorkflowOutputDeletionSummary = { deletedCount, retainedCount };
    return result;
  }

  private static cleanupOutputDirectory(directory: string, outputRoot: string, referencedUris: string[],
    remainingJobOutputUris: string[]): void {
    if (!directory.startsWith(`${outputRoot}/`) || !fileIo.accessSync(directory)) {
      return;
    }
    const nestedSuffix = directory.substring(outputRoot.length + 1);
    if (nestedSuffix === '' || nestedSuffix.indexOf('/') >= 0) {
      return;
    }
    const names = fileIo.listFileSync(directory);
    for (let index = 0; index < names.length; index += 1) {
      const child = `${directory}/${names[index]}`;
      if (!canDeleteWorkflowOutput(child, referencedUris, remainingJobOutputUris)) {
        continue;
      }
      try {
        fileIo.unlinkSync(child);
      } catch (error) {
        throw new Error(`工作流输出目录清理失败：${ProjectWorkflowLifecycleService.errorMessage(error as Error)}`);
      }
    }
    if (fileIo.accessSync(directory) && fileIo.listFileSync(directory).length === 0) {
      try {
        fileIo.rmdirSync(directory);
      } catch (error) {
        throw new Error(`工作流输出目录删除失败：${ProjectWorkflowLifecycleService.errorMessage(error as Error)}`);
      }
    }
  }

  private static parentDirectory(path: string): string {
    const separatorIndex = path.lastIndexOf('/');
    return separatorIndex <= 0 ? '' : path.substring(0, separatorIndex);
  }

  private static loadJournal(context: common.Context,
    projectId: string): ProjectWorkflowDeletionJournal | undefined {
    const path = ProjectWorkflowLifecycleService.journalPath(context, projectId);
    return ProjectWorkflowLifecycleService.readJournal(path);
  }

  private static readJournal(path: string): ProjectWorkflowDeletionJournal | undefined {
    if (!fileIo.accessSync(path)) {
      return undefined;
    }
    try {
      const journal = JSON.parse(fileIo.readTextSync(path)) as ProjectWorkflowDeletionJournal;
      return ProjectWorkflowLifecycleService.isValidJournal(journal) ? journal : undefined;
    } catch (_error) {
      return undefined;
    }
  }

  private static writeJournal(context: common.Context, journal: ProjectWorkflowDeletionJournal): void {
    ProjectWorkflowLifecycleService.ensureDirectories(context);
    if (!ProjectWorkflowLifecycleService.isValidJournal(journal)) {
      throw new Error('项目删除日志结构无效');
    }
    const path = ProjectWorkflowLifecycleService.journalPath(context, journal.projectId);
    ProjectWorkflowLifecycleService.atomicWrite(path, JSON.stringify(journal, null, 2));
    if (ProjectWorkflowLifecycleService.loadJournal(context, journal.projectId) === undefined) {
      throw new Error('项目删除日志保存后校验失败');
    }
  }

  private static removeJournal(context: common.Context, projectId: string): void {
    const path = ProjectWorkflowLifecycleService.journalPath(context, projectId);
    if (fileIo.accessSync(path)) {
      fileIo.unlinkSync(path);
    }
    if (fileIo.accessSync(path)) {
      throw new Error('项目删除日志完成后无法移除');
    }
  }

  private static isValidJournal(journal: ProjectWorkflowDeletionJournal): boolean {
    if (journal === undefined || journal === null ||
      journal.kind !== LUMEN_PROJECT_WORKFLOW_DELETION_FILE_KIND ||
      journal.schemaVersion !== LUMEN_PROJECT_WORKFLOW_DELETION_SCHEMA_VERSION ||
      !ProjectWorkflowLifecycleService.isSafeId(journal.projectId) ||
      !Array.isArray(journal.taskIds) || !Array.isArray(journal.jobIds) ||
      !Array.isArray(journal.assetSetIds) || !Array.isArray(journal.outputUris) ||
      !ProjectWorkflowLifecycleService.isTimestamp(journal.createdAt) ||
      !ProjectWorkflowLifecycleService.isTimestamp(journal.updatedAt)) {
      return false;
    }
    for (let index = 0; index < journal.taskIds.length; index += 1) {
      if (!ProjectWorkflowLifecycleService.isSafeId(journal.taskIds[index])) {
        return false;
      }
    }
    for (let index = 0; index < journal.jobIds.length; index += 1) {
      if (!ProjectWorkflowLifecycleService.isSafeId(journal.jobIds[index])) {
        return false;
      }
    }
    for (let index = 0; index < journal.assetSetIds.length; index += 1) {
      if (!ProjectWorkflowLifecycleService.isSafeId(journal.assetSetIds[index])) {
        return false;
      }
    }
    for (let index = 0; index < journal.outputUris.length; index += 1) {
      if (typeof journal.outputUris[index] !== 'string' || journal.outputUris[index].trim() === '') {
        return false;
      }
    }
    return true;
  }

  private static ensureDirectories(context: common.Context): void {
    const workflowDirectory = `${context.filesDir}/${WORKFLOW_DIRECTORY_NAME}`;
    if (!fileIo.accessSync(workflowDirectory)) {
      fileIo.mkdirSync(workflowDirectory);
    }
    const deletionDirectory = ProjectWorkflowLifecycleService.deletionDirectory(context);
    if (!fileIo.accessSync(deletionDirectory)) {
      fileIo.mkdirSync(deletionDirectory);
    }
  }

  private static deletionDirectory(context: common.Context): string {
    return `${context.filesDir}/${WORKFLOW_DIRECTORY_NAME}/${DELETION_DIRECTORY_NAME}`;
  }

  private static journalPath(context: common.Context, projectId: string): string {
    return `${ProjectWorkflowLifecycleService.deletionDirectory(context)}/${projectId}${DELETION_FILE_SUFFIX}`;
  }

  private static atomicWrite(path: string, content: string): void {
    const temporaryPath = `${path}.tmp-${util.generateRandomUUID()}`;
    let file: fileIo.File | undefined = undefined;
    try {
      file = fileIo.openSync(
        temporaryPath,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      const encoded = new util.TextEncoder('utf-8').encodeInto(content);
      const written = fileIo.writeSync(file.fd, encoded.buffer);
      if (written !== encoded.byteLength) {
        throw new Error(`项目删除日志未完整写入：${written}/${encoded.byteLength} 字节`);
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
      throw new Error(`项目删除日志写入失败：${ProjectWorkflowLifecycleService.errorMessage(error as Error)}`);
    }
  }

  private static assertSafeId(value: string, label: string): string {
    if (!ProjectWorkflowLifecycleService.isSafeId(value)) {
      throw new Error(`${label} ID 无效`);
    }
    return value;
  }

  private static isSafeId(value: string): boolean {
    if (typeof value !== 'string' || value.length < 1 || value.length > MAX_SAFE_ID_LENGTH ||
      value === '.' || value === '..') {
      return false;
    }
    for (let index = 0; index < value.length; index += 1) {
      const code = value.charCodeAt(index);
      const digit = code >= 48 && code <= 57;
      const uppercase = code >= 65 && code <= 90;
      const lowercase = code >= 97 && code <= 122;
      const punctuation = code === 45 || code === 46 || code === 95;
      if (!digit && !uppercase && !lowercase && !punctuation) {
        return false;
      }
    }
    return true;
  }

  private static isTimestamp(value: string): boolean {
    return typeof value === 'string' && value !== '' && Number.isFinite(Date.parse(value));
  }

  private static errorMessage(error: Error): string {
    return error.message === undefined || error.message.trim() === '' ? '未知存储错误' : error.message;
  }
}
