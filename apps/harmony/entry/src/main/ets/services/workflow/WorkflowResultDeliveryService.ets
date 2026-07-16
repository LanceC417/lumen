import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { EditorLayer, EditorSession } from '../../models/EditorSession';
import {
  WorkflowJob,
  WorkflowOutputArtifact,
  WorkflowTask
} from '../../models/LandscapeWorkflow';
import {
  LUMEN_WORKFLOW_DELIVERY_FILE_KIND,
  LUMEN_WORKFLOW_DELIVERY_SCHEMA_VERSION,
  WorkflowOutputDeliveryIssue,
  WorkflowOutputDeliveryReceipt,
  WorkflowOutputDeliveryResult,
  WorkflowOutputReconcileReport
} from '../../models/WorkflowOutputDelivery';
import { EditorSessionService } from '../editor/EditorSessionService';
import { ImportService } from '../import/ImportService';
import { ProjectRepositoryService } from '../project/ProjectRepositoryService';
import { WorkflowCatalogService } from './WorkflowCatalogService';
import { WorkflowJobService } from './WorkflowJobService';
import {
  findUnclaimedWorkflowOutputLayerId,
  findWorkflowOutputLayerId,
  isWorkflowDiagnosticImage,
  selectAttachableWorkflowImages,
  shouldAttemptWorkflowDelivery
} from './WorkflowOutputDeliveryMath';
import { WorkflowEditableResultService } from './WorkflowEditableResultService';
import { workflowArtifactDisplayName } from './WorkflowEditableResultMath';

const WORKFLOW_DIRECTORY_NAME: string = 'lumen-workflows';
const DELIVERY_DIRECTORY_NAME: string = 'deliveries';
const DELIVERY_FILE_SUFFIX: string = '.workflow-delivery.json';
const MAX_SAFE_ID_LENGTH: number = 128;

/**
 * succeeded 只说明引擎产物已验证；本服务独立完成产物到项目图层的可恢复交付。
 * 回执先于项目写入 pending，项目保存并重新读取验证后才变为 attached。
 */
export class WorkflowResultDeliveryService {
  private static inFlight: Map<string, Promise<WorkflowOutputDeliveryResult>> =
    new Map<string, Promise<WorkflowOutputDeliveryResult>>();
  private static projectInFlight: Map<string, Promise<WorkflowOutputDeliveryResult>> =
    new Map<string, Promise<WorkflowOutputDeliveryResult>>();
  private static deletingProjects: Map<string, number> = new Map<string, number>();

  static async ensureWorkflowOutputAttached(context: common.Context, jobId: string,
    artifactId?: string): Promise<WorkflowOutputDeliveryResult> {
    const normalizedJobId = WorkflowResultDeliveryService.assertSafeId(jobId, '作业');
    const key = `${normalizedJobId}:${artifactId === undefined ? 'primary' : artifactId}`;
    const existing = WorkflowResultDeliveryService.inFlight.get(key);
    if (existing !== undefined) {
      return existing;
    }
    const operation = WorkflowResultDeliveryService.performEnsure(context, normalizedJobId, artifactId);
    WorkflowResultDeliveryService.inFlight.set(key, operation);
    try {
      return await operation;
    } finally {
      WorkflowResultDeliveryService.inFlight.delete(key);
    }
  }

  /**
   * 级联删除的写入屏障：先阻止新的结果交付，再等待该项目已经排队的交付落定。
   * 调用方必须在 finally 中调用 endProjectDeletion。
   */
  static async beginProjectDeletion(projectId: string): Promise<void> {
    const normalizedProjectId = WorkflowResultDeliveryService.assertSafeId(projectId, '项目');
    const currentCount = WorkflowResultDeliveryService.deletingProjects.get(normalizedProjectId);
    WorkflowResultDeliveryService.deletingProjects.set(
      normalizedProjectId, currentCount === undefined ? 1 : currentCount + 1
    );
    const active = WorkflowResultDeliveryService.projectInFlight.get(normalizedProjectId);
    if (active !== undefined) {
      try {
        await active;
      } catch (_error) {
        // 删除只需要等待交付停止；交付失败回执会由级联步骤一并移除。
      }
    }
  }

