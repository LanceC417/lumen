import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { EditorDocument, EditorLayer, EditorSession } from '../../models/EditorSession';
import {
  LUMEN_PROJECT_FILE_KIND,
  LUMEN_PROJECT_SCHEMA_VERSION,
  ProjectManifest,
  ProjectMetadata,
  StoredProject
} from '../../models/ProjectStorage';
import {
  buildLayerHierarchy,
  collectEffectivelyVisibleLayerIndexes,
  GROUP_LAYER_TYPE
} from '../editor/LayerStructureMath';
import { CubeLutRepositoryService } from '../editor/CubeLutRepositoryService';
import { EditorSessionService } from '../editor/EditorSessionService';
import { isValidSelectionDescriptor } from '../editor/SelectionRasterMath';
import { ProjectHistoryRepositoryService } from './ProjectHistoryRepositoryService';
import {
  ProjectRecencyEntry,
  ProjectRecencyRepositoryService
} from './ProjectRecencyRepositoryService';
import { toUserFacingErrorMessage } from '../UserFacingErrorMath';
import { isValidWorkflowEditableResultMetadata } from '../workflow/WorkflowEditableResultMath';
import { AdjustmentPipelineService } from '../render/AdjustmentPipelineService';
import { isValidDocumentColorPipeline } from '../../models/DocumentColorPipeline';

interface LegacySessionFile {
  lumenVersion: number;
  savedAt: string;
  session: EditorSession;
}

const PROJECT_DIRECTORY_NAME: string = 'lumen-projects';
const QUARANTINE_DIRECTORY_NAME: string = 'quarantine';
const PROJECT_FILE_SUFFIX: string = '.lumen.json';
const LEGACY_SESSION_FILE_NAME: string = 'lumen-session-current.json';
const MAX_PROJECT_ID_LENGTH: number = 128;

/**
 * 应用沙箱中的真实多项目仓储。
 *
 * - 一个 projectId 对应一个文件，项目列表不依赖内存或演示数据。
 * - 保存先写同目录临时文件、fsync，再以覆盖模式移动到正式路径。
 * - 无法解析、结构不完整或版本不支持的文件会移入 quarantine，避免每次启动重复崩溃。
 */
export class ProjectRepositoryService {
  static listProjects(context: common.Context): ProjectMetadata[] {
    ProjectRepositoryService.ensureDirectories(context);
    ProjectRepositoryService.migrateLegacySession(context);

    const directory = ProjectRepositoryService.getProjectDirectory(context);
    const fileNames = fileIo.listFileSync(directory);
    const recencyEntries: ProjectRecencyEntry[] = ProjectRecencyRepositoryService.load(directory);
    const projects: ProjectMetadata[] = [];

    for (let index = 0; index < fileNames.length; index++) {
      const fileName = fileNames[index];
      if (!fileName.endsWith(PROJECT_FILE_SUFFIX)) {
        continue;
      }

      const path = `${directory}/${fileName}`;
      const expectedProjectId = fileName.substring(0, fileName.length - PROJECT_FILE_SUFFIX.length);
      const stored = ProjectRepositoryService.readAndValidate(path, expectedProjectId);
      if (stored === undefined) {
        ProjectRepositoryService.quarantineFile(context, path, fileName);
        continue;
      }
      // 0.1.3 以前把 RAW 图层从封面候选中排除，导致项目首页只剩空白占位。
      // 这里在读取项目列表时用持久化显示代理自愈旧 manifest；不会尝试让 ArkUI
      // 直接解码 RAW 原片，也不会修改用户的非破坏性原始素材引用。
      const resolvedCover = ProjectRepositoryService.resolveCoverAssetUri(stored.session);
      if (stored.manifest.coverAssetUri !== resolvedCover) {
        stored.manifest.coverAssetUri = resolvedCover;
        ProjectRepositoryService.atomicWrite(path, JSON.stringify(stored, null, 2));
      }
      const metadata = ProjectRepositoryService.toMetadata(stored.manifest);
      metadata.lastOpenedAt = ProjectRecencyRepositoryService.resolve(
        recencyEntries, stored.manifest.projectId, stored.manifest.lastOpenedAt
      );
      projects.push(metadata);
    }

    // 最近打开优先；相同时间再按内容更新时间排序，保证项目库顺序稳定且符合用户预期。
    projects.sort((left: ProjectMetadata, right: ProjectMetadata): number => {
      const openedDifference = Date.parse(right.lastOpenedAt) - Date.parse(left.lastOpenedAt);
      if (openedDifference !== 0) {
        return openedDifference;
      }
      return Date.parse(right.updatedAt) - Date.parse(left.updatedAt);
    });
    return projects;
  }

  static saveProject(context: common.Context, session: EditorSession): ProjectMetadata {
    ProjectRepositoryService.ensureDirectories(context);
    ProjectRepositoryService.assertValidProjectId(session.document.projectId);
    ProjectRepositoryService.assertValidSession(session);

    const path = ProjectRepositoryService.getProjectPath(context, session.document.projectId);
    const targetExists = fileIo.accessSync(path);
    const existing = ProjectRepositoryService.readAndValidate(path, session.document.projectId);
    if (targetExists && existing === undefined) {
      // 用户正在保存的新有效快照时也保留旧损坏文件，便于后续人工恢复，而不是直接覆盖证据。
      ProjectRepositoryService.quarantineFile(
        context,
        path,
        `${session.document.projectId}${PROJECT_FILE_SUFFIX}`
      );
    }
    const now = new Date().toISOString();
    const persistedSession = ProjectRepositoryService.copyForPersistence(session);
    const createdAt = existing === undefined ? now : existing.manifest.createdAt;
    const directory = ProjectRepositoryService.getProjectDirectory(context);
    const lastOpenedAt = existing === undefined
      ? now
      : ProjectRecencyRepositoryService.resolve(
        ProjectRecencyRepositoryService.load(directory),
        session.document.projectId,
        existing.manifest.lastOpenedAt
      );
    const manifest = ProjectRepositoryService.createManifest(persistedSession, createdAt, now, lastOpenedAt);
    const stored: StoredProject = {
      kind: LUMEN_PROJECT_FILE_KIND,
      manifest,
      session: persistedSession
    };

    ProjectRepositoryService.atomicWrite(path, JSON.stringify(stored, null, 2));

    // 写回后立即校验正式文件。若设备存储返回成功但文件不可读，不把该次保存报告为成功。
    const verified = ProjectRepositoryService.readAndValidate(path);
    if (verified === undefined) {
      throw new Error('项目保存后校验失败');
    }
    ProjectRecencyRepositoryService.set(directory, session.document.projectId, lastOpenedAt);
    return ProjectRepositoryService.toMetadata(verified.manifest);
  }

