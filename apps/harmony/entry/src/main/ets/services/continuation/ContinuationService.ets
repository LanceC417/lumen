import { common, Want } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { EditorLayer, EditorSession } from '../../models/EditorSession';
import { ProjectMetadata } from '../../models/ProjectStorage';
import {
  AssetSet,
  LandscapeWorkflowKind,
  WorkflowJob,
  WorkflowJobStatus,
  WorkflowParameters,
  WorkflowTask
} from '../../models/LandscapeWorkflow';
import { EditorSessionService } from '../editor/EditorSessionService';
import { ProjectRepositoryService } from '../project/ProjectRepositoryService';
import { AssetSetRepositoryService } from '../workflow/AssetSetRepositoryService';
import { WorkflowJobService } from '../workflow/WorkflowJobService';
import {
  buildContinuationMissingMessage,
  continuationChecksum,
  ContinuationReferenceLike,
  isSafeContinuationFileName,
  LUMEN_CONTINUATION_KIND,
  LUMEN_CONTINUATION_PENDING_NOTICE_KEY,
  LUMEN_CONTINUATION_SCHEMA_VERSION,
  LUMEN_CONTINUATION_WANT_KEY,
  resolveContinuationConflict,
  uniqueContinuationReferences
} from './ContinuationMath';

const SNAPSHOT_FILE_PREFIX: string = 'lumen-continuation-';
const MAX_SNAPSHOT_BYTES: number = 8 * 1024 * 1024;
const MAX_INLINE_SNAPSHOT_BYTES: number = 40 * 1024;
const MAX_WORKFLOW_SNAPSHOTS: number = 8;
const MAX_DISTRIBUTED_SNAPSHOTS: number = 8;

export interface ContinuationAssetReference extends ContinuationReferenceLike {
  kind: string;
}

export interface ContinuationWorkflowSnapshot {
  taskId: string;
  jobId: string;
  assetSetId: string;
  assetSetName: string;
  workflowKind: LandscapeWorkflowKind;
  selectedAssetIds: string[];
  referenceAssetId: string;
  parameters: WorkflowParameters;
  jobStatus: WorkflowJobStatus | 'not-started';
  phase: string;
  completedUnits: number;
  totalUnits: number;
  checkpointUpdatedAt: string;
  completedAssetIds: string[];
  temporaryOutputUris: string[];
}

export interface ContinuationSnapshot {
  kind: string;
  schemaVersion: number;
  savedAt: string;
  sourceProjectUpdatedAt: string;
  session: EditorSession;
  workflows: ContinuationWorkflowSnapshot[];
  assetReferences: ContinuationAssetReference[];
  liveSessionWasDirty: boolean;
}

interface ContinuationEnvelope {
  kind: string;
  schemaVersion: number;
  savedAt: string;
  projectId: string;
  projectName: string;
  snapshotFileName: string;
  snapshotChecksum: string;
  snapshotLength: number;
  inlineSnapshot: string;
}

export interface ContinuationRestoreNotice {
  projectId: string;
  projectName: string;
  message: string;
  missingAssetLabels: string[];
  workflowSummary: string;
  conflictCopyCreated: boolean;
  restoredAt: string;
}

export interface ContinuationPrepareResult {
  accepted: boolean;
  projectId: string;
  message: string;
}

export interface ContinuationRestoreResult {
  restored: boolean;
  notice?: ContinuationRestoreNotice;
  message: string;
}

/**
 * HarmonyOS UIAbility 接续适配层。
 *
 * - 源端把当前内存会话先原子保存为真实项目。
 * - Want 只传包含完整性摘要的轻量 JSON；较大项目快照放在 distributedFilesDir。
 * - RAW、中间像素和外部素材只传引用 + 大小/时间摘要，不伪装已上传。
 */
export class ContinuationService {
  private static activeSession: EditorSession | undefined = undefined;