  static endProjectDeletion(projectId: string): void {
    const normalizedProjectId = WorkflowResultDeliveryService.assertSafeId(projectId, '项目');
    const currentCount = WorkflowResultDeliveryService.deletingProjects.get(normalizedProjectId);
    if (currentCount === undefined || currentCount <= 1) {
      WorkflowResultDeliveryService.deletingProjects.delete(normalizedProjectId);
      return;
    }
    WorkflowResultDeliveryService.deletingProjects.set(normalizedProjectId, currentCount - 1);
  }

  /**
   * 启动可传 retryFailed=true 重试上次存储失败；高频任务刷新使用默认 false，
   * 只处理无回执和崩溃遗留 pending，避免持续冲击故障存储。
   */
  static async reconcileSucceededImageOutputs(context: common.Context, retryFailed: boolean = false,
    projectId?: string): Promise<WorkflowOutputReconcileReport> {
    const report: WorkflowOutputReconcileReport = {
      attachedCount: 0,
      alreadyAttachedCount: 0,
      skippedCount: 0,
      issues: []
    };
    const jobs = WorkflowJobService.listJobs(context, 'succeeded');
    for (let jobIndex = 0; jobIndex < jobs.length; jobIndex += 1) {
      const job = jobs[jobIndex];
      const task = WorkflowJobService.loadTask(context, job.taskId);
      if (task === undefined || (projectId !== undefined && task.projectId !== projectId)) {
        report.skippedCount += 1;
        continue;
      }
      const artifacts = selectAttachableWorkflowImages(job.outputs);
      for (let artifactIndex = 0; artifactIndex < artifacts.length; artifactIndex += 1) {
        const artifact = artifacts[artifactIndex];
        const receipt = WorkflowResultDeliveryService.loadReceipt(context, job.jobId, artifact.artifactId);
        if (!shouldAttemptWorkflowDelivery(receipt === undefined ? undefined : receipt.status, retryFailed)) {
          report.skippedCount += 1;
          continue;
        }
        try {
          const result = await WorkflowResultDeliveryService.ensureWorkflowOutputAttached(
            context, job.jobId, artifact.artifactId
          );
          if (result.status === 'attached') {
            report.attachedCount += 1;
          } else {
            report.alreadyAttachedCount += 1;
          }
        } catch (error) {
          const issue: WorkflowOutputDeliveryIssue = {
            jobId: job.jobId,
            artifactId: artifact.artifactId,
            message: WorkflowResultDeliveryService.errorMessage(error as Error)
          };
          report.issues.push(issue);
        }
      }
    }
    return report;
  }

  static loadReceipt(context: common.Context, jobId: string,
    artifactId: string): WorkflowOutputDeliveryReceipt | undefined {
    WorkflowResultDeliveryService.ensureDirectory(context);
    const normalizedJobId = WorkflowResultDeliveryService.assertSafeId(jobId, '作业');
    const normalizedArtifactId = WorkflowResultDeliveryService.assertSafeId(artifactId, '产物');
    const path = WorkflowResultDeliveryService.receiptPath(context, normalizedJobId, normalizedArtifactId);
    if (!fileIo.accessSync(path)) {
      return undefined;
    }
    try {
      const receipt = JSON.parse(fileIo.readTextSync(path)) as WorkflowOutputDeliveryReceipt;
      if (!WorkflowResultDeliveryService.isValidReceipt(receipt) || receipt.jobId !== normalizedJobId ||
        receipt.artifactId !== normalizedArtifactId) {
        return undefined;
      }
      return WorkflowResultDeliveryService.copyReceipt(receipt);
    } catch (_error) {
      return undefined;
    }
  }