  static loadProject(context: common.Context, projectId: string): EditorSession | undefined {
    ProjectRepositoryService.ensureDirectories(context);
    ProjectRepositoryService.assertValidProjectId(projectId);
    const path = ProjectRepositoryService.getProjectPath(context, projectId);
    if (!fileIo.accessSync(path)) {
      return undefined;
    }

    const stored = ProjectRepositoryService.readAndValidate(path, projectId);
    if (stored === undefined) {
      ProjectRepositoryService.quarantineFile(context, path, `${projectId}${PROJECT_FILE_SUFFIX}`);
      return undefined;
    }

    stored.session.dirty = false;
    // 只更新轻量索引，不再为一个时间戳重写可能很大的项目正文。
    ProjectRecencyRepositoryService.touch(ProjectRepositoryService.getProjectDirectory(context), projectId);
    return ProjectRepositoryService.copyForPersistence(stored.session);
  }

  /** 后台对账使用的无副作用快照读取，不把自动恢复误记成用户最近打开。 */
  static loadProjectSnapshot(context: common.Context, projectId: string): EditorSession | undefined {
    ProjectRepositoryService.ensureDirectories(context);
    ProjectRepositoryService.assertValidProjectId(projectId);
    const path = ProjectRepositoryService.getProjectPath(context, projectId);
    const stored = ProjectRepositoryService.readAndValidate(path, projectId);
    return stored === undefined ? undefined : ProjectRepositoryService.copyForPersistence(stored.session);
  }

  /** 事务确认只检查正文存在性；JSON 不可读不能等同于项目已经删除。 */
  static projectExists(context: common.Context, projectId: string): boolean {
    ProjectRepositoryService.assertValidProjectId(projectId);
    try {
      return fileIo.accessSync(ProjectRepositoryService.getProjectPath(context, projectId));
    } catch (_error) {
      // 上层据此保留 unknown 状态；不能把权限/存储异常折叠成 false 后清空会话。
      throw new Error('暂时无法确认项目是否已删除');
    }
  }

  /** 回收专用的完整引用快照：任何不可读或待恢复项目都会中止扫描，不能当作“零引用”。 */
  static collectReferencedAssetUris(context: common.Context, excludingProjectId?: string): string[] {
    ProjectRepositoryService.ensureDirectories(context);
    const referenced: string[] = [];
    const directory = ProjectRepositoryService.getProjectDirectory(context);
    let quarantined: string[];
    try {
      quarantined = fileIo.listFileSync(ProjectRepositoryService.getQuarantineDirectory(context));
    } catch (_error) {
      throw new Error('无法读取待恢复项目记录，暂缓素材回收');
    }
    for (let index = 0; index < quarantined.length; index++) {
      // 首页可能已隔离损坏正文；隔离是保留恢复依据，不代表它引用的原片可以删除。
      if (quarantined[index].endsWith('.corrupt')) throw new Error('存在待恢复项目，暂缓素材回收');
    }
    const fileNames = fileIo.listFileSync(directory);
    for (let fileIndex = 0; fileIndex < fileNames.length; fileIndex++) {
      const fileName = fileNames[fileIndex];
      if (!fileName.endsWith(PROJECT_FILE_SUFFIX)) {
        continue;
      }
      const expectedId = fileName.substring(0, fileName.length - PROJECT_FILE_SUFFIX.length);
      if (expectedId === excludingProjectId) continue;
      const stored = ProjectRepositoryService.readAndValidate(`${directory}/${fileName}`, expectedId);
      // 预检与正式扫描是不同次I/O；即使预检成功，这次失败也必须向回收事务传播。
      if (stored === undefined) throw new Error('项目引用读取不完整，暂缓素材回收');
      const projectUris = ProjectRepositoryService.collectSessionAssetUris(stored.session);
      for (let uriIndex = 0; uriIndex < projectUris.length; uriIndex++) {
        if (referenced.indexOf(projectUris[uriIndex]) < 0) {
          referenced.push(projectUris[uriIndex]);
        }
      }
    }
    return referenced;
  }

  static isAssetUriReferenced(context: common.Context, uri: string, excludingProjectId?: string): boolean {
    if (uri.trim() === '') {
      return false;
    }
    return ProjectRepositoryService.collectReferencedAssetUris(context, excludingProjectId).indexOf(uri) >= 0;
  }

  static deleteProject(context: common.Context, projectId: string): boolean {
    ProjectRepositoryService.ensureDirectories(context);
    ProjectRepositoryService.assertValidProjectId(projectId);
    const path = ProjectRepositoryService.getProjectPath(context, projectId);
    if (!fileIo.accessSync(path)) {
      return false;
    }
    const stored = ProjectRepositoryService.readAndValidate(path, projectId);
    const candidateAssetUris = stored === undefined
      ? []
      : ProjectRepositoryService.collectSessionAssetUris(stored.session);
    fileIo.unlinkSync(path);
    const deleted = !fileIo.accessSync(path);
    if (deleted) {
      ProjectRecencyRepositoryService.remove(ProjectRepositoryService.getProjectDirectory(context), projectId);
      ProjectRepositoryService.removeOrphanedOwnedAssets(context, candidateAssetUris);
    }
    return deleted;
  }

  static duplicateProject(context: common.Context, projectId: string, requestedName?: string): ProjectMetadata | undefined {
    ProjectRepositoryService.ensureDirectories(context);
    ProjectRepositoryService.assertValidProjectId(projectId);
    const sourcePath = ProjectRepositoryService.getProjectPath(context, projectId);
    const source = ProjectRepositoryService.readAndValidate(sourcePath, projectId);
    if (source === undefined) {
      if (fileIo.accessSync(sourcePath)) {
        ProjectRepositoryService.quarantineFile(context, sourcePath, `${projectId}${PROJECT_FILE_SUFFIX}`);
      }
      return undefined;
    }

    const duplicateId = ProjectRepositoryService.createAvailableProjectId(context);
    const duplicateName = ProjectRepositoryService.resolveDuplicateName(source.manifest.name, requestedName);
    const duplicateSession = ProjectRepositoryService.copyForPersistence(source.session);
    duplicateSession.document.projectId = duplicateId;
    duplicateSession.document.projectName = duplicateName;
    duplicateSession.dirty = false;
    return ProjectRepositoryService.saveProject(context, duplicateSession);
  }