  /** 页面每次替换 EditorSession 时同步这份内存桥，onContinue 才能捕获未到定时自动保存的最新现场。 */
  static publishActiveSession(session: EditorSession): void {
    // 同一 Ability 进程中的页面与 onContinue 共享模块单例。只持有当前不可变
    // 会话引用，避免每次拖动滑块都 JSON.stringify 大项目导致掉帧。
    ContinuationService.activeSession = session;
  }

  /**
   * Ability 进入后台时同步保存最新内存会话。
   *
   * 页面自动保存带有短防抖窗口；系统可能在窗口结束前回收进程，因此不能只依赖页面定时器。
   * 这里复用项目仓储的临时文件 + fsync + 原子替换，失败由 Ability 记录并在下次前台保存时重试。
   */
  static flushActiveSession(context: common.Context): boolean {
    const active = ContinuationService.activeSession;
    if (active === undefined || active.document === undefined ||
      active.document.projectId.trim() === '' || !active.dirty) {
      return false;
    }
    const saved = EditorSessionService.markSaved(active);
    ProjectRepositoryService.saveProject(context, saved);
    ContinuationService.activeSession = saved;
    return true;
  }

  /** 由 UIAbility.onContinue 调用，成功后直接填充系统 WantParams。 */
  static prepareContinuation(context: common.Context,
    wantParam: Record<string, Object>): ContinuationPrepareResult {
    const active = ContinuationService.resolveActiveSession(context);
    if (active === undefined) {
      return { accepted: false, projectId: '', message: '当前没有可接续的项目' };
    }

    try {
      const liveWasDirty = active.dirty;
      const savedSession = liveWasDirty
        ? EditorSessionService.markSaved(active)
        : EditorSessionService.cloneSession(active);
      savedSession.dirty = false;
      const metadata = ProjectRepositoryService.saveProject(context, savedSession);
      ContinuationService.publishActiveSession(savedSession);

      const snapshot = ContinuationService.buildSnapshot(context, savedSession, metadata.updatedAt, liveWasDirty);
      const serialized = JSON.stringify(snapshot);
      const serializedBytes = ContinuationService.utf8ByteLength(serialized);
      if (serializedBytes < 1 || serializedBytes > MAX_SNAPSHOT_BYTES) {
        throw new Error('项目现场超过 8 MB，请先结束不需要的任务再接续');
      }
      const fileName = ContinuationService.createSnapshotFileName(savedSession.document.projectId);
      const path = `${context.distributedFilesDir}/${fileName}`;
      ContinuationService.atomicWrite(path, serialized);
      const checksum = continuationChecksum(serialized);
      const envelope: ContinuationEnvelope = {
        kind: LUMEN_CONTINUATION_KIND,
        schemaVersion: LUMEN_CONTINUATION_SCHEMA_VERSION,
        savedAt: snapshot.savedAt,
        projectId: savedSession.document.projectId,
        projectName: savedSession.document.projectName,
        snapshotFileName: fileName,
        snapshotChecksum: checksum,
        snapshotLength: serialized.length,
        inlineSnapshot: serializedBytes <= MAX_INLINE_SNAPSHOT_BYTES ? serialized : ''
      };
      wantParam[LUMEN_CONTINUATION_WANT_KEY] = JSON.stringify(envelope);
      ContinuationService.cleanupDistributedSnapshots(context, fileName);
      return {
        accepted: true,
        projectId: savedSession.document.projectId,
        message: `已保存“${savedSession.document.projectName}”的轻量编辑现场`
      };
    } catch (error) {
      return {
        accepted: false,
        projectId: active.document.projectId,
        message: (error as Error).message === '' ? '编辑现场保存失败' : (error as Error).message
      };
    }
  }

