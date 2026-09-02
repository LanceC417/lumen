import BuildProfile from 'BuildProfile';
import { common, Want } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { LandscapeWorkflowKind, StackIntent, WorkflowJob, WorkflowOutputArtifact } from '../../models/LandscapeWorkflow';
import { EditorSessionService } from '../editor/EditorSessionService';
import { ImportService } from '../import/ImportService';
import { ProjectRepositoryService } from '../project/ProjectRepositoryService';
import { AssetSetRepositoryService } from '../workflow/AssetSetRepositoryService';
import { WorkflowCatalogService } from '../workflow/WorkflowCatalogService';
import { WorkflowExecutionRuntimeService } from '../workflow/WorkflowExecutionRuntimeService';
import { WorkflowExecutionService } from '../workflow/WorkflowExecutionService';
import { WorkflowJobService } from '../workflow/WorkflowJobService';
import { WorkflowPngService } from '../workflow/WorkflowPngService';
import { WorkflowResultDeliveryService } from '../workflow/WorkflowResultDeliveryService';
import { isWorkflowDiagnosticImage, selectAttachableWorkflowImages } from '../workflow/WorkflowOutputDeliveryMath';
import { primaryWorkflowImageArtifact } from '../workflow/WorkflowPresentationMath';
import { isMp4FtypHeader } from '../workflow/TimelapseVideoDeliveryMath';
import { createWorkflowSmokePixels } from './WorkflowSmokeFixtureMath';
import { AdjustmentPreviewNativeSmokeService } from './AdjustmentPreviewNativeSmokeService';
import { F16CanvasDeviceSmokeService } from './F16CanvasDeviceSmokeService';

const LOG_DOMAIN: number = 0x0001;
const LOG_TAG: string = 'LumenWorkflowSmoke';
const WIDTH: number = 320;
const HEIGHT: number = 240;

interface SmokeCase {
  id: string;
  kind: LandscapeWorkflowKind;
  frameCount: number;
  stackIntent?: StackIntent;
  video?: boolean;
}

interface SmokeOutputEvidence {
  role: string;
  mimeType: string;
  path: string;
  bytes: number;
  width: number;
  height: number;
  verified: boolean;
}

interface SmokeCaseResult {
  id: string;
  kind: string;
  sourceWidth: number;
  sourceHeight: number;
  sourceCount: number;
  projectId: string;
  jobId: string;
  status: string;
  error: string;
  elapsedMs: number;
  outputs: SmokeOutputEvidence[];
  refinement?: SmokeRefinementEvidence;
}

interface SmokeRefinementEvidence {
  scope: string;
  selectedLayerId: string;
  diagnosticCount: number;
  exposure: number;
  temperature: number;
  texture: number;
  lensK1: number;
}

interface SmokeSummary {
  version: string;
  runId: string;
  startedAt: string;
  finishedAt: string;
  evidenceScope: string;
  results: SmokeCaseResult[];
}

/**
 * 显式开发自检：只生成数学夹具并走真实导入、任务、执行器、编码和交付边界。
 * 不改变发布门禁、不伪造验收记录、不清理或覆盖任何既有项目/素材。
 * 每次新建独立目录和带「示例」名称的项目，成功仅表示小图功能冒烟通过。
 */
export class WorkflowNativeSmokeService {
  private static running: boolean = false;

  static startIfRequested(context: common.Context, want: Want): void {
    if (BuildProfile.DEBUG !== true || want.parameters?.['lumenWorkflowSmoke'] !== 'v1' ||
      WorkflowNativeSmokeService.running) return;
    const requestedCase = want.parameters?.['lumenWorkflowSmokeCase'];
    const caseId = typeof requestedCase === 'string' ? requestedCase : '';
    WorkflowNativeSmokeService.running = true;
    void WorkflowNativeSmokeService.run(context, caseId).catch((error: Error): void => {
      hilog.error(LOG_DOMAIN, LOG_TAG, 'FATAL %{public}s', error.message);
    }).finally((): void => {
      WorkflowNativeSmokeService.running = false;
    });
  }