  static updateLastOpenedTime(context: common.Context, projectId: string): ProjectMetadata | undefined {
    ProjectRepositoryService.ensureDirectories(context);
    ProjectRepositoryService.assertValidProjectId(projectId);
    const path = ProjectRepositoryService.getProjectPath(context, projectId);
    const stored = ProjectRepositoryService.readAndValidate(path, projectId);
    if (stored === undefined) {
      if (fileIo.accessSync(path)) {
        ProjectRepositoryService.quarantineFile(context, path, `${projectId}${PROJECT_FILE_SUFFIX}`);
      }
      return undefined;
    }

    const openedAt = ProjectRecencyRepositoryService.touch(
      ProjectRepositoryService.getProjectDirectory(context), projectId
    );
    const metadata = ProjectRepositoryService.toMetadata(stored.manifest);
    metadata.lastOpenedAt = openedAt;
    return metadata;
  }

  /**
   * 把旧版单会话文件迁移为独立项目文件。迁移只使用磁盘上的真实会话；
   * 新文件完成写入与校验后才删除旧文件，失败时不会覆盖已有项目。
   */
  static migrateLegacySession(context: common.Context): boolean {
    ProjectRepositoryService.ensureDirectories(context);
    const legacyPath = `${context.filesDir}/${LEGACY_SESSION_FILE_NAME}`;
    if (!fileIo.accessSync(legacyPath)) {
      return false;
    }

    let legacy: LegacySessionFile;
    try {
      legacy = JSON.parse(fileIo.readTextSync(legacyPath)) as LegacySessionFile;
    } catch (error) {
      ProjectRepositoryService.quarantineFile(context, legacyPath, LEGACY_SESSION_FILE_NAME);
      return false;
    }

    if (!ProjectRepositoryService.isValidLegacyFile(legacy)) {
      ProjectRepositoryService.quarantineFile(context, legacyPath, LEGACY_SESSION_FILE_NAME);
      return false;
    }

    const projectId = legacy.session.document.projectId;
    const targetPath = ProjectRepositoryService.getProjectPath(context, projectId);
    let target = ProjectRepositoryService.readAndValidate(targetPath, projectId);
    if (fileIo.accessSync(targetPath) && target === undefined) {
      ProjectRepositoryService.quarantineFile(context, targetPath, `${projectId}${PROJECT_FILE_SUFFIX}`);
    }
    if (!fileIo.accessSync(targetPath)) {
      const persistedSession = ProjectRepositoryService.copyForPersistence(legacy.session);
      const manifest = ProjectRepositoryService.createManifest(
        persistedSession,
        legacy.savedAt,
        legacy.savedAt,
        legacy.savedAt
      );
      const migrated: StoredProject = {
        kind: LUMEN_PROJECT_FILE_KIND,
        manifest,
        session: persistedSession
      };
      ProjectRepositoryService.atomicWrite(targetPath, JSON.stringify(migrated, null, 2));
      target = ProjectRepositoryService.readAndValidate(targetPath, projectId);
    }

    if (target === undefined) {
      return false;
    }
    fileIo.unlinkSync(legacyPath);
    return true;
  }

  static formatError(error: BusinessError | Error): string {
    const businessError = error as BusinessError;
    if (businessError.code !== undefined) {
      return '项目文件读写失败，请检查剩余空间和文件权限后重试';
    }
    return toUserFacingErrorMessage(error.message, '项目操作失败，请重新打开应用后重试');
  }

  private static getProjectDirectory(context: common.Context): string {
    return `${context.filesDir}/${PROJECT_DIRECTORY_NAME}`;
  }

  private static getQuarantineDirectory(context: common.Context): string {
    return `${ProjectRepositoryService.getProjectDirectory(context)}/${QUARANTINE_DIRECTORY_NAME}`;
  }

  private static getProjectPath(context: common.Context, projectId: string): string {
    return `${ProjectRepositoryService.getProjectDirectory(context)}/${projectId}${PROJECT_FILE_SUFFIX}`;
  }

  private static ensureDirectories(context: common.Context): void {
    const projectDirectory = ProjectRepositoryService.getProjectDirectory(context);
    if (!fileIo.accessSync(projectDirectory)) {
      fileIo.mkdirSync(projectDirectory);
    }
    const quarantineDirectory = ProjectRepositoryService.getQuarantineDirectory(context);
    if (!fileIo.accessSync(quarantineDirectory)) {
      fileIo.mkdirSync(quarantineDirectory);
    }
  }

  private static atomicWrite(path: string, content: string): void {
    const temporaryPath = ProjectRepositoryService.createAvailableTemporaryPath(path);
    let file: fileIo.File | undefined = undefined;
    try {
      const openMode = fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC;
      file = fileIo.openSync(temporaryPath, openMode);
      const encoded = new util.TextEncoder('utf-8').encodeInto(content);
      const writtenBytes = fileIo.writeSync(file.fd, encoded.buffer);
      if (writtenBytes !== encoded.byteLength) {
        throw new Error(`项目临时文件未完整写入：${writtenBytes}/${encoded.byteLength} 字节`);
      }
      fileIo.fsyncSync(file.fd);
      fileIo.closeSync(file);
      file = undefined;

      // mode=0 由 FileIO 定义为同目录覆盖。单次原子替换不会暴露“正式文件暂时不存在”的窗口。
      fileIo.moveFileSync(temporaryPath, path, 0);
    } catch (error) {
      if (file !== undefined) {
        try {
          fileIo.closeSync(file);
        } catch (closeError) {
          // 保留最初的写入错误。
        }
      }
      try {
        if (fileIo.accessSync(temporaryPath)) {
          fileIo.unlinkSync(temporaryPath);
        }
      } catch (cleanupError) {
        // 访问或删除失败均不能覆盖写入主错误；临时文件不会被项目列表识别，可安全重试。
      }
      throw new Error(`项目文件写入失败：${ProjectRepositoryService.formatError(error as Error)}`);
    }
  }