  /** 冷启动 onCreate 和热启动 onNewWant 共用同一恢复路径。 */
  static restoreFromWant(context: common.Context, want: Want): ContinuationRestoreResult {
    const envelopeText = ContinuationService.readWantString(want, LUMEN_CONTINUATION_WANT_KEY);
    if (envelopeText === '') {
      return { restored: false, message: '本次启动不包含 Lumen 接续现场' };
    }

    try {
      const envelope = JSON.parse(envelopeText) as ContinuationEnvelope;
      ContinuationService.assertValidEnvelope(envelope);
      const serialized = ContinuationService.readSnapshotText(context, envelope);
      if (ContinuationService.utf8ByteLength(serialized) > MAX_SNAPSHOT_BYTES ||
        serialized.length !== envelope.snapshotLength ||
        continuationChecksum(serialized) !== envelope.snapshotChecksum) {
        throw new Error('接续快照不完整，已拒绝覆盖本机项目');
      }
      const snapshot = JSON.parse(serialized) as ContinuationSnapshot;
      ContinuationService.assertValidSnapshot(snapshot, envelope);
      const restored = ContinuationService.restoreSnapshot(context, snapshot);
      AppStorage.setOrCreate<string>(LUMEN_CONTINUATION_PENDING_NOTICE_KEY, JSON.stringify(restored));
      ContinuationService.publishActiveSession(
        ProjectRepositoryService.loadProjectSnapshot(context, restored.projectId) as EditorSession
      );
      return { restored: true, notice: restored, message: restored.message };
    } catch (error) {
      return {
        restored: false,
        message: (error as Error).message === '' ? '接续现场恢复失败' : (error as Error).message
      };
    }
  }

  /** 页面首帧或热接续事件消费一次；消费后立即清空，避免普通启动反复弹提示。 */
  static consumePendingRestoreNotice(): ContinuationRestoreNotice | undefined {
    const serialized = AppStorage.get<string>(LUMEN_CONTINUATION_PENDING_NOTICE_KEY);
    if (serialized === undefined || serialized.trim() === '') {
      return undefined;
    }
    AppStorage.setOrCreate<string>(LUMEN_CONTINUATION_PENDING_NOTICE_KEY, '');
    try {
      const notice = JSON.parse(serialized) as ContinuationRestoreNotice;
      return ContinuationService.isValidNotice(notice) ? notice : undefined;
    } catch (_error) {
      return undefined;
    }
  }

  private static resolveActiveSession(context: common.Context): EditorSession | undefined {
    const live = ContinuationService.activeSession;
    if (live !== undefined && live.document !== undefined && live.document.projectId.trim() !== '') {
      // saveProject 会执行完整结构校验，这里不用不安全反射猜测模型。
      return live;
    }
    const projects = ProjectRepositoryService.listProjects(context);
    if (projects.length === 0) {
      return undefined;
    }
    return ProjectRepositoryService.loadProjectSnapshot(context, projects[0].projectId);
  }

  private static buildSnapshot(context: common.Context, session: EditorSession,
    projectUpdatedAt: string, liveWasDirty: boolean): ContinuationSnapshot {
    const references: ContinuationAssetReference[] = [];
    ContinuationService.collectSessionReferences(session, references);
    const workflows = ContinuationService.collectWorkflowSnapshots(context, session.document.projectId, references);
    return {
      kind: LUMEN_CONTINUATION_KIND,
      schemaVersion: LUMEN_CONTINUATION_SCHEMA_VERSION,
      savedAt: new Date().toISOString(),
      sourceProjectUpdatedAt: projectUpdatedAt,
      session: EditorSessionService.cloneSession(session),
      workflows,
      assetReferences: ContinuationService.copyUniqueReferences(references),
      liveSessionWasDirty: liveWasDirty
    };
  }

  private static collectSessionReferences(session: EditorSession,
    references: ContinuationAssetReference[]): void {
    if (session.document.hasImportedAsset) {
      ContinuationService.addReference(
        references,
        session.document.importedAsset.uri,
        session.document.importedAsset.fileName,
        'project-import'
      );
      ContinuationService.addReference(
        references,
        session.document.importedAsset.displayUri,
        `${session.document.importedAsset.fileName} 显示预览`,
        'project-import'
      );
    }
    for (let index = 0; index < session.document.layers.length; index += 1) {
      const layer = session.document.layers[index];
      ContinuationService.addLayerReferences(references, layer);
    }
  }