  /** 项目删除日志已落盘后调用；重复删除缺失回执视为成功。 */
  static deleteReceiptsForJobs(context: common.Context, jobIds: string[]): void {
    WorkflowResultDeliveryService.ensureDirectory(context);
    const names = fileIo.listFileSync(WorkflowResultDeliveryService.deliveryDirectory(context));
    for (let jobIndex = 0; jobIndex < jobIds.length; jobIndex += 1) {
      const jobId = WorkflowResultDeliveryService.assertSafeId(jobIds[jobIndex], '作业');
      const prefix = `${jobId}--`;
      for (let nameIndex = 0; nameIndex < names.length; nameIndex += 1) {
        const name = names[nameIndex];
        if (!name.startsWith(prefix) || !name.endsWith(DELIVERY_FILE_SUFFIX)) {
          continue;
        }
        const path = `${WorkflowResultDeliveryService.deliveryDirectory(context)}/${name}`;
        if (fileIo.accessSync(path)) {
          fileIo.unlinkSync(path);
        }
      }
    }
  }

  private static async performEnsure(context: common.Context, jobId: string,
    requestedArtifactId?: string): Promise<WorkflowOutputDeliveryResult> {
    const job = WorkflowJobService.loadJob(context, jobId);
    if (job === undefined || job.status !== 'succeeded') {
      throw new Error('只有已完成的工作流作业可以交付到项目');
    }
    const task = WorkflowJobService.loadTask(context, job.taskId);
    if (task === undefined) {
      throw new Error('工作流任务不存在，无法确定目标项目');
    }
    const artifact = WorkflowResultDeliveryService.resolveArtifact(job, requestedArtifactId);
    if (WorkflowResultDeliveryService.deletingProjects.has(task.projectId)) {
      throw new Error('项目正在删除，不能交付工作流结果');
    }
    const previous = WorkflowResultDeliveryService.projectInFlight.get(task.projectId);
    const operation = WorkflowResultDeliveryService.performProjectEnsureAfter(
      context, job, task, artifact, previous
    );
    WorkflowResultDeliveryService.projectInFlight.set(task.projectId, operation);
    try {
      return await operation;
    } finally {
      if (WorkflowResultDeliveryService.projectInFlight.get(task.projectId) === operation) {
        WorkflowResultDeliveryService.projectInFlight.delete(task.projectId);
      }
    }
  }

  private static async performProjectEnsureAfter(context: common.Context, job: WorkflowJob,
    task: WorkflowTask, artifact: WorkflowOutputArtifact,
    previous?: Promise<WorkflowOutputDeliveryResult>): Promise<WorkflowOutputDeliveryResult> {
    if (previous !== undefined) {
      try {
        await previous;
      } catch (_error) {
        // 同项目上一项失败不应阻塞后续独立产物重试。
      }
    }
    if (WorkflowResultDeliveryService.deletingProjects.has(task.projectId)) {
      throw new Error('项目正在删除，不能交付工作流结果');
    }
    return WorkflowResultDeliveryService.performProjectEnsure(context, job, task, artifact);
  }