  private static readAndValidate(path: string, expectedProjectId?: string): StoredProject | undefined {
    if (!fileIo.accessSync(path)) {
      return undefined;
    }
    try {
      const parsed = JSON.parse(fileIo.readTextSync(path)) as StoredProject;
      // maskUri-only 的早期开发快照缺少开关字段；读取时迁移为明确的启用/未反转语义。
      // 完全没有蒙版字段的 V1 项目保持原样，因而无需破坏性提升 schemaVersion。
      ProjectRepositoryService.normalizeLayerMaskFields(parsed.session);
      ProjectRepositoryService.normalizeLayerHierarchyFields(parsed.session);
      ProjectRepositoryService.normalizeLayerTextFontFields(parsed.session);
      ProjectRepositoryService.normalizeLayerAdjustmentFields(parsed.session);
      if (!ProjectRepositoryService.isValidStoredProject(parsed)) {
        return undefined;
      }
      if (expectedProjectId !== undefined && parsed.manifest.projectId !== expectedProjectId) {
        return undefined;
      }
      return parsed;
    } catch (error) {
      return undefined;
    }
  }

  private static isValidStoredProject(project: StoredProject): boolean {
    if (project === undefined || project === null || project.kind !== LUMEN_PROJECT_FILE_KIND) {
      return false;
    }
    if (project.manifest === undefined || project.manifest === null || project.session === undefined ||
      project.session === null) {
      return false;
    }
    const manifest = project.manifest;
    if (manifest.schemaVersion !== LUMEN_PROJECT_SCHEMA_VERSION ||
      !ProjectRepositoryService.isValidProjectId(manifest.projectId) ||
      !ProjectRepositoryService.isNonEmptyString(manifest.name) ||
      !ProjectRepositoryService.isValidTimestamp(manifest.createdAt) ||
      !ProjectRepositoryService.isValidTimestamp(manifest.updatedAt) ||
      !ProjectRepositoryService.isValidTimestamp(manifest.lastOpenedAt) ||
      !ProjectRepositoryService.isFiniteNumber(manifest.layerCount) ||
      manifest.layerCount < 0 || typeof manifest.coverAssetUri !== 'string' || typeof manifest.isRaw !== 'boolean') {
      return false;
    }
    if (!ProjectRepositoryService.isValidSession(project.session)) {
      return false;
    }
    const resolvedCover = ProjectRepositoryService.resolveCoverAssetUri(project.session);
    const legacyRawCover = project.session.document.hasImportedAsset &&
      project.session.document.importedAsset.isRawCandidate
      ? project.session.document.importedAsset.uri
      : '';
    return manifest.projectId === project.session.document.projectId &&
      manifest.name === project.session.document.projectName &&
      manifest.layerCount === project.session.document.layers.length &&
      (manifest.coverAssetUri === resolvedCover || (legacyRawCover !== '' && manifest.coverAssetUri === legacyRawCover)) &&
      manifest.isRaw === ProjectRepositoryService.resolveIsRaw(project.session) &&
      project.session.dirty === false;
  }

  private static isValidLegacyFile(legacy: LegacySessionFile): boolean {
    return legacy !== undefined && legacy !== null && legacy.lumenVersion === 1 &&
      ProjectRepositoryService.isValidTimestamp(legacy.savedAt) &&
      legacy.session !== undefined && legacy.session !== null &&
      ProjectRepositoryService.isValidSession(legacy.session) &&
      ProjectRepositoryService.isValidProjectId(legacy.session.document.projectId);
  }

  private static assertValidSession(session: EditorSession): void {
    if (!ProjectRepositoryService.isValidSession(session)) {
      throw new Error('项目会话结构无效，未写入本地项目库');
    }
  }

  private static isValidSession(session: EditorSession): boolean {
    if (session === undefined || session === null || session.document === undefined || session.document === null ||
      session.viewport === undefined || session.viewport === null || !Array.isArray(session.document.layers)) {
      return false;
    }
    const document = session.document;
    if (!ProjectRepositoryService.isValidProjectId(document.projectId) ||
      !ProjectRepositoryService.isNonEmptyString(document.projectName) ||
      !ProjectRepositoryService.isFiniteNumber(document.documentVersion) || document.documentVersion < 1 ||
      !ProjectRepositoryService.isFiniteNumber(document.width) || document.width < 0 ||
      !ProjectRepositoryService.isFiniteNumber(document.height) || document.height < 0 ||
      typeof document.colorProfile !== 'string' || typeof document.hasImportedAsset !== 'boolean' ||
      !isValidDocumentColorPipeline(document.colorPipeline) ||
      document.importedAsset === undefined || document.importedAsset === null || document.layers.length === 0) {
      return false;
    }
    if ((document.importedAsset.source !== '图库' && document.importedAsset.source !== '文件') ||
      typeof document.importedAsset.uri !== 'string' ||
      typeof document.importedAsset.fileName !== 'string' || typeof document.importedAsset.extension !== 'string' ||
      typeof document.importedAsset.isRawCandidate !== 'boolean' ||
      typeof document.importedAsset.sizeText !== 'string' ||
      !ProjectRepositoryService.isFiniteNumber(document.importedAsset.sizeBytes) || document.importedAsset.sizeBytes < 0 ||
      typeof document.importedAsset.modifiedTimeText !== 'string' ||
      typeof document.importedAsset.isOriginalPhoto !== 'boolean' ||
      (document.importedAsset.displayUri !== undefined && typeof document.importedAsset.displayUri !== 'string') ||
      (document.hasImportedAsset && document.importedAsset.uri === '')) {
      return false;
    }
    if (!ProjectRepositoryService.isValidParameterSyncSelection(document)) {
      return false;
    }
    let selectedLayerFound = session.selectedLayerId === '';
    let selectionTargetFound = document.selection === undefined;
    for (let index = 0; index < document.layers.length; index++) {
      if (!ProjectRepositoryService.isValidLayer(document.layers[index])) {
        return false;
      }
      if (document.layers[index].id === session.selectedLayerId) {
        selectedLayerFound = true;
      }
      if (document.selection !== undefined && document.layers[index].id === document.selection.targetLayerId) {
        selectionTargetFound = true;
      }
      for (let comparedIndex = index + 1; comparedIndex < document.layers.length; comparedIndex++) {
        if (document.layers[index].id === document.layers[comparedIndex].id) {
          return false;
        }
      }
    }
    if (!buildLayerHierarchy(document.layers).valid ||
      (document.selection !== undefined && !isValidSelectionDescriptor(document.selection))) {
      return false;
    }
    return selectedLayerFound && selectionTargetFound && ProjectRepositoryService.isFiniteNumber(session.viewport.zoom) &&
      session.viewport.zoom > 0 &&
      ProjectRepositoryService.isFiniteNumber(session.viewport.offsetX) &&
      ProjectRepositoryService.isFiniteNumber(session.viewport.offsetY) &&
      ProjectRepositoryService.isFiniteNumber(session.viewport.rotation) &&
      typeof session.selectedLayerId === 'string' && typeof session.activeTool === 'string' &&
      typeof session.activePanel === 'string' && typeof session.dirty === 'boolean';
  }