  private static addLayerReferences(references: ContinuationAssetReference[], layer: EditorLayer): void {
    ContinuationService.addReference(references, layer.assetUri, `图层“${layer.name}”`, 'layer');
    ContinuationService.addReference(references, layer.displayAssetUri, `图层预览“${layer.name}”`, 'layer');
    ContinuationService.addReference(references, layer.rawSourceUri, `原始 RAW“${layer.name}”`, 'raw');
    ContinuationService.addReference(references, layer.maskUri, `蒙版“${layer.name}”`, 'mask');
    ContinuationService.addReference(
      references, layer.maskGradientEdit?.baseMaskUri, `渐变蒙版基线“${layer.name}”`, 'mask'
    );
    if (layer.lut !== undefined) {
      ContinuationService.addReference(references, layer.lut.lutUri, `LUT“${layer.lut.name}”`, 'lut');
    }
    if (layer.workflowResult === undefined) {
      return;
    }
    for (let sourceIndex = 0; sourceIndex < layer.workflowResult.sourceAssets.length; sourceIndex += 1) {
      const source = layer.workflowResult.sourceAssets[sourceIndex];
      ContinuationService.addReference(references, source.localUri, `合成源“${source.displayName}”`, 'workflow-source');
      ContinuationService.addReference(references, source.rawSourceUri, `合成 RAW“${source.displayName}”`, 'raw');
    }
    for (let artifactIndex = 0; artifactIndex < layer.workflowResult.artifacts.length; artifactIndex += 1) {
      const artifact = layer.workflowResult.artifacts[artifactIndex];
      ContinuationService.addReference(references, artifact.uri, `合成产物“${artifact.role}”`, 'workflow-output');
    }
  }

  private static collectWorkflowSnapshots(context: common.Context, projectId: string,
    references: ContinuationAssetReference[]): ContinuationWorkflowSnapshot[] {
    const tasks = WorkflowJobService.listTasks(context);
    const jobs = WorkflowJobService.listJobs(context);
    const snapshots: ContinuationWorkflowSnapshot[] = [];
    for (let taskIndex = 0; taskIndex < tasks.length && snapshots.length < MAX_WORKFLOW_SNAPSHOTS; taskIndex += 1) {
      const task = tasks[taskIndex];
      if (task.projectId !== projectId) {
        continue;
      }
      const job = ContinuationService.findLatestJob(jobs, task.taskId);
      const assetSet = AssetSetRepositoryService.load(context, task.assetSetId);
      if (assetSet !== undefined) {
        ContinuationService.collectAssetSetReferences(assetSet, task, references);
      }
      snapshots.push(ContinuationService.createWorkflowSnapshot(task, job, assetSet));
      if (job !== undefined) {
        for (let outputIndex = 0; outputIndex < job.outputs.length; outputIndex += 1) {
          ContinuationService.addReference(
            references,
            job.outputs[outputIndex].uri,
            `工作流输出“${job.outputs[outputIndex].role}”`,
            'workflow-output'
          );
        }
        for (let temporaryIndex = 0;
          temporaryIndex < job.checkpoint.temporaryOutputUris.length; temporaryIndex += 1) {
          ContinuationService.addReference(
            references,
            job.checkpoint.temporaryOutputUris[temporaryIndex],
            `任务检查点“${task.workflowKind}”`,
            'workflow-checkpoint'
          );
        }
      }
    }
    return snapshots;
  }