  private static cases(): SmokeCase[] {
    return [
      { id: 'hdr', kind: 'hdr', frameCount: 3 },
      { id: 'focus', kind: 'focus-stack', frameCount: 3 },
      { id: 'denoise', kind: 'stack', frameCount: 3, stackIntent: 'denoise' },
      { id: 'long-exposure', kind: 'stack', frameCount: 3, stackIntent: 'long-exposure' },
      { id: 'remove-people', kind: 'stack', frameCount: 3, stackIntent: 'remove-people' },
      { id: 'light-trails', kind: 'stack', frameCount: 3, stackIntent: 'light-trails' },
      { id: 'panorama', kind: 'panorama', frameCount: 3 },
      { id: 'galaxy', kind: 'milky-way-star-reduction', frameCount: 3 },
      { id: 'timelapse-png', kind: 'timelapse', frameCount: 12, video: false },
      { id: 'timelapse-mp4', kind: 'timelapse', frameCount: 12, video: true }
    ];
  }

  private static sampleProjectName(caseId: string, directory: string): string {
    const names: Record<string, string> = {
      'hdr': '曝光融合', 'focus': '景深合成', 'denoise': '降噪堆栈', 'long-exposure': '长曝光',
      'remove-people': '去除路人', 'light-trails': '光轨合成', 'panorama': '全景拼接',
      'galaxy': '银河堆栈与缩星', 'timelapse-png': '延时照片序列', 'timelapse-mp4': '延时视频'
    };
    return `示例 · ${names[caseId] ?? '风光创作'} · ${directory.substring(directory.length - 8)}`;
  }

  private static async run(context: common.Context, caseId: string): Promise<void> {
    if (caseId === 'adjustment-preview') {
      await AdjustmentPreviewNativeSmokeService.run(context);
      return;
    }
    if (caseId === 'f16-canvas') {
      const root = `${context.filesDir}/lumen-dev-f16-canvas-smoke`;
      WorkflowNativeSmokeService.createDirectory(root);
      const directory = `${root}/${util.generateRandomUUID()}`;
      WorkflowNativeSmokeService.createDirectory(directory);
      await F16CanvasDeviceSmokeService.run(context, directory);
      return;
    }
    const cases = WorkflowNativeSmokeService.cases().filter((item: SmokeCase): boolean =>
      caseId === '' || item.id === caseId);
    if (cases.length === 0) throw new Error('未知开发验证用例；未创建素材或项目');
    const runId = util.generateRandomUUID();
    const root = `${context.filesDir}/lumen-dev-workflow-smoke`;
    WorkflowNativeSmokeService.createDirectory(root);
    const directory = `${root}/${runId}`;
    WorkflowNativeSmokeService.createDirectory(directory);
    const summary: SmokeSummary = {
      version: 'v1', runId, startedAt: new Date().toISOString(), finishedAt: '',
      evidenceScope: 'synthetic-320x240-native-smoke-only; not camera image-quality or performance acceptance',
      results: []
    };
    WorkflowNativeSmokeService.persistSummary(directory, summary);
    hilog.info(LOG_DOMAIN, LOG_TAG, 'BEGIN %{public}s', directory);
    WorkflowNativeSmokeService.probeFileOffsets(directory);
    for (let index = 0; index < cases.length; index += 1) {
      const result = await WorkflowNativeSmokeService.runCase(context, directory, cases[index]);
      summary.results.push(result);
      WorkflowNativeSmokeService.persistSummary(directory, summary);
      hilog.info(LOG_DOMAIN, LOG_TAG, 'CASE %{public}s', JSON.stringify(result));
    }
    summary.finishedAt = new Date().toISOString();
    WorkflowNativeSmokeService.persistSummary(directory, summary);
    const passed = summary.results.filter((result: SmokeCaseResult): boolean => result.status === 'passed').length;
    hilog.info(LOG_DOMAIN, LOG_TAG, 'DONE passed=%{public}d total=%{public}d summary=%{public}s',
      passed, cases.length, `${directory}/summary.json`);
  }