  private static isValidLayer(layer: EditorLayer): boolean {
    return layer !== undefined && layer !== null &&
      ProjectRepositoryService.isNonEmptyString(layer.id) && typeof layer.name === 'string' &&
      typeof layer.type === 'string' && typeof layer.visible === 'boolean' && typeof layer.locked === 'boolean' &&
      ProjectRepositoryService.isFiniteNumber(layer.opacity) && layer.opacity >= 0 && layer.opacity <= 1 &&
      typeof layer.assetUri === 'string' &&
      (layer.displayAssetUri === undefined || typeof layer.displayAssetUri === 'string') &&
      typeof layer.color === 'string' && ProjectRepositoryService.isFiniteNumber(layer.x) &&
      ProjectRepositoryService.isFiniteNumber(layer.y) && ProjectRepositoryService.isFiniteNumber(layer.width) &&
      layer.width > 0 && ProjectRepositoryService.isFiniteNumber(layer.height) && layer.height > 0 &&
      ProjectRepositoryService.isFiniteNumber(layer.rotation) &&
      ProjectRepositoryService.isFiniteNumber(layer.scaleX) && layer.scaleX > 0 &&
      ProjectRepositoryService.isFiniteNumber(layer.scaleY) && layer.scaleY > 0 &&
      typeof layer.blendMode === 'string' && ProjectRepositoryService.isValidLayerHierarchyFields(layer) &&
      ProjectRepositoryService.isValidTextFontFields(layer) &&
      ProjectRepositoryService.isValidLayerMaskFields(layer) &&
      ProjectRepositoryService.isValidLayerGeometryFields(layer) &&
      ProjectRepositoryService.isValidLayerLutFields(layer) &&
      (layer.rawSourceFileName === undefined ||
        (typeof layer.rawSourceFileName === 'string' && layer.rawSourceFileName.trim() !== '')) &&
      ProjectRepositoryService.isValidWorkflowProvenanceFields(layer);
  }

  private static isValidWorkflowProvenanceFields(layer: EditorLayer): boolean {
    const hasJobId = layer.sourceWorkflowJobId !== undefined;
    const hasArtifactId = layer.sourceArtifactId !== undefined;
    if (hasJobId !== hasArtifactId) {
      return false;
    }
    if (!hasJobId) {
      return layer.workflowResult === undefined;
    }
    if (!(typeof layer.sourceWorkflowJobId === 'string' &&
      ProjectRepositoryService.isValidProjectId(layer.sourceWorkflowJobId) &&
      typeof layer.sourceArtifactId === 'string' &&
      ProjectRepositoryService.isValidProjectId(layer.sourceArtifactId))) {
      return false;
    }
    if (layer.workflowResult === undefined) {
      return true;
    }
    if (!isValidWorkflowEditableResultMetadata(layer.workflowResult) ||
      layer.workflowResult.jobId !== layer.sourceWorkflowJobId) {
      return false;
    }
    for (let index = 0; index < layer.workflowResult.artifacts.length; index += 1) {
      if (layer.workflowResult.artifacts[index].artifactId === layer.sourceArtifactId) {
        return true;
      }
    }
    return false;
  }

  private static isValidParameterSyncSelection(document: EditorDocument): boolean {
    const selection = document.lastParameterSyncSelection;
    return selection === undefined || (typeof selection.exposure === 'boolean' &&
      typeof selection.whiteBalance === 'boolean' && typeof selection.tone === 'boolean' &&
      typeof selection.color === 'boolean' && typeof selection.toneCurve === 'boolean' &&
      typeof selection.hsl === 'boolean' && typeof selection.landscapeDetail === 'boolean' &&
      typeof selection.lut === 'boolean' && typeof selection.lens === 'boolean' &&
      typeof selection.perspective === 'boolean' && typeof selection.crop === 'boolean' &&
      typeof selection.localAdjustments === 'boolean');
  }

  private static isValidLayerLutFields(layer: EditorLayer): boolean {
    return layer.lut === undefined || CubeLutRepositoryService.isValidLayerSettings(layer.lut);
  }

  private static isValidTextFontFields(layer: EditorLayer): boolean {
    const hasAnyFontField = layer.textFontFamily !== undefined || layer.textFontUri !== undefined ||
      layer.textFontSource !== undefined;
    if (!hasAnyFontField) {
      return true;
    }
    if (layer.type !== '文字' || typeof layer.textFontFamily !== 'string' ||
      layer.textFontFamily.trim() === '' || typeof layer.textFontUri !== 'string' ||
      typeof layer.textFontSource !== 'string') {
      return false;
    }
    if (layer.textFontSource !== 'default' && layer.textFontSource !== 'system' &&
      layer.textFontSource !== 'imported') {
      return false;
    }
    return layer.textFontSource === 'default' || layer.textFontUri.trim() !== '';
  }

  private static isValidLayerHierarchyFields(layer: EditorLayer): boolean {
    if (layer.parentGroupId !== undefined &&
      (typeof layer.parentGroupId !== 'string' || layer.parentGroupId.trim() === '')) {
      return false;
    }
    if (layer.type === GROUP_LAYER_TYPE) {
      return typeof layer.groupCollapsed === 'boolean';
    }
    return layer.groupCollapsed === undefined;
  }