  private static collectAssetSetReferences(assetSet: AssetSet, task: WorkflowTask,
    references: ContinuationAssetReference[]): void {
    for (let index = 0; index < assetSet.assets.length; index += 1) {
      const asset = assetSet.assets[index];
      if (task.selectedAssetIds.indexOf(asset.assetId) < 0) {
        continue;
      }
      ContinuationService.addReference(references, asset.localUri, `任务素材“${asset.displayName}”`, 'workflow-source');
      ContinuationService.addReference(references, asset.rawSourceUri, `任务 RAW“${asset.displayName}”`, 'raw');
    }
  }

  private static createWorkflowSnapshot(task: WorkflowTask, job: WorkflowJob | undefined,
    assetSet: AssetSet | undefined): ContinuationWorkflowSnapshot {
    return {
      taskId: task.taskId,
      jobId: job === undefined ? '' : job.jobId,
      assetSetId: task.assetSetId,
      assetSetName: assetSet === undefined ? '' : assetSet.name,
      workflowKind: task.workflowKind,
      selectedAssetIds: task.selectedAssetIds.slice(),
      referenceAssetId: task.referenceAssetId,
      parameters: JSON.parse(JSON.stringify(task.parameters)) as WorkflowParameters,
      jobStatus: job === undefined ? 'not-started' : job.status,
      phase: job === undefined ? 'ready' : job.progress.phase,
      completedUnits: job === undefined ? 0 : job.checkpoint.completedUnits,
      totalUnits: job === undefined ? 1 : job.checkpoint.totalUnits,
      checkpointUpdatedAt: job === undefined ? task.updatedAt : job.checkpoint.updatedAt,
      completedAssetIds: job === undefined ? [] : job.checkpoint.completedAssetIds.slice(),
      temporaryOutputUris: job === undefined ? [] : job.checkpoint.temporaryOutputUris.slice()
    };
  }

  private static findLatestJob(jobs: WorkflowJob[], taskId: string): WorkflowJob | undefined {
    for (let index = 0; index < jobs.length; index += 1) {
      if (jobs[index].taskId === taskId) {
        return jobs[index];
      }
    }
    return undefined;
  }

  private static addReference(references: ContinuationAssetReference[], uriValue: string | undefined,
    label: string, kind: string): void {
    const uri = uriValue === undefined ? '' : uriValue.trim();
    if (uri === '') {
      return;
    }
    let sizeBytes = 0;
    let modifiedTimeMs = 0;
    try {
      if (fileIo.accessSync(uri)) {
        const stat = fileIo.statSync(uri);
        sizeBytes = stat.size;
        modifiedTimeMs = stat.mtime;
      }
    } catch (_error) {
    }
    references.push({ uri, label, kind, sizeBytes, modifiedTimeMs });
  }

  private static copyUniqueReferences(references: ContinuationAssetReference[]): ContinuationAssetReference[] {
    const simple: ContinuationReferenceLike[] = [];
    for (let index = 0; index < references.length; index += 1) {
      simple.push(references[index]);
    }
    const uniqueReferences = uniqueContinuationReferences(simple);
    const result: ContinuationAssetReference[] = [];
    for (let index = 0; index < uniqueReferences.length; index += 1) {
      let kind = 'asset';
      for (let sourceIndex = 0; sourceIndex < references.length; sourceIndex += 1) {
        if (references[sourceIndex].uri.trim() === uniqueReferences[index].uri) {
          kind = references[sourceIndex].kind;
          break;
        }
      }
      result.push({
        uri: uniqueReferences[index].uri,
        label: uniqueReferences[index].label,
        sizeBytes: uniqueReferences[index].sizeBytes,
        modifiedTimeMs: uniqueReferences[index].modifiedTimeMs,
        kind
      });
    }
    return result;
  }