  private static async performProjectEnsure(context: common.Context, job: WorkflowJob,
    task: WorkflowTask, artifact: WorkflowOutputArtifact): Promise<WorkflowOutputDeliveryResult> {
    let receipt = WorkflowResultDeliveryService.loadReceipt(context, job.jobId, artifact.artifactId);
    if (receipt !== undefined && (receipt.taskId !== task.taskId || receipt.projectId !== task.projectId ||
      receipt.artifactUri !== artifact.uri)) {
      throw new Error('工作流交付回执与当前任务不一致');
    }
    if (receipt !== undefined && receipt.status === 'attached') {
      const attachedProject = ProjectRepositoryService.loadProjectSnapshot(context, task.projectId);
      const attachedLayer = attachedProject === undefined
        ? undefined
        : WorkflowResultDeliveryService.findLayer(attachedProject, receipt.layerId);
      if (attachedLayer !== undefined && attachedLayer.workflowResult !== undefined) {
        return WorkflowResultDeliveryService.result('already-attached', receipt);
      }
      // 旧回执可能先于可编辑结果快照存在；继续进入幂等迁移，不根据名称或路径猜测配方。
    }

    const project = ProjectRepositoryService.loadProjectSnapshot(context, task.projectId);
    if (project !== undefined) {
      const existingLayerId = findWorkflowOutputLayerId(project.document.layers, job.jobId, artifact.artifactId);
      if (existingLayerId !== undefined) {
        const metadata = WorkflowEditableResultService.createMetadata(context, job.jobId);
        const displayName = WorkflowCatalogService.getContract(job.workflowKind).displayName;
        const diagnostic = isWorkflowDiagnosticImage(artifact.role);
        const upgraded = EditorSessionService.claimWorkflowOutputLayer(
          project, existingLayerId, job.jobId, artifact.artifactId, metadata,
          !diagnostic, workflowArtifactDisplayName(artifact.role, displayName)
        );
        ProjectRepositoryService.saveProject(context, EditorSessionService.markSaved(upgraded));
        receipt = WorkflowResultDeliveryService.attachedReceipt(
          WorkflowResultDeliveryService.pendingReceipt(receipt, job, task, artifact), existingLayerId
        );
        WorkflowResultDeliveryService.writeReceipt(context, receipt);
        return WorkflowResultDeliveryService.result('already-attached', receipt);
      }
    }

    receipt = WorkflowResultDeliveryService.pendingReceipt(receipt, job, task, artifact);
    WorkflowResultDeliveryService.writeReceipt(context, receipt);
    try {
      if (project === undefined) {
        throw new Error('关联项目不存在，处理结果仍保留在任务中');
      }
      let nextProject = project;
      const metadata = WorkflowEditableResultService.createMetadata(context, job.jobId);
      const displayName = WorkflowCatalogService.getContract(job.workflowKind).displayName;
      const diagnostic = isWorkflowDiagnosticImage(artifact.role);
      const layerName = workflowArtifactDisplayName(artifact.role, displayName);
      const legacyLayerId = findUnclaimedWorkflowOutputLayerId(project.document.layers, artifact.uri);
      if (legacyLayerId !== undefined) {
        nextProject = EditorSessionService.claimWorkflowOutputLayer(
          project, legacyLayerId, job.jobId, artifact.artifactId, metadata, !diagnostic, layerName
        );
      } else {
        const asset = await ImportService.createManagedAsset(artifact.uri, `${layerName}.png`);
        // 图像探测是异步的；完成后重新读取项目，避免多个任务同时交付时用旧快照互相覆盖。
        const latestProject = ProjectRepositoryService.loadProjectSnapshot(context, task.projectId);
        if (latestProject === undefined) {
          throw new Error('关联项目在交付期间已被删除');
        }
        const concurrentlyAttachedLayerId = findWorkflowOutputLayerId(
          latestProject.document.layers, job.jobId, artifact.artifactId
        );
        if (concurrentlyAttachedLayerId !== undefined) {
          receipt = WorkflowResultDeliveryService.attachedReceipt(receipt, concurrentlyAttachedLayerId);
          WorkflowResultDeliveryService.writeReceipt(context, receipt);
          return WorkflowResultDeliveryService.result('already-attached', receipt);
        }
        const latestLegacyLayerId = findUnclaimedWorkflowOutputLayerId(latestProject.document.layers, artifact.uri);
        if (latestLegacyLayerId !== undefined) {
          nextProject = EditorSessionService.claimWorkflowOutputLayer(
            latestProject, latestLegacyLayerId, job.jobId, artifact.artifactId, metadata, !diagnostic, layerName
          );
        } else {
          nextProject = EditorSessionService.appendWorkflowOutputLayer(
            latestProject, asset, job.jobId, artifact.artifactId, layerName, metadata, !diagnostic
          );
        }
      }
      const saved = EditorSessionService.markSaved(nextProject);
      ProjectRepositoryService.saveProject(context, saved);
      const verified = ProjectRepositoryService.loadProjectSnapshot(context, task.projectId);
      if (verified === undefined) {
        throw new Error('项目保存后无法重新读取');
      }
      const verifiedLayerId = findWorkflowOutputLayerId(
        verified.document.layers, job.jobId, artifact.artifactId
      );
      if (verifiedLayerId === undefined) {
        throw new Error('项目保存后未找到工作流结果图层');
      }
      receipt = WorkflowResultDeliveryService.attachedReceipt(receipt, verifiedLayerId);
      WorkflowResultDeliveryService.writeReceipt(context, receipt);
      return WorkflowResultDeliveryService.result('attached', receipt);
    } catch (error) {
      receipt.status = 'failed';
      receipt.updatedAt = new Date().toISOString();
      receipt.lastErrorCode = 'PROJECT_DELIVERY_FAILED';
      receipt.lastErrorMessage = WorkflowResultDeliveryService.errorMessage(error as Error);
      try {
        WorkflowResultDeliveryService.writeReceipt(context, receipt);
      } catch (_receiptError) {
      }
      throw new Error(`工作流结果交付失败：${receipt.lastErrorMessage}`);
    }
  }