  private static isValidLayerGeometryFields(layer: EditorLayer): boolean {
    if (layer.geometry === undefined) {
      return true;
    }
    if (typeof layer.geometry !== 'object' || layer.geometry === null) {
      return false;
    }
    const geometry = layer.geometry;
    if (!ProjectRepositoryService.isOptionalFiniteNumber(geometry.rotationDegrees) ||
      !ProjectRepositoryService.isOptionalFiniteNumber(geometry.horizonDegrees) ||
      !ProjectRepositoryService.isOptionalFiniteNumber(geometry.verticalPerspective) ||
      !ProjectRepositoryService.isOptionalFiniteNumber(geometry.horizontalPerspective) ||
      !ProjectRepositoryService.isOptionalFiniteNumber(geometry.scale)) {
      return false;
    }
    if (geometry.lens !== undefined &&
      (!ProjectRepositoryService.isOptionalFiniteNumber(geometry.lens.k1) ||
        !ProjectRepositoryService.isOptionalFiniteNumber(geometry.lens.k2) ||
        !ProjectRepositoryService.isOptionalFiniteNumber(geometry.lens.k3) ||
        !ProjectRepositoryService.isOptionalFiniteNumber(geometry.lens.p1) ||
        !ProjectRepositoryService.isOptionalFiniteNumber(geometry.lens.p2))) {
      return false;
    }
    if (geometry.chromaticAberration !== undefined &&
      (!ProjectRepositoryService.isOptionalFiniteNumber(geometry.chromaticAberration.redScale) ||
        !ProjectRepositoryService.isOptionalFiniteNumber(geometry.chromaticAberration.blueScale))) {
      return false;
    }
    if (geometry.vignette !== undefined &&
      (!ProjectRepositoryService.isOptionalFiniteNumber(geometry.vignette.amount) ||
        !ProjectRepositoryService.isOptionalFiniteNumber(geometry.vignette.falloff))) {
      return false;
    }
    if (geometry.crop !== undefined &&
      (!ProjectRepositoryService.isOptionalFiniteNumber(geometry.crop.left) ||
        !ProjectRepositoryService.isOptionalFiniteNumber(geometry.crop.top) ||
        !ProjectRepositoryService.isOptionalFiniteNumber(geometry.crop.right) ||
        !ProjectRepositoryService.isOptionalFiniteNumber(geometry.crop.bottom))) {
      return false;
    }
    if (geometry.lensProfile !== undefined && !ProjectRepositoryService.isValidLensProfileProvenance(geometry.lensProfile)) {
      return false;
    }
    return true;
  }

  private static isValidLensProfileProvenance(value: {
    applicationVersion: string; profileId: string; profileVersion: string;
    resolvedCoefficientsFingerprint: string; sourceMetadataFingerprint: string;
  }): boolean {
    return typeof value.applicationVersion === 'string' && value.applicationVersion.trim() !== '' &&
      typeof value.profileId === 'string' && value.profileId.trim() !== '' &&
      typeof value.profileVersion === 'string' && value.profileVersion.trim() !== '' &&
      typeof value.resolvedCoefficientsFingerprint === 'string' && value.resolvedCoefficientsFingerprint.trim() !== '' &&
      typeof value.sourceMetadataFingerprint === 'string' && value.sourceMetadataFingerprint.trim() !== '';
  }

  private static isOptionalFiniteNumber(value?: number): boolean {
    return value === undefined || ProjectRepositoryService.isFiniteNumber(value);
  }

  private static isValidLayerMaskFields(layer: EditorLayer): boolean {
    if (layer.maskUri === undefined) {
      return layer.maskEnabled === undefined && layer.maskInverted === undefined &&
        layer.maskDensity === undefined &&
        layer.maskWidth === undefined && layer.maskHeight === undefined && layer.maskKind === undefined &&
        layer.maskGradientEdit === undefined;
    }
    if (typeof layer.maskUri !== 'string' || layer.maskUri.trim() === '' ||
      typeof layer.maskEnabled !== 'boolean' || typeof layer.maskInverted !== 'boolean') {
      return false;
    }
    if (layer.maskDensity === undefined || !ProjectRepositoryService.isFiniteNumber(layer.maskDensity) ||
      layer.maskDensity < 0 || layer.maskDensity > 1) {
      return false;
    }
    if (layer.maskWidth !== undefined &&
      (!ProjectRepositoryService.isFiniteNumber(layer.maskWidth) || layer.maskWidth <= 0 ||
        Math.floor(layer.maskWidth) !== layer.maskWidth)) {
      return false;
    }
    if (layer.maskHeight !== undefined &&
      (!ProjectRepositoryService.isFiniteNumber(layer.maskHeight) || layer.maskHeight <= 0 ||
        Math.floor(layer.maskHeight) !== layer.maskHeight)) {
      return false;
    }
    if ((layer.maskWidth === undefined) !== (layer.maskHeight === undefined)) {
      return false;
    }
    if (layer.maskKind !== undefined &&
      layer.maskKind !== 'blank' && layer.maskKind !== 'brush' && layer.maskKind !== 'linear-gradient' &&
      layer.maskKind !== 'radial-gradient' && layer.maskKind !== 'luminance-range' &&
      layer.maskKind !== 'color-range' && layer.maskKind !== 'combined' && layer.maskKind !== 'inverted' &&
      layer.maskKind !== 'selection' && layer.maskKind !== 'sky' && layer.maskKind !== 'ground' &&
      layer.maskKind !== 'stars' && layer.maskKind !== 'hdr-deghost' && layer.maskKind !== 'focus-source' &&
      layer.maskKind !== 'panorama-seam' && layer.maskKind !== 'milky-way-boundary') {
      return false;
    }
    return ProjectRepositoryService.isValidMaskGradientEdit(layer);
  }

  private static isValidMaskGradientEdit(layer: EditorLayer): boolean {
    const edit = layer.maskGradientEdit;
    if (edit === undefined) return true;
    if (edit.mode !== 'linear' && edit.mode !== 'radial') return false;
    if (edit.combineMode !== 'replace' && edit.combineMode !== 'union' &&
      edit.combineMode !== 'intersection' && edit.combineMode !== 'subtract') return false;
    const values: number[] = [edit.startX, edit.startY, edit.endX, edit.endY, edit.hardness];
    for (let index = 0; index < values.length; index += 1) {
      if (!ProjectRepositoryService.isFiniteNumber(values[index]) || values[index] < 0 || values[index] > 1) {
        return false;
      }
    }
    const baseMaskUri = edit.baseMaskUri === undefined ? '' : edit.baseMaskUri.trim();
    return edit.combineMode === 'replace' ? baseMaskUri === '' : baseMaskUri !== '';
  }

  private static createManifest(session: EditorSession, createdAt: string, updatedAt: string,
    lastOpenedAt: string): ProjectManifest {
    return {
      schemaVersion: LUMEN_PROJECT_SCHEMA_VERSION,
      projectId: session.document.projectId,
      name: session.document.projectName,
      createdAt,
      updatedAt,
      lastOpenedAt,
      layerCount: session.document.layers.length,
      coverAssetUri: ProjectRepositoryService.resolveCoverAssetUri(session),
      isRaw: ProjectRepositoryService.resolveIsRaw(session)
    };
  }

  private static toMetadata(manifest: ProjectManifest): ProjectMetadata {
    return {
      projectId: manifest.projectId,
      name: manifest.name,
      createdAt: manifest.createdAt,
      updatedAt: manifest.updatedAt,
      lastOpenedAt: manifest.lastOpenedAt,
      layerCount: manifest.layerCount,
      coverAssetUri: manifest.coverAssetUri,
      isRaw: manifest.isRaw
    };
  }