  private static async runCase(context: common.Context, directory: string,
    smokeCase: SmokeCase): Promise<SmokeCaseResult> {
    const started = Date.now();
    const result: SmokeCaseResult = {
      id: smokeCase.id, kind: smokeCase.kind, sourceWidth: WIDTH, sourceHeight: HEIGHT,
      sourceCount: smokeCase.frameCount, projectId: '', jobId: '', status: 'failed', error: '',
      elapsedMs: 0, outputs: []
    };
    let watchdog: number = -1;
    let heartbeat: number = -1;
    try {
      hilog.info(LOG_DOMAIN, LOG_TAG, 'START %{public}s', smokeCase.id);
      const caseDirectory = `${directory}/${smokeCase.id}`;
      fileIo.mkdirSync(caseDirectory);
      const uris: string[] = [];
      for (let index = 0; index < smokeCase.frameCount; index += 1) {
        const path = `${caseDirectory}/source-${(index + 1).toString().padStart(3, '0')}.png`;
        await WorkflowPngService.writePng(path,
          createWorkflowSmokePixels(smokeCase.kind, index, WIDTH, HEIGHT), WIDTH, HEIGHT, 'sRGB');
        uris.push(path);
      }
      const projectName = WorkflowNativeSmokeService.sampleProjectName(smokeCase.id, directory);
      const asset = await ImportService.createManagedAsset(uris[0], `${projectName}.png`);
      const session = EditorSessionService.createSessionFromAsset(asset);
      session.document.projectName = projectName;
      result.projectId = ProjectRepositoryService.saveProject(context, session).projectId;
      const sourceSet = await AssetSetRepositoryService.createFromUris(context, smokeCase.kind, uris, projectName);
      const selectedIds = sourceSet.assets.map((item): string => item.assetId);
      const referenceId = selectedIds[Math.floor(selectedIds.length / 2)];
      AssetSetRepositoryService.updateReview(context, sourceSet.assetSetId, selectedIds, referenceId, sourceSet.assets);
      const parameters = WorkflowCatalogService.createDefaultParameters(smokeCase.kind);
      if (smokeCase.stackIntent !== undefined) parameters.stackIntent = smokeCase.stackIntent;
      if (smokeCase.kind === 'timelapse') {
        parameters.timelapseOutputFormat = smokeCase.video === true ? 'mp4' : 'image-sequence';
        parameters.timelapseBadFramePolicy = 'keep';
      }
      const bundle = await WorkflowJobService.createTask(context, result.projectId, sourceSet.assetSetId,
        smokeCase.kind, parameters, selectedIds, referenceId);
      result.jobId = bundle.job.jobId;
      if (bundle.job.status !== 'ready') {
        throw new Error(`任务预检未通过：${JSON.stringify(bundle.job.diagnostics)}`);
      }
      // 协作式超时只取消本次新建任务，不触碰其他任务；等待真实执行器退出后再继续。
      watchdog = setTimeout((): void => {
        const current = WorkflowJobService.loadJob(context, result.jobId);
        if (current?.status === 'running') {
          WorkflowJobService.requestCancel(context, result.jobId);
          hilog.warn(LOG_DOMAIN, LOG_TAG, 'TIMEOUT cancel requested %{public}s', smokeCase.id);
        }
      }, 180000);
      heartbeat = setInterval((): void => {
        const current = WorkflowJobService.loadJob(context, result.jobId);
        if (current !== undefined) hilog.info(LOG_DOMAIN, LOG_TAG, 'PROGRESS %{public}s %{public}s',
          smokeCase.id, JSON.stringify(current.progress));
      }, 10000);
      const finished = await WorkflowExecutionService.executeJob(context, result.jobId);
      if (finished.status !== 'succeeded') {
        throw new Error(`${finished.status}: ${finished.failure?.code ?? ''} ${finished.failure?.message ?? ''}`);
      }
      for (let index = 0; index < finished.outputs.length; index += 1) {
        const evidence = await WorkflowNativeSmokeService.verifyArtifact(finished.outputs[index]);
        result.outputs.push(evidence);
        hilog.info(LOG_DOMAIN, LOG_TAG, 'OUTPUT %{public}s %{public}s', smokeCase.id, JSON.stringify(evidence));
      }
      if (result.outputs.length === 0 || result.outputs.some((item: SmokeOutputEvidence): boolean => !item.verified)) {
        throw new Error('执行器完成但产物校验失败');
      }
      if (smokeCase.video === true && !result.outputs.some((item: SmokeOutputEvidence): boolean =>
        item.mimeType === 'video/mp4')) throw new Error('未生成要求的真实 MP4');
      if (smokeCase.kind === 'timelapse' && smokeCase.video !== true &&
        result.outputs.filter((item: SmokeOutputEvidence): boolean =>
          item.mimeType === 'image/png').length < smokeCase.frameCount) {
        throw new Error('PNG 序列缺少预期帧');
      }
      if (smokeCase.kind !== 'timelapse') {
        result.refinement = await WorkflowNativeSmokeService.verifyRefinement(context, result.projectId, finished);
        hilog.info(LOG_DOMAIN, LOG_TAG, 'REFINEMENT %{public}s %{public}s', smokeCase.id,
          JSON.stringify(result.refinement));
      }
      result.status = 'passed';
    } catch (error) {
      result.error = (error as Error).message;
    } finally {
      if (watchdog >= 0) clearTimeout(watchdog);
      if (heartbeat >= 0) clearInterval(heartbeat);
      result.elapsedMs = Date.now() - started;
    }
    return result;
  }