  private static resolveArtifact(job: WorkflowJob, artifactId?: string): WorkflowOutputArtifact {
    const artifacts = selectAttachableWorkflowImages(job.outputs);
    if (artifactId === undefined) {
      for (let index = 0; index < artifacts.length; index += 1) {
        if (artifacts[index].role.endsWith('-result')) {
          return artifacts[index] as WorkflowOutputArtifact;
        }
      }
      if (artifacts.length === 0) {
        throw new Error('作业没有可挂接到项目的最终图像');
      }
      throw new Error('作业没有可见的最终结果图像');
    }
    const normalized = WorkflowResultDeliveryService.assertSafeId(artifactId, '产物');
    for (let index = 0; index < artifacts.length; index += 1) {
      if (artifacts[index].artifactId === normalized) {
        return artifacts[index] as WorkflowOutputArtifact;
      }
    }
    throw new Error('指定产物不存在或不是最终图像');
  }

  private static findLayer(session: EditorSession, layerId: string): EditorLayer | undefined {
    for (let index = 0; index < session.document.layers.length; index += 1) {
      if (session.document.layers[index].id === layerId) {
        return session.document.layers[index];
      }
    }
    return undefined;
  }

  private static pendingReceipt(existing: WorkflowOutputDeliveryReceipt | undefined, job: WorkflowJob,
    task: WorkflowTask, artifact: WorkflowOutputArtifact): WorkflowOutputDeliveryReceipt {
    const now = new Date().toISOString();
    return {
      kind: LUMEN_WORKFLOW_DELIVERY_FILE_KIND,
      schemaVersion: LUMEN_WORKFLOW_DELIVERY_SCHEMA_VERSION,
      jobId: job.jobId,
      taskId: task.taskId,
      projectId: task.projectId,
      artifactId: artifact.artifactId,
      artifactUri: artifact.uri,
      status: 'pending',
      layerId: existing === undefined ? '' : existing.layerId,
      attemptCount: existing === undefined ? 1 : existing.attemptCount + 1,
      createdAt: existing === undefined ? now : existing.createdAt,
      updatedAt: now,
      attachedAt: '',
      lastErrorCode: '',
      lastErrorMessage: ''
    };
  }

  private static attachedReceipt(receipt: WorkflowOutputDeliveryReceipt,
    layerId: string): WorkflowOutputDeliveryReceipt {
    const now = new Date().toISOString();
    receipt.status = 'attached';
    receipt.layerId = layerId;
    receipt.updatedAt = now;
    receipt.attachedAt = now;
    receipt.lastErrorCode = '';
    receipt.lastErrorMessage = '';
    return receipt;
  }

  private static result(status: 'attached' | 'already-attached',
    receipt: WorkflowOutputDeliveryReceipt): WorkflowOutputDeliveryResult {
    return {
      status,
      jobId: receipt.jobId,
      taskId: receipt.taskId,
      projectId: receipt.projectId,
      artifactId: receipt.artifactId,
      layerId: receipt.layerId
    };
  }