  private static copyForPersistence(session: EditorSession): EditorSession {
    const copy = EditorSessionService.cloneSession(session);
    ProjectRepositoryService.normalizeLayerMaskFields(copy);
    ProjectRepositoryService.normalizeLayerHierarchyFields(copy);
    ProjectRepositoryService.normalizeLayerTextFontFields(copy);
    ProjectRepositoryService.normalizeLayerAdjustmentFields(copy);
    // dirty 表示内存中的未保存修改；落盘成功的快照永远是干净状态。
    copy.dirty = false;
    return copy;
  }

  private static resolveCoverAssetUri(session: EditorSession): string {
    const visibleIndexes = collectEffectivelyVisibleLayerIndexes(session.document.layers);
    for (let index = visibleIndexes.length - 1; index >= 0; index--) {
      const layer = session.document.layers[visibleIndexes[index]];
      const displayAssetUri = layer.displayAssetUri === undefined ? '' : layer.displayAssetUri.trim();
      if (displayAssetUri !== '') {
        return displayAssetUri;
      }
      if (layer.assetUri !== '' && layer.type !== 'RAW') {
        return layer.assetUri;
      }
    }
    const importedDisplayUri = session.document.importedAsset.displayUri === undefined
      ? '' : session.document.importedAsset.displayUri.trim();
    if (session.document.hasImportedAsset && importedDisplayUri !== '') {
      return importedDisplayUri;
    }
    if (session.document.hasImportedAsset && !session.document.importedAsset.isRawCandidate &&
      session.document.importedAsset.uri !== '') {
      return session.document.importedAsset.uri;
    }
    return '';
  }

  private static resolveIsRaw(session: EditorSession): boolean {
    if (session.document.hasImportedAsset && session.document.importedAsset.isRawCandidate) {
      return true;
    }
    for (let index = 0; index < session.document.layers.length; index++) {
      if (session.document.layers[index].type === 'RAW') {
        return true;
      }
    }
    return false;
  }

  private static collectSessionAssetUris(session: EditorSession): string[] {
    const uris: string[] = [];
    if (session.document.importedAsset.uri !== '') {
      uris.push(session.document.importedAsset.uri);
    }
    const importedDisplayUri = session.document.importedAsset.displayUri === undefined
      ? '' : session.document.importedAsset.displayUri;
    if (importedDisplayUri !== '' && uris.indexOf(importedDisplayUri) < 0) {
      uris.push(importedDisplayUri);
    }
    for (let index = 0; index < session.document.layers.length; index++) {
      const layer = session.document.layers[index];
      const assetUri = layer.assetUri;
      if (assetUri !== '' && uris.indexOf(assetUri) < 0) {
        uris.push(assetUri);
      }
      const displayAssetUri = layer.displayAssetUri === undefined ? '' : layer.displayAssetUri;
      if (displayAssetUri !== '' && uris.indexOf(displayAssetUri) < 0) {
        uris.push(displayAssetUri);
      }
      const maskUri = layer.maskUri === undefined ? '' : layer.maskUri;
      if (maskUri !== '' && uris.indexOf(maskUri) < 0) {
        uris.push(maskUri);
      }
      const gradientBaseMaskUri = layer.maskGradientEdit?.baseMaskUri === undefined
        ? '' : layer.maskGradientEdit.baseMaskUri;
      if (gradientBaseMaskUri !== '' && uris.indexOf(gradientBaseMaskUri) < 0) {
        uris.push(gradientBaseMaskUri);
      }
      const rawSourceUri = layer.rawSourceUri === undefined ? '' : layer.rawSourceUri;
      if (rawSourceUri !== '' && uris.indexOf(rawSourceUri) < 0) {
        uris.push(rawSourceUri);
      }
    }
    return uris;
  }

  private static removeOrphanedOwnedAssets(context: common.Context, candidates: string[]): void {
    if (candidates.length === 0) {
      return;
    }
    // 任一兄弟项目暂时不可读时，宁可延迟回收也不能把它仍引用的共享资产误删。
    let referenced: string[];
    let historyReferenced: string[];
    try {
      if (!ProjectRepositoryService.allProjectSnapshotsReadable(context)) return;
      referenced = ProjectRepositoryService.collectReferencedAssetUris(context);
      historyReferenced = ProjectHistoryRepositoryService.collectReferencedAssetUris(context);
    } catch (_error) {
      // 正式项目已删除；引用复查失败只延后资产回收，不能误报项目删除失败或猜测资产无引用。
      return;
    }
    for (let historyIndex = 0; historyIndex < historyReferenced.length; historyIndex++) {
      if (referenced.indexOf(historyReferenced[historyIndex]) < 0) {
        referenced.push(historyReferenced[historyIndex]);
      }
    }

    const assetDirectoryPrefix = `${context.filesDir}/lumen-assets/`;
    const blankLayerPrefix = `${context.filesDir}/lumen-blank-`;
    const maskDirectoryPrefix = `${context.filesDir}/lumen-masks/`;
    for (let candidateIndex = 0; candidateIndex < candidates.length; candidateIndex++) {
      const candidate = candidates[candidateIndex];
      const isOwned = candidate.startsWith(assetDirectoryPrefix) || candidate.startsWith(blankLayerPrefix) ||
        candidate.startsWith(maskDirectoryPrefix);
      if (!isOwned || referenced.indexOf(candidate) >= 0) {
        continue;
      }
      try {
        if (fileIo.accessSync(candidate)) fileIo.unlinkSync(candidate);
      } catch (_error) {
        // 项目本身已安全删除；无法回收的沙箱资产留待后续存储维护重试。
      }
    }
  }

  private static allProjectSnapshotsReadable(context: common.Context): boolean {
    const directory = ProjectRepositoryService.getProjectDirectory(context);
    const names = fileIo.listFileSync(directory);
    for (let index = 0; index < names.length; index += 1) {
      if (!names[index].endsWith(PROJECT_FILE_SUFFIX)) continue;
      if (ProjectRepositoryService.readAndValidate(`${directory}/${names[index]}`) === undefined) return false;
    }
    return true;
  }

  private static resolveDuplicateName(sourceName: string, requestedName?: string): string {
    if (requestedName !== undefined && requestedName.trim() !== '') {
      return requestedName.trim();
    }
    return `${sourceName} 副本`;
  }