  private static restoreSnapshot(context: common.Context,
    snapshot: ContinuationSnapshot): ContinuationRestoreNotice {
    // 热接续可能发生在目标设备正在编辑时；先把该内存现场保存，再进入
    // “最后保存 + 冲突副本”决策，避免接续覆盖尚未到定时自动保存的本地修改。
    ContinuationService.persistLiveTargetSession(context);
    const incoming = EditorSessionService.cloneSession(snapshot.session);
    incoming.dirty = false;
    const originalProjectId = incoming.document.projectId;
    const existing = ProjectRepositoryService.loadProjectSnapshot(context, originalProjectId);
    const projects = ProjectRepositoryService.listProjects(context);
    let targetSession = incoming;
    let targetProjectId = originalProjectId;
    let conflictCopyCreated = false;

    if (existing !== undefined) {
      const localUpdatedAt = ContinuationService.findProjectUpdatedAt(projects, originalProjectId);
      const unchanged = ContinuationService.sessionContentChecksum(existing) ===
        ContinuationService.sessionContentChecksum(incoming);
      const resolution = resolveContinuationConflict(unchanged, snapshot.savedAt, localUpdatedAt);
      if (resolution === 'incoming-primary') {
        const duplicate = ProjectRepositoryService.duplicateProject(
          context,
          originalProjectId,
          `${existing.document.projectName}（接续前冲突副本）`
        );
        if (duplicate === undefined) {
          throw new Error('无法保留本机冲突副本，已拒绝覆盖项目');
        }
        conflictCopyCreated = true;
      } else if (resolution === 'local-primary') {
        targetProjectId = ContinuationService.createAvailableConflictProjectId(projects);
        targetSession = ContinuationService.remapProject(
          incoming,
          targetProjectId,
          `${incoming.document.projectName}（来自其他设备）`
        );
        conflictCopyCreated = true;
      }
    }

    ProjectRepositoryService.saveProject(context, targetSession);
    const verified = ProjectRepositoryService.loadProjectSnapshot(context, targetProjectId);
    if (verified === undefined) {
      throw new Error('接续项目写入后校验失败');
    }
    const missingLabels = ContinuationService.resolveMissingAssetLabels(snapshot.assetReferences);
    const workflowSummary = ContinuationService.workflowSummary(snapshot.workflows);
    const message = buildContinuationMissingMessage(missingLabels, workflowSummary);
    return {
      projectId: targetProjectId,
      projectName: verified.document.projectName,
      message: conflictCopyCreated ? `${message}；已保留冲突副本` : message,
      missingAssetLabels: missingLabels,
      workflowSummary,
      conflictCopyCreated,
      restoredAt: new Date().toISOString()
    };
  }

  private static persistLiveTargetSession(context: common.Context): void {
    const session = ContinuationService.activeSession;
    if (session === undefined || session.document === undefined || session.document.projectId.trim() === '' ||
      !session.dirty) {
      return;
    }
    try {
      const saved = EditorSessionService.markSaved(session);
      saved.dirty = false;
      ProjectRepositoryService.saveProject(context, saved);
      ContinuationService.publishActiveSession(saved);
    } catch (_error) {
      // 无效桥接状态不会覆盖项目仓储；后续仍以磁盘中已验证的快照决策冲突。
    }
  }

  private static resolveMissingAssetLabels(references: ContinuationAssetReference[]): string[] {
    const labels: string[] = [];
    for (let index = 0; index < references.length; index += 1) {
      const reference = references[index];
      let missing = false;
      try {
        if (!fileIo.accessSync(reference.uri)) {
          missing = true;
        } else if (reference.sizeBytes > 0 && fileIo.statSync(reference.uri).size !== reference.sizeBytes) {
          missing = true;
        }
      } catch (_error) {
        missing = true;
      }
      if (missing && labels.indexOf(reference.label) < 0) {
        labels.push(reference.label);
      }
    }
    return labels;
  }

  private static workflowSummary(workflows: ContinuationWorkflowSnapshot[]): string {
    if (workflows.length === 0) {
      return '';
    }
    const active = workflows[0];
    return `上次任务 ${ContinuationService.workflowKindLabel(active.workflowKind)}，阶段 ${active.phase}`;
  }