  private static writeReceipt(context: common.Context, receipt: WorkflowOutputDeliveryReceipt): void {
    WorkflowResultDeliveryService.ensureDirectory(context);
    if (!WorkflowResultDeliveryService.isValidReceipt(receipt)) {
      throw new Error('工作流交付回执结构无效');
    }
    const path = WorkflowResultDeliveryService.receiptPath(context, receipt.jobId, receipt.artifactId);
    WorkflowResultDeliveryService.atomicWrite(path, JSON.stringify(receipt, null, 2));
    const verified = WorkflowResultDeliveryService.loadReceipt(context, receipt.jobId, receipt.artifactId);
    if (verified === undefined || verified.status !== receipt.status || verified.attemptCount !== receipt.attemptCount) {
      throw new Error('工作流交付回执保存后校验失败');
    }
  }

  private static isValidReceipt(receipt: WorkflowOutputDeliveryReceipt): boolean {
    if (receipt === undefined || receipt === null || receipt.kind !== LUMEN_WORKFLOW_DELIVERY_FILE_KIND ||
      receipt.schemaVersion !== LUMEN_WORKFLOW_DELIVERY_SCHEMA_VERSION ||
      !WorkflowResultDeliveryService.isSafeId(receipt.jobId) ||
      !WorkflowResultDeliveryService.isSafeId(receipt.taskId) ||
      !WorkflowResultDeliveryService.isSafeId(receipt.projectId) ||
      !WorkflowResultDeliveryService.isSafeId(receipt.artifactId) ||
      typeof receipt.artifactUri !== 'string' || receipt.artifactUri.trim() === '' ||
      (receipt.status !== 'pending' && receipt.status !== 'attached' && receipt.status !== 'failed') ||
      typeof receipt.layerId !== 'string' || !Number.isInteger(receipt.attemptCount) || receipt.attemptCount < 1 ||
      !WorkflowResultDeliveryService.isTimestamp(receipt.createdAt) ||
      !WorkflowResultDeliveryService.isTimestamp(receipt.updatedAt) ||
      typeof receipt.attachedAt !== 'string' || typeof receipt.lastErrorCode !== 'string' ||
      typeof receipt.lastErrorMessage !== 'string') {
      return false;
    }
    if (receipt.status === 'attached') {
      return receipt.layerId.trim() !== '' && WorkflowResultDeliveryService.isTimestamp(receipt.attachedAt) &&
        receipt.lastErrorCode === '' && receipt.lastErrorMessage === '';
    }
    return receipt.attachedAt === '';
  }

  private static ensureDirectory(context: common.Context): void {
    const workflowDirectory = `${context.filesDir}/${WORKFLOW_DIRECTORY_NAME}`;
    if (!fileIo.accessSync(workflowDirectory)) {
      fileIo.mkdirSync(workflowDirectory);
    }
    const deliveryDirectory = WorkflowResultDeliveryService.deliveryDirectory(context);
    if (!fileIo.accessSync(deliveryDirectory)) {
      fileIo.mkdirSync(deliveryDirectory);
    }
  }

  private static deliveryDirectory(context: common.Context): string {
    return `${context.filesDir}/${WORKFLOW_DIRECTORY_NAME}/${DELIVERY_DIRECTORY_NAME}`;
  }

  private static receiptPath(context: common.Context, jobId: string, artifactId: string): string {
    return `${WorkflowResultDeliveryService.deliveryDirectory(context)}/${jobId}--${artifactId}${DELIVERY_FILE_SUFFIX}`;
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
        throw new Error(`交付回执未完整写入：${written}/${encoded.byteLength} 字节`);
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
      throw new Error(`交付回执写入失败：${WorkflowResultDeliveryService.errorMessage(error as Error)}`);
    }
  }

  private static assertSafeId(value: string, label: string): string {
    if (!WorkflowResultDeliveryService.isSafeId(value)) {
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
      const isDigit = code >= 48 && code <= 57;
      const isUppercase = code >= 65 && code <= 90;
      const isLowercase = code >= 97 && code <= 122;
      const isSafePunctuation = code === 45 || code === 46 || code === 95;
      if (!isDigit && !isUppercase && !isLowercase && !isSafePunctuation) {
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

  private static copyReceipt(receipt: WorkflowOutputDeliveryReceipt): WorkflowOutputDeliveryReceipt {
    return JSON.parse(JSON.stringify(receipt)) as WorkflowOutputDeliveryReceipt;
  }
}