  private static normalizeLayerMaskFields(session: EditorSession): void {
    if (session === undefined || session === null || session.document === undefined ||
      session.document === null || !Array.isArray(session.document.layers)) {
      return;
    }
    for (let index = 0; index < session.document.layers.length; index += 1) {
      const layer = session.document.layers[index];
      if (layer.maskUri === undefined) {
        // 标准 V1 项目没有任何蒙版字段，不需要写入冗余默认值。
        continue;
      }
      if (typeof layer.maskUri !== 'string' || layer.maskUri.trim() === '') {
        // 非法引用留给结构校验拒绝，不能用“迁移”静默抹掉损坏数据。
        continue;
      }
      if (layer.maskEnabled === undefined) {
        layer.maskEnabled = true;
      }
      if (layer.maskInverted === undefined) {
        layer.maskInverted = false;
      }
      if (layer.maskDensity === undefined) {
        layer.maskDensity = 1;
      }
      // 宽高是加速诊断元数据，早期 maskUri-only 快照允许缺失；导出仍会实际解码验证 PNG。
      if ((layer.maskWidth === undefined) !== (layer.maskHeight === undefined)) {
        layer.maskWidth = undefined;
        layer.maskHeight = undefined;
      }
    }
  }

  private static normalizeLayerHierarchyFields(session: EditorSession): void {
    if (session === undefined || session === null || session.document === undefined ||
      session.document === null || !Array.isArray(session.document.layers)) {
      return;
    }
    for (let index = 0; index < session.document.layers.length; index += 1) {
      const layer = session.document.layers[index];
      // 旧工程没有分组字段时保持根层语义；早期组节点缺折叠状态时补默认值。
      if (layer.type === GROUP_LAYER_TYPE && layer.groupCollapsed === undefined) {
        layer.groupCollapsed = false;
      }
    }
  }

  private static normalizeLayerTextFontFields(session: EditorSession): void {
    if (session === undefined || session === null || session.document === undefined ||
      session.document === null || !Array.isArray(session.document.layers)) {
      return;
    }
    for (let index = 0; index < session.document.layers.length; index += 1) {
      const layer = session.document.layers[index];
      if (layer.type !== '文字') {
        continue;
      }
      const hasAnyFontField = layer.textFontFamily !== undefined || layer.textFontUri !== undefined ||
        layer.textFontSource !== undefined;
      if (!hasAnyFontField) {
        // 旧工程的文字 PNG 已经固化了原显示；再次编辑时使用系统默认字体。
        layer.textFontFamily = 'HarmonyOS Sans';
        layer.textFontUri = '';
        layer.textFontSource = 'default';
      }
    }
  }

  /**
   * V1 项目和预发布快照可能只有扁平调色字段，或缺少后续加入的 RGB 曲线与三向分级。
   * 读取和落盘都统一补成完整中性配方，旧值通过 fromLayer 迁移，绝不改变源像素资产。
   */
  private static normalizeLayerAdjustmentFields(session: EditorSession): void {
    if (session === undefined || session === null || session.document === undefined ||
      session.document === null || !Array.isArray(session.document.layers)) {
      return;
    }
    for (let index = 0; index < session.document.layers.length; index += 1) {
      const layer = session.document.layers[index];
      const normalized = AdjustmentPipelineService.fromLayer(layer);
      layer.adjustments = normalized;
      layer.exposure = normalized.exposure;
      layer.temperature = normalized.temperature;
      layer.tint = normalized.tint;
      layer.contrast = normalized.contrast;
      layer.saturation = normalized.saturation;
    }
  }

  private static createAvailableProjectId(context: common.Context): string {
    const base = `local-${Date.now()}`;
    let candidate = base;
    let suffix = 1;
    while (fileIo.accessSync(ProjectRepositoryService.getProjectPath(context, candidate))) {
      candidate = `${base}-${suffix}`;
      suffix++;
    }
    return candidate;
  }

  private static createAvailableTemporaryPath(path: string): string {
    const base = `${path}.tmp-${Date.now()}`;
    let candidate = base;
    let suffix = 1;
    while (fileIo.accessSync(candidate)) {
      candidate = `${base}-${suffix}`;
      suffix++;
    }
    return candidate;
  }

  private static assertValidProjectId(projectId: string): void {
    if (!ProjectRepositoryService.isValidProjectId(projectId)) {
      throw new Error('项目 ID 无效');
    }
  }

  private static isValidProjectId(projectId: string): boolean {
    if (!ProjectRepositoryService.isNonEmptyString(projectId) || projectId.length > MAX_PROJECT_ID_LENGTH ||
      projectId === '.' || projectId === '..') {
      return false;
    }
    for (let index = 0; index < projectId.length; index++) {
      const code = projectId.charCodeAt(index);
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

  private static isNonEmptyString(value: string): boolean {
    return typeof value === 'string' && value.trim() !== '';
  }

  private static isFiniteNumber(value: number): boolean {
    return typeof value === 'number' && Number.isFinite(value);
  }

  private static isValidTimestamp(value: string): boolean {
    return typeof value === 'string' && value !== '' && Number.isFinite(Date.parse(value));
  }

  private static quarantineFile(context: common.Context, sourcePath: string, sourceName: string): void {
    if (!fileIo.accessSync(sourcePath)) {
      return;
    }
    const directory = ProjectRepositoryService.getQuarantineDirectory(context);
    const safeName = ProjectRepositoryService.sanitizeQuarantineName(sourceName);
    const timestamp = Date.now();
    let destination = `${directory}/${safeName}.${timestamp}.corrupt`;
    let suffix = 1;
    while (fileIo.accessSync(destination)) {
      destination = `${directory}/${safeName}.${timestamp}-${suffix}.corrupt`;
      suffix++;
    }
    try {
      fileIo.moveFileSync(sourcePath, destination, 1);
    } catch (error) {
      // 隔离失败时仍跳过损坏项目；不删除用户文件，以便后续人工恢复。
    }
  }

  private static sanitizeQuarantineName(name: string): string {
    let sanitized = '';
    for (let index = 0; index < name.length; index++) {
      const code = name.charCodeAt(index);
      const isDigit = code >= 48 && code <= 57;
      const isUppercase = code >= 65 && code <= 90;
      const isLowercase = code >= 97 && code <= 122;
      const isSafePunctuation = code === 45 || code === 46 || code === 95;
      sanitized += isDigit || isUppercase || isLowercase || isSafePunctuation ? name.charAt(index) : '_';
    }
    return sanitized === '' ? 'invalid-project' : sanitized;
  }
}