  private static workflowKindLabel(kind: LandscapeWorkflowKind): string {
    if (kind === 'hdr') {
      return 'HDR';
    }
    if (kind === 'focus-stack') {
      return '景深合成';
    }
    if (kind === 'stack') {
      return '堆栈';
    }
    if (kind === 'panorama') {
      return '全景拼接';
    }
    if (kind === 'milky-way-star-reduction') {
      return '银河与缩星';
    }
    return '延时摄影';
  }

  private static remapProject(session: EditorSession, projectId: string, projectName: string): EditorSession {
    const result = EditorSessionService.cloneSession(session);
    result.document.projectId = projectId;
    result.document.projectName = projectName;
    for (let index = 0; index < result.document.layers.length; index += 1) {
      if (result.document.layers[index].workflowResult !== undefined) {
        result.document.layers[index].workflowResult!.projectId = projectId;
      }
    }
    return result;
  }

  private static createAvailableConflictProjectId(projects: ProjectMetadata[]): string {
    const base = `local-${Date.now()}-continuation`;
    let candidate = base;
    let suffix = 1;
    while (ContinuationService.containsProjectId(projects, candidate)) {
      candidate = `${base}-${suffix}`;
      suffix += 1;
    }
    return candidate;
  }

  private static containsProjectId(projects: ProjectMetadata[], projectId: string): boolean {
    for (let index = 0; index < projects.length; index += 1) {
      if (projects[index].projectId === projectId) {
        return true;
      }
    }
    return false;
  }

  private static findProjectUpdatedAt(projects: ProjectMetadata[],
    projectId: string): string {
    for (let index = 0; index < projects.length; index += 1) {
      if (projects[index].projectId === projectId) {
        return projects[index].updatedAt;
      }
    }
    return new Date(0).toISOString();
  }

  private static sessionContentChecksum(session: EditorSession): string {
    const copy = EditorSessionService.cloneSession(session);
    copy.dirty = false;
    return continuationChecksum(JSON.stringify(copy));
  }

  private static readSnapshotText(context: common.Context, envelope: ContinuationEnvelope): string {
    if (envelope.inlineSnapshot !== '') {
      return envelope.inlineSnapshot;
    }
    const path = `${context.distributedFilesDir}/${envelope.snapshotFileName}`;
    if (!fileIo.accessSync(path)) {
      throw new Error('接续快照尚未到达本机，请保持两台设备在线后重试');
    }
    const stat = fileIo.statSync(path);
    if (stat.size <= 0 || stat.size > MAX_SNAPSHOT_BYTES) {
      throw new Error('接续快照大小异常，已拒绝恢复');
    }
    return fileIo.readTextSync(path);
  }

  private static readWantString(want: Want, key: string): string {
    if (want.parameters === undefined) {
      return '';
    }
    const value = want.parameters[key];
    return typeof value === 'string' ? value : '';
  }

  private static assertValidEnvelope(envelope: ContinuationEnvelope): void {
    if (envelope === undefined || envelope === null || envelope.kind !== LUMEN_CONTINUATION_KIND ||
      envelope.schemaVersion !== LUMEN_CONTINUATION_SCHEMA_VERSION ||
      typeof envelope.savedAt !== 'string' || !Number.isFinite(Date.parse(envelope.savedAt)) ||
      typeof envelope.projectId !== 'string' || envelope.projectId.trim() === '' ||
      typeof envelope.projectName !== 'string' || envelope.projectName.trim() === '' ||
      typeof envelope.snapshotChecksum !== 'string' || !envelope.snapshotChecksum.startsWith('fnv1a32-') ||
      typeof envelope.snapshotLength !== 'number' || envelope.snapshotLength < 1 ||
      envelope.snapshotLength > MAX_SNAPSHOT_BYTES || typeof envelope.inlineSnapshot !== 'string' ||
      typeof envelope.snapshotFileName !== 'string' || !isSafeContinuationFileName(envelope.snapshotFileName)) {
      throw new Error('接续请求结构无效，已拒绝恢复');
    }
  }