  /** 核验真实交付后的选择与四组参数写入，不模拟 UI 手势，不保存测试调整。 */
  private static async verifyRefinement(context: common.Context, projectId: string,
    job: WorkflowJob): Promise<SmokeRefinementEvidence> {
    const artifacts = selectAttachableWorkflowImages(job.outputs);
    const primary = primaryWorkflowImageArtifact(job.outputs);
    if (primary === undefined) throw new Error('精调自检缺少主成片');
    // 与启动恢复一样完整挂接产物；仅交付主成片会漏掉诊断图抢选中的回归。
    for (let index = 0; index < artifacts.length; index += 1) {
      await WorkflowResultDeliveryService.ensureWorkflowOutputAttached(context, job.jobId, artifacts[index].artifactId);
    }
    const project = ProjectRepositoryService.loadProjectSnapshot(context, projectId);
    if (project === undefined) throw new Error('精调自检无法重开交付项目');
    const selected = project.document.layers.find((layer): boolean => layer.id === project.selectedLayerId);
    if (selected === undefined || selected.sourceWorkflowJobId !== job.jobId ||
      selected.sourceArtifactId !== primary.artifactId || selected.locked || !selected.visible) {
      throw new Error('精调自检失败：完整交付后未选中当前任务的可编辑主成片');
    }
    let diagnosticCount = 0;
    for (let index = 0; index < artifacts.length; index += 1) {
      const artifact = artifacts[index];
      if (!isWorkflowDiagnosticImage(artifact.role)) continue;
      const diagnostic = project.document.layers.find((layer): boolean =>
        layer.sourceWorkflowJobId === job.jobId && layer.sourceArtifactId === artifact.artifactId);
      if (diagnostic === undefined || diagnostic.visible || !diagnostic.locked) {
        throw new Error('精调自检失败：诊断图层缺失或未保持隐藏锁定');
      }
      diagnosticCount += 1;
    }
    const persistedBefore = JSON.stringify(project);
    let edited = EditorSessionService.cloneSession(project);
    const layerId = selected.id;
    edited = EditorSessionService.setLayerExposure(edited, layerId, 0.7);
    edited = EditorSessionService.setLayerTemperature(edited, layerId, 15);
    edited = EditorSessionService.setLayerTexture(edited, layerId, 12);
    const geometry = EditorSessionService.getLayerGeometry(edited, layerId);
    geometry.lens = { k1: 0.12 };
    edited = EditorSessionService.setLayerGeometry(edited, layerId, geometry);
    const adjustments = EditorSessionService.getLayerAdjustments(edited, layerId);
    const lensK1 = EditorSessionService.getLayerGeometry(edited, layerId).lens?.k1 ?? 0;
    if (adjustments.exposure !== 0.7 || adjustments.temperature !== 15 ||
      adjustments.texture !== 12 || lensK1 !== 0.12) {
      throw new Error('精调自检失败：光线、色彩、细节或光学参数未写入');
    }
    if (JSON.stringify(project) !== persistedBefore ||
      JSON.stringify(ProjectRepositoryService.loadProjectSnapshot(context, projectId)) !== persistedBefore) {
      throw new Error('精调自检失败：临时调整修改了持久项目');
    }
    return {
      scope: 'native-model-refinement-only; not UI slider gesture validation',
      selectedLayerId: layerId, diagnosticCount, exposure: adjustments.exposure,
      temperature: adjustments.temperature, texture: adjustments.texture, lensK1
    };
  }

