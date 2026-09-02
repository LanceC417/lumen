import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import * as structure from '../../entry/src/main/ets/services/editor/LayerStructureMath.ts';
import * as layout from '../../entry/src/main/ets/services/editor/LayerLayoutMath.ts';
import * as curves from '../../entry/src/main/ets/services/render/PhotographicCurveMath.ts';
import * as landscape from '../../entry/src/main/ets/services/render/LandscapeEffectMath.ts';
import { copyLayerMaskGradientEdit } from '../../entry/src/main/ets/models/LayerMaskGradientEditMath.ts';
import {
  copyDocumentColorPipeline,
  isValidDocumentColorPipeline
} from '../../entry/src/main/ets/models/DocumentColorPipeline.ts';

// 只移除平台导入和类型，保留生产类的全部方法体；依赖以显式参数替换。
export function production(path, name, dependencies = {}) {
  const source = readFileSync(new URL(`../../entry/src/main/ets/${path}`, import.meta.url), 'utf8');
  const body = source.replace(/^import[\s\S]*?;\n/gm, '')
    .replace(/^export\s*\{[\s\S]*?\}\s*from\s*[^;]+;\n/gm, '').replace(/export /g, '');
  return new Function(...Object.keys(dependencies), `${stripTypeScriptTypes(body)}\nreturn ${name};`)
    (...Object.values(dependencies));
}

export const Pipeline = production('services/render/AdjustmentPipelineService.ets',
  'AdjustmentPipelineService', { ...curves, ...landscape });
export const Editor = production('services/editor/EditorSessionService.ets', 'EditorSessionService', {
  ...structure, ...layout, AdjustmentPipelineService: Pipeline, copyDocumentColorPipeline, copyLayerMaskGradientEdit
});
export const History = production('services/editor/EditorHistoryController.ets', 'EditorHistoryController', {
  EditorSessionService: Editor
});

export function session(id = 'A', uri = '/app/files/lumen-assets/shared.jpg') {
  const value = Editor.createSessionFromAsset({ source: '文件', uri, fileName: `${id}.jpg`, extension: 'jpg',
    isRawCandidate: false, sizeText: '128 B', sizeBytes: 128, modifiedTimeText: '', isOriginalPhoto: true,
    pixelWidth: 320, pixelHeight: 240 });
  value.document.projectId = id;
  value.document.projectName = `项目 ${id}`;
  return value;
}

// FileIO 替身只模拟路径、字节、句柄和故障，不模拟仓储的校验、迁移或原子事务。
export function memoryTextDisk() {
  const files = new Map(), directories = new Set(), handles = new Map(), calls = [];
  let nextFd = 0, fault = () => undefined;
  const pathFor = value => typeof value === 'number' ? handles.get(value) : value;
  const visit = (operation, path, extra) => { calls.push({ operation, path, extra }); return fault(operation, path, extra); };
  const fileIo = {
    OpenMode: { READ_ONLY: 1, READ_WRITE: 2, CREATE: 4, TRUNC: 8 },
    accessSync(path) { visit('access', path); return files.has(path) || directories.has(path); },
    mkdirSync(path) { visit('mkdir', path); directories.add(path); },
    listFileSync(path) {
      visit('list', path);
      return [...files.keys()].filter(name => name.startsWith(`${path}/`) &&
        !name.slice(path.length + 1).includes('/')).map(name => name.slice(path.length + 1));
    },
    readTextSync(path) {
      visit('read', path);
      if (!files.has(path)) throw new Error('missing file');
      return files.get(path);
    },
    statSync(value) { const path = pathFor(value); visit('stat', path); return { size: Buffer.byteLength(files.get(path) ?? '') }; },
    openSync(path, mode) {
      visit('open', path, mode);
      if ((mode & 8) !== 0 || !files.has(path)) files.set(path, '');
      const fd = ++nextFd; handles.set(fd, path); return { fd };
    },
    writeSync(fd, buffer) {
      const path = pathFor(fd), count = visit('write', path, buffer.byteLength);
      const length = count ?? buffer.byteLength;
      files.set(path, new TextDecoder().decode(new Uint8Array(buffer, 0, length)));
      return length;
    },
    fsyncSync(fd) { visit('fsync', pathFor(fd)); },
    closeSync(file) { visit('close', pathFor(file.fd)); handles.delete(file.fd); },
    moveFileSync(from, to, mode) {
      visit('move', from, to);
      if (!files.has(from)) throw new Error('missing source');
      if (mode === 1 && files.has(to)) throw new Error('target exists');
      files.set(to, files.get(from)); files.delete(from);
    },
    unlinkSync(path) { visit('unlink', path); files.delete(path); }
  };
  let sequence = 0;
  const util = { generateRandomUUID: () => `fixture-${++sequence}`,
    TextEncoder: class { encodeInto(value) { return new TextEncoder().encode(value); } } };
  return { fileIo, util, files, handles, directories, calls, setFault(value) { fault = value; } };
}

export function projectStorage() {
  const disk = memoryTextDisk(), context = { filesDir: '/app/files' };
  const Recency = production('services/project/ProjectRecencyRepositoryService.ets',
    'ProjectRecencyRepositoryService', disk);
  const HistoryRepository = production('services/project/ProjectHistoryRepositoryService.ets',
    'ProjectHistoryRepositoryService', { ...disk, EditorSessionService: Editor,
      LUMEN_HISTORY_FILE_KIND: 'lumen-project-history', LUMEN_HISTORY_SCHEMA_VERSION: 1 });
  const Repository = production('services/project/ProjectRepositoryService.ets', 'ProjectRepositoryService', {
    ...disk, ...structure, EditorSessionService: Editor, AdjustmentPipelineService: Pipeline,
    isValidDocumentColorPipeline,
    ProjectRecencyRepositoryService: Recency, ProjectHistoryRepositoryService: HistoryRepository,
    LUMEN_PROJECT_FILE_KIND: 'lumen-project', LUMEN_PROJECT_SCHEMA_VERSION: 1,
    toUserFacingErrorMessage: (message, fallback) => message || fallback
  });
  const Library = production('services/project/ProjectLibraryController.ets', 'ProjectLibraryController', {
    EditorSessionService: Editor, ProjectRepositoryService: Repository,
    ProjectHistoryRepositoryService: HistoryRepository
  });
  return { ...disk, context, Recency, HistoryRepository, Repository, Library,
    path: id => `/app/files/lumen-projects/${id}.lumen.json`,
    historyPath: id => `/app/files/lumen-projects/${id}.history.json` };
}

export function deferred() {
  let resolve, reject;
  const promise = new Promise((yes, no) => { resolve = yes; reject = no; });
  return { promise, resolve, reject };
}

export const flush = async () => { for (let index = 0; index < 12; index++) await Promise.resolve(); };