  private static assertValidSnapshot(snapshot: ContinuationSnapshot, envelope: ContinuationEnvelope): void {
    if (snapshot === undefined || snapshot === null || snapshot.kind !== LUMEN_CONTINUATION_KIND ||
      snapshot.schemaVersion !== LUMEN_CONTINUATION_SCHEMA_VERSION ||
      typeof snapshot.savedAt !== 'string' || snapshot.savedAt !== envelope.savedAt ||
      snapshot.session === undefined || snapshot.session === null || snapshot.session.document === undefined ||
      snapshot.session.document.projectId !== envelope.projectId ||
      snapshot.session.document.projectName !== envelope.projectName ||
      !Array.isArray(snapshot.workflows) || !Array.isArray(snapshot.assetReferences)) {
      throw new Error('接续快照与请求不匹配，已拒绝恢复');
    }
  }

  private static isValidNotice(notice: ContinuationRestoreNotice): boolean {
    return notice !== undefined && notice !== null && typeof notice.projectId === 'string' &&
      notice.projectId.trim() !== '' && typeof notice.projectName === 'string' &&
      typeof notice.message === 'string' && notice.message.trim() !== '' &&
      Array.isArray(notice.missingAssetLabels) && typeof notice.workflowSummary === 'string' &&
      typeof notice.conflictCopyCreated === 'boolean' && typeof notice.restoredAt === 'string';
  }

  private static createSnapshotFileName(projectId: string): string {
    const safeProjectId = projectId.replace(/[^A-Za-z0-9._-]/g, '-').substring(0, 80);
    return `${SNAPSHOT_FILE_PREFIX}${safeProjectId}-${Date.now()}.json`;
  }

  private static atomicWrite(path: string, content: string): void {
    const temporaryPath = `${path}.tmp`;
    let opened: fileIo.File | undefined = undefined;
    try {
      opened = fileIo.openSync(
        temporaryPath,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      const encoded = new util.TextEncoder('utf-8').encodeInto(content);
      const written = fileIo.writeSync(opened.fd, encoded.buffer);
      if (written !== encoded.byteLength) {
        throw new Error(`接续快照未完整写入：${written}/${encoded.byteLength} 字节`);
      }
      fileIo.fsyncSync(opened.fd);
      fileIo.closeSync(opened);
      opened = undefined;
      fileIo.moveFileSync(temporaryPath, path, 0);
      if (!fileIo.accessSync(path) || fileIo.statSync(path).size <= 0) {
        throw new Error('接续快照写入后校验失败');
      }
    } catch (error) {
      if (opened !== undefined) {
        try {
          fileIo.closeSync(opened);
        } catch (_closeError) {
        }
      }
      try {
        fileIo.unlinkSync(temporaryPath);
      } catch (_cleanupError) {
      }
      throw error as Error;
    }
  }

  private static utf8ByteLength(content: string): number {
    return new util.TextEncoder('utf-8').encodeInto(content).byteLength;
  }

  private static cleanupDistributedSnapshots(context: common.Context, retainedFileName: string): void {
    try {
      const names = fileIo.listFileSync(context.distributedFilesDir)
        .filter((name: string): boolean => name.startsWith(SNAPSHOT_FILE_PREFIX) && name.endsWith('.json'))
        .sort();
      let removable = Math.max(0, names.length - MAX_DISTRIBUTED_SNAPSHOTS);
      for (let index = 0; index < names.length && removable > 0; index += 1) {
        if (names[index] === retainedFileName) {
          continue;
        }
        fileIo.unlinkSync(`${context.distributedFilesDir}/${names[index]}`);
        removable -= 1;
      }
    } catch (_error) {
      // 清理是非关键维护，不影响本次已验证的快照。
    }
  }
}