  private static async verifyArtifact(artifact: WorkflowOutputArtifact): Promise<SmokeOutputEvidence> {
    try {
      const bytes = fileIo.statSync(artifact.uri).size;
      const evidence: SmokeOutputEvidence = {
        role: artifact.role, mimeType: artifact.mimeType, path: artifact.uri, bytes,
        width: 0, height: 0, verified: bytes > 0 && bytes === artifact.sizeBytes
      };
      if (artifact.mimeType.startsWith('image/')) {
        const file = fileIo.openSync(artifact.uri, fileIo.OpenMode.READ_ONLY);
        const source = image.createImageSource(file.fd);
        let decoded: image.PixelMap | undefined = undefined;
        try {
          decoded = await source.createPixelMap();
          const info = await decoded.getImageInfo();
          evidence.width = info.size.width;
          evidence.height = info.size.height;
          evidence.verified = evidence.verified && info.size.width > 0 && info.size.height > 0;
        } finally {
          if (decoded !== undefined) await decoded.release();
          await source.release();
          fileIo.closeSync(file);
        }
      } else if (artifact.mimeType === 'video/mp4') {
        evidence.verified = evidence.verified && isMp4FtypHeader(
          WorkflowExecutionRuntimeService.readExactBytes(artifact.uri, 0, 8));
      } else if (artifact.mimeType === 'application/json') {
        JSON.parse(fileIo.readTextSync(artifact.uri));
      }
      return evidence;
    } catch (error) {
      throw new Error(`产物校验失败：${(error as Error).message}`);
    }
  }

  private static persistSummary(directory: string, summary: SmokeSummary): void {
    try {
      const path = `${directory}/summary.json`;
      const temporary = `${path}.part`;
      const file = fileIo.openSync(temporary, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      try {
        WorkflowExecutionRuntimeService.writeAllBytes(file.fd, new util.TextEncoder().encodeInto(JSON.stringify(summary)));
        fileIo.fsyncSync(file.fd);
      } finally {
        fileIo.closeSync(file);
      }
      fileIo.moveFileSync(temporary, path, 0);
    } catch (error) {
      throw new Error(`无法记录开发验证结果：${(error as Error).message}`);
    }
  }

  private static createDirectory(path: string): void {
    try {
      if (!fileIo.accessSync(path)) fileIo.mkdirSync(path);
    } catch (error) {
      throw new Error(`无法创建开发验证目录：${(error as Error).message}`);
    }
  }

  /** 仅写本轮自建的64字节序列，核验SDK显式offset与FD顺序读取的真实行为。 */
  private static probeFileOffsets(directory: string): void {
    try {
      const path = `${directory}/io-probe.bin`;
      const bytes = new Uint8Array(64);
      for (let index = 0; index < bytes.length; index += 1) bytes[index] = index;
      const file = fileIo.openSync(path, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      try {
        WorkflowExecutionRuntimeService.writeAllBytes(file.fd, bytes);
        fileIo.lseek(file.fd, 48, fileIo.WhenceType.SEEK_SET);
        const explicit = new ArrayBuffer(12);
        fileIo.readSync(file.fd, explicit, { offset: 0, length: 12 });
        fileIo.lseek(file.fd, 48, fileIo.WhenceType.SEEK_SET);
        const sequential = new ArrayBuffer(12);
        fileIo.readSync(file.fd, sequential, { length: 12 });
        hilog.info(LOG_DOMAIN, LOG_TAG, 'IO_PROBE seek=48 explicitZero=%{public}s sequential=%{public}s',
          new Uint8Array(explicit).toString(), new Uint8Array(sequential).toString());
      } finally {
        fileIo.closeSync(file);
      }
    } catch (error) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'IO_PROBE_FAILED %{public}s', (error as Error).message);
    }
  }
}
