import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import {
  RawDevelopmentAdjustments,
  RawDevelopmentCancelToken,
  RawDevelopmentPreviewBaseResult,
  RawDevelopmentPreviewRenderResult,
  RawDevelopmentProgress,
  RawDevelopmentProgressHandler
} from './RawDevelopmentContracts';
import { RawDevelopmentService } from './RawDevelopmentService';
import {
  RawPreviewError,
  RawPreviewRequest,
  RawPreviewResult,
  RawPreviewToken
} from './RawPreviewContracts';
import {
  createRawPreviewBaseIdentity,
  createRawPreviewCacheIdentity,
  isNeutralRawPreviewAdjustments,
  normalizeRawPreviewAdjustments,
  RawPreviewCacheIdentity
} from './RawPreviewMath';

const RAW_PREVIEW_DIRECTORY_NAME: string = 'lumen-raw-previews';
const MAXIMUM_CACHE_ENTRIES_PER_CONTEXT: number = 12;
const MAXIMUM_BASE_ENTRIES_PER_CONTEXT: number = 4;
const MAXIMUM_BASE_BYTES_PER_CONTEXT: number = 48 * 1024 * 1024;

interface RawPreviewRequestState {
  consumerId: string;
  contextCacheDirectory: string;
  version: number;
  requestId: string;
  cacheKey: string;
  baseKey: string;
}

interface RawPreviewSubscriber {
  requestId: string;
  onProgress?: RawDevelopmentProgressHandler;
}

interface RawPreviewInFlightJob {
  cacheKey: string;
  contextCacheDirectory: string;
  token: RawDevelopmentCancelToken;
  subscribers: RawPreviewSubscriber[];
  promise: Promise<RawDevelopmentPreviewRenderResult>;
  completed: boolean;
}

interface RawPreviewCacheEntry {
  cacheKey: string;
  fileKey: string;
  baseKey: string;
  neutralPath: string;
  neutralBytesWritten: number;
  contextCacheDirectory: string;
  result: RawDevelopmentPreviewRenderResult;
  lastUsedAt: number;
}

interface RawPreviewBaseJob {
  baseKey: string;
  contextCacheDirectory: string;
  token: RawDevelopmentCancelToken;
  subscribers: RawPreviewSubscriber[];
  promise: Promise<RawDevelopmentPreviewBaseResult>;
  completed: boolean;
}

interface RawPreviewBaseEntry {
  baseKey: string;
  fileKey: string;
  contextCacheDirectory: string;
  result: RawDevelopmentPreviewBaseResult;
  lastUsedAt: number;
}

interface RawPreviewBaseResolution {
  result: RawDevelopmentPreviewBaseResult;
  reused: boolean;
}

interface RawPreviewRegistration {
  current: RawPreviewRequestState;
  previous?: RawPreviewRequestState;
}

/**
 * RAW 调参预览协调层。
 *
 * - consumerId + version 解决同一 UI 通道的陈旧请求；
 * - canonical cache key 去重完全相同的源版本、尺寸和参数；
 * - RAW 基础解码和调参渲染分别去重；同一源只解码一次，滑块拖动只复制低分辨率像素；
 * - 取消在 64 行像素分块边界协作生效，陈旧版本不会覆盖 UI；
 * - 底层文件只存在 cacheDir/lumen-raw-previews，从不接触全尺寸显影目录。
 */
export class RawPreviewService {
  private static latestRequests: Map<string, RawPreviewRequestState> = new Map<string, RawPreviewRequestState>();
  private static inFlightJobs: Map<string, RawPreviewInFlightJob> = new Map<string, RawPreviewInFlightJob>();
  private static cache: Map<string, RawPreviewCacheEntry> = new Map<string, RawPreviewCacheEntry>();
  private static baseInFlightJobs: Map<string, RawPreviewBaseJob> = new Map<string, RawPreviewBaseJob>();
  private static baseCache: Map<string, RawPreviewBaseEntry> = new Map<string, RawPreviewBaseEntry>();
  private static initializedDirectories: string[] = [];
  private static requestCounter: number = 0;

  static createToken(consumerId: string, version: number): RawPreviewToken {
    const normalized = consumerId.trim();
    if (normalized === '' || !Number.isInteger(version) || version < 0) {
      throw new RawPreviewError('INVALID_REQUEST', 'RAW 预览 consumerId 不能为空，version 必须是非负整数', false);
    }
    return { consumerId: normalized, version, cancelled: false };
  }

  static cancel(token: RawPreviewToken): void {
    token.cancelled = true;
    const current = RawPreviewService.latestRequests.get(token.consumerId.trim());
    if (current === undefined || current.version !== token.version) {
      return;
    }
    RawPreviewService.latestRequests.delete(current.consumerId);
    RawPreviewService.detachSubscriber(current, true, true);
  }

  static async render(request: RawPreviewRequest, token: RawPreviewToken): Promise<RawPreviewResult> {
    RawPreviewService.validateRequest(request, token);
    const contextCacheDirectory = RawPreviewService.ensureDirectory(request.context);
    const normalizedAdjustments = normalizeRawPreviewAdjustments(request.adjustments);
    const adjustments: RawDevelopmentAdjustments = {
      exposureEv: normalizedAdjustments.exposureEv,
      temperatureKelvin: normalizedAdjustments.temperatureKelvin,
      tint: normalizedAdjustments.tint,
      highlightProtection: normalizedAdjustments.highlightProtection
    };
    const fileName = RawPreviewService.resolveFileName(request.uri, request.fileName);
    const sourceRevision = RawPreviewService.readSourceRevision(request.uri);
    const baseIdentity = createRawPreviewBaseIdentity(
      contextCacheDirectory,
      sourceRevision,
      fileName,
      request.maximumLongEdge
    );
    const identity = createRawPreviewCacheIdentity(
      contextCacheDirectory,
      sourceRevision,
      fileName,
      normalizedAdjustments,
      request.maximumLongEdge
    );
    const registration = RawPreviewService.registerRequest(
      token, contextCacheDirectory, identity.canonicalKey, baseIdentity.canonicalKey
    );
    const predecessor = registration.previous === undefined
      ? undefined
      : RawPreviewService.inFlightJobs.get(registration.previous.cacheKey);
    let job: RawPreviewInFlightJob | undefined = undefined;
    try {
      const cached = RawPreviewService.readCached(identity.canonicalKey);
      if (cached !== undefined) {
        if (registration.previous !== undefined) {
          RawPreviewService.detachSubscriber(registration.previous, true, true);
        }
        RawPreviewService.assertCurrent(registration.current, token);
        return RawPreviewService.publicResult(
          request, token, fileName, identity, cached.result, cached.neutralPath,
          true, true, false
        );
      }

      if (registration.previous !== undefined) {
        RawPreviewService.detachSubscriber(
          registration.previous,
          registration.previous.cacheKey !== registration.current.cacheKey,
          registration.previous.baseKey !== registration.current.baseKey
        );
      }

      const base = await RawPreviewService.resolveBase(
        request, baseIdentity, contextCacheDirectory, registration.current, token
      );
      RawPreviewService.assertCurrent(registration.current, token);
      if (isNeutralRawPreviewAdjustments(adjustments)) {
        const neutralResult = RawPreviewService.neutralRenderResult(base.result, adjustments);
        return RawPreviewService.publicResult(
          request, token, fileName, identity, neutralResult, base.result.neutralPath,
          false, base.reused, false
        );
      }

      job = RawPreviewService.inFlightJobs.get(identity.canonicalKey);
      const deduplicated = job !== undefined;
      if (job === undefined) {
        job = RawPreviewService.createJob(
          request,
          adjustments,
          identity,
          contextCacheDirectory,
          base.result,
          predecessor,
          { requestId: registration.current.requestId, onProgress: request.onProgress }
        );
        RawPreviewService.inFlightJobs.set(identity.canonicalKey, job);
      } else {
        job.subscribers.push({ requestId: registration.current.requestId, onProgress: request.onProgress });
      }
      const result = await job.promise;
      job.completed = true;
      RawPreviewService.removeJobIfCurrent(identity.canonicalKey, job);
      RawPreviewService.storeCache(
        contextCacheDirectory, identity, baseIdentity.canonicalKey, base.result, result
      );
      RawPreviewService.assertCurrent(registration.current, token);
      return RawPreviewService.publicResult(
        request, token, fileName, identity, result, base.result.neutralPath,
        false, base.reused, deduplicated
      );
    } catch (error) {
      if (job !== undefined) {
        job.completed = true;
        RawPreviewService.removeJobIfCurrent(identity.canonicalKey, job);
      }
      if (token.cancelled) {
        throw new RawPreviewError('CANCELLED', 'RAW 调参预览已取消', true);
      }
      if (!RawPreviewService.isCurrent(registration.current)) {
        throw new RawPreviewError('STALE_REQUEST', 'RAW 调参预览已被更新版本替代', true);
      }
      if ((error as RawPreviewError).code !== undefined) {
        throw error as RawPreviewError;
      }
      throw new RawPreviewError(
        'PREVIEW_FAILED',
        `RAW 调参预览失败：${RawDevelopmentService.formatError(error as Error)}`,
        true
      );
    } finally {
      RawPreviewService.detachSubscriber(registration.current, true, true);
    }
  }

  /** 使指定 UI 通道的当前请求立刻陈旧；不删除可复用的参数缓存。 */
  static invalidateConsumer(consumerId: string): void {
    const normalized = consumerId.trim();
    const current = RawPreviewService.latestRequests.get(normalized);
    if (current === undefined) {
      return;
    }
    RawPreviewService.latestRequests.delete(normalized);
    RawPreviewService.detachSubscriber(current, true, true);
  }

  /** 取消该 context 的进行中任务并清理全部 RAW 预览 PNG/临时文件。 */
  static clearCache(context: common.Context): number {
    const directory = RawPreviewService.directory(context);
    const jobs = Array.from(RawPreviewService.inFlightJobs.values());
    for (let index = 0; index < jobs.length; index += 1) {
      if (jobs[index].contextCacheDirectory === directory) {
        jobs[index].token.cancelled = true;
        RawPreviewService.inFlightJobs.delete(jobs[index].cacheKey);
      }
    }
    const baseJobs = Array.from(RawPreviewService.baseInFlightJobs.values());
    for (let index = 0; index < baseJobs.length; index += 1) {
      if (baseJobs[index].contextCacheDirectory === directory) {
        baseJobs[index].token.cancelled = true;
        RawPreviewService.baseInFlightJobs.delete(baseJobs[index].baseKey);
      }
    }
    const requestEntries = Array.from(RawPreviewService.latestRequests.entries());
    for (let index = 0; index < requestEntries.length; index += 1) {
      if (requestEntries[index][1].contextCacheDirectory === directory) {
        RawPreviewService.latestRequests.delete(requestEntries[index][0]);
      }
    }
    const cacheEntries = Array.from(RawPreviewService.cache.entries());
    for (let index = 0; index < cacheEntries.length; index += 1) {
      if (cacheEntries[index][1].contextCacheDirectory === directory) {
        RawPreviewService.cache.delete(cacheEntries[index][0]);
      }
    }
    const baseEntries = Array.from(RawPreviewService.baseCache.entries());
    for (let index = 0; index < baseEntries.length; index += 1) {
      if (baseEntries[index][1].contextCacheDirectory === directory) {
        RawPreviewService.baseCache.delete(baseEntries[index][0]);
      }
    }
    return RawPreviewService.removeMatchingFiles(directory, '');
  }

  private static async resolveBase(request: RawPreviewRequest, identity: RawPreviewCacheIdentity,
    contextCacheDirectory: string, state: RawPreviewRequestState,
    publicToken: RawPreviewToken): Promise<RawPreviewBaseResolution> {
    const cached = RawPreviewService.readBaseCached(identity.canonicalKey);
    if (cached !== undefined) {
      return { result: cached.result, reused: true };
    }
    let job = RawPreviewService.baseInFlightJobs.get(identity.canonicalKey);
    if (job !== undefined && job.token.cancelled) {
      try {
        await job.promise;
      } catch (_error) {
      }
      if (RawPreviewService.baseInFlightJobs.get(identity.canonicalKey) === job) {
        RawPreviewService.baseInFlightJobs.delete(identity.canonicalKey);
      }
      RawPreviewService.assertCurrent(state, publicToken);
      job = undefined;
    }
    const reused = job !== undefined;
    if (job === undefined) {
      const token: RawDevelopmentCancelToken = { cancelled: false };
      const subscribers: RawPreviewSubscriber[] = [
        { requestId: state.requestId, onProgress: request.onProgress }
      ];
      const promise = RawDevelopmentService.preparePreviewBase({
        context: request.context,
        uri: request.uri,
        fileName: request.fileName,
        maximumLongEdge: request.maximumLongEdge,
        outputKey: identity.fileKey,
        cancelToken: token
      }, (progress: RawDevelopmentProgress): void => {
        RawPreviewService.dispatchProgress(subscribers, progress);
      });
      job = {
        baseKey: identity.canonicalKey,
        contextCacheDirectory,
        token,
        subscribers,
        promise,
        completed: false
      };
      RawPreviewService.baseInFlightJobs.set(identity.canonicalKey, job);
    } else {
      job.subscribers.push({ requestId: state.requestId, onProgress: request.onProgress });
    }
    try {
      const result = await job.promise;
      job.completed = true;
      if (RawPreviewService.baseInFlightJobs.get(identity.canonicalKey) === job) {
        RawPreviewService.baseInFlightJobs.delete(identity.canonicalKey);
      }
      RawPreviewService.storeBase(contextCacheDirectory, identity, result);
      return { result, reused };
    } catch (error) {
      job.completed = true;
      if (RawPreviewService.baseInFlightJobs.get(identity.canonicalKey) === job) {
        RawPreviewService.baseInFlightJobs.delete(identity.canonicalKey);
      }
      throw new Error((error as Error).message);
    }
  }

  private static createJob(
    request: RawPreviewRequest,
    adjustments: RawDevelopmentAdjustments,
    identity: RawPreviewCacheIdentity,
    contextCacheDirectory: string,
    base: RawDevelopmentPreviewBaseResult,
    predecessor: RawPreviewInFlightJob | undefined,
    initialSubscriber: RawPreviewSubscriber
  ): RawPreviewInFlightJob {
    const token: RawDevelopmentCancelToken = { cancelled: false };
    const subscribers: RawPreviewSubscriber[] = [initialSubscriber];
    const promise = RawPreviewService.runJob(
      request,
      adjustments,
      identity.fileKey,
      base,
      token,
      subscribers,
      predecessor
    );
    return {
      cacheKey: identity.canonicalKey,
      contextCacheDirectory,
      token,
      subscribers,
      promise,
      completed: false
    };
  }

  private static async runJob(
    request: RawPreviewRequest,
    adjustments: RawDevelopmentAdjustments,
    outputKey: string,
    base: RawDevelopmentPreviewBaseResult,
    token: RawDevelopmentCancelToken,
    subscribers: RawPreviewSubscriber[],
    predecessor: RawPreviewInFlightJob | undefined
  ): Promise<RawDevelopmentPreviewRenderResult> {
    if (predecessor !== undefined && !predecessor.completed) {
      try {
        await predecessor.promise;
      } catch (_error) {
      }
    }
    if (token.cancelled) {
      throw new RawPreviewError('CANCELLED', 'RAW 调参预览已取消', true);
    }
    return RawDevelopmentService.renderAdjustedPreview({
      context: request.context,
      pixels: base.pixels,
      rawWidth: base.rawWidth,
      rawHeight: base.rawHeight,
      orientation: base.orientation,
      width: base.width,
      height: base.height,
      sourceWidth: base.sourceWidth,
      sourceHeight: base.sourceHeight,
      adjustments,
      outputKey,
      cancelToken: token,
      warnings: base.warnings
    }, (progress: RawDevelopmentProgress): void => {
      RawPreviewService.dispatchProgress(subscribers, progress);
    });
  }

  private static dispatchProgress(subscribers: RawPreviewSubscriber[], progress: RawDevelopmentProgress): void {
    for (let index = 0; index < subscribers.length; index += 1) {
      const handler = subscribers[index].onProgress;
      if (handler !== undefined) {
        try {
          handler(progress);
        } catch (_error) {
        }
      }
    }
  }

  private static registerRequest(token: RawPreviewToken, contextCacheDirectory: string,
    cacheKey: string, baseKey: string): RawPreviewRegistration {
    const previous = RawPreviewService.latestRequests.get(token.consumerId);
    if (previous !== undefined && token.version <= previous.version) {
      throw new RawPreviewError(
        'STALE_REQUEST',
        `RAW 预览 version ${token.version} 不新于当前版本 ${previous.version}`,
        true
      );
    }
    RawPreviewService.requestCounter += 1;
    const current: RawPreviewRequestState = {
      consumerId: token.consumerId,
      contextCacheDirectory,
      version: token.version,
      requestId: `${Date.now()}-${RawPreviewService.requestCounter}`,
      cacheKey,
      baseKey
    };
    RawPreviewService.latestRequests.set(token.consumerId, current);
    return { current, previous };
  }

  private static detachSubscriber(state: RawPreviewRequestState,
    cancelRenderIfUnused: boolean, cancelBaseIfUnused: boolean): void {
    const job = RawPreviewService.inFlightJobs.get(state.cacheKey);
    if (job !== undefined) {
      const remaining: RawPreviewSubscriber[] = [];
      for (let index = 0; index < job.subscribers.length; index += 1) {
        if (job.subscribers[index].requestId !== state.requestId) {
          remaining.push(job.subscribers[index]);
        }
      }
      job.subscribers = remaining;
      if (cancelRenderIfUnused && job.subscribers.length === 0 && !job.completed) {
        job.token.cancelled = true;
      }
    }
    const baseJob = RawPreviewService.baseInFlightJobs.get(state.baseKey);
    if (baseJob !== undefined) {
      const remainingBase: RawPreviewSubscriber[] = [];
      for (let index = 0; index < baseJob.subscribers.length; index += 1) {
        if (baseJob.subscribers[index].requestId !== state.requestId) {
          remainingBase.push(baseJob.subscribers[index]);
        }
      }
      baseJob.subscribers = remainingBase;
      if (cancelBaseIfUnused && baseJob.subscribers.length === 0 && !baseJob.completed) {
        baseJob.token.cancelled = true;
      }
    }
  }

  private static removeJobIfCurrent(cacheKey: string, job: RawPreviewInFlightJob): void {
    if (RawPreviewService.inFlightJobs.get(cacheKey) === job) {
      RawPreviewService.inFlightJobs.delete(cacheKey);
    }
  }

  private static readCached(cacheKey: string): RawPreviewCacheEntry | undefined {
    const entry = RawPreviewService.cache.get(cacheKey);
    if (entry === undefined) {
      return undefined;
    }
    if (!fileIo.accessSync(entry.result.path) || !fileIo.accessSync(entry.neutralPath)) {
      RawPreviewService.removeRenderCacheEntry(entry);
      return undefined;
    }
    try {
      const adjustedStat = fileIo.statSync(entry.result.path);
      const neutralStat = fileIo.statSync(entry.neutralPath);
      if (adjustedStat.size <= 0 || adjustedStat.size !== entry.result.bytesWritten ||
        neutralStat.size <= 0 || neutralStat.size !== entry.neutralBytesWritten) {
        RawPreviewService.removeRenderCacheEntry(entry);
        return undefined;
      }
    } catch (_error) {
      RawPreviewService.removeRenderCacheEntry(entry);
      return undefined;
    }
    entry.lastUsedAt = Date.now();
    return entry;
  }

  private static storeCache(contextCacheDirectory: string, identity: RawPreviewCacheIdentity,
    baseKey: string, base: RawDevelopmentPreviewBaseResult,
    result: RawDevelopmentPreviewRenderResult): void {
    const previous = RawPreviewService.cache.get(identity.canonicalKey);
    if (previous !== undefined) {
      RawPreviewService.removeRenderCacheEntry(previous);
    }
    RawPreviewService.cache.set(identity.canonicalKey, {
      cacheKey: identity.canonicalKey,
      fileKey: identity.fileKey,
      baseKey,
      neutralPath: base.neutralPath,
      neutralBytesWritten: base.neutralBytesWritten,
      contextCacheDirectory,
      result,
      lastUsedAt: Date.now()
    });
    RawPreviewService.pruneCache(contextCacheDirectory);
  }

  private static pruneCache(contextCacheDirectory: string): void {
    const entries: RawPreviewCacheEntry[] = [];
    const all = Array.from(RawPreviewService.cache.values());
    for (let index = 0; index < all.length; index += 1) {
      if (all[index].contextCacheDirectory === contextCacheDirectory) {
        entries.push(all[index]);
      }
    }
    entries.sort((left: RawPreviewCacheEntry, right: RawPreviewCacheEntry): number =>
      left.lastUsedAt - right.lastUsedAt);
    let removable = entries.length - MAXIMUM_CACHE_ENTRIES_PER_CONTEXT;
    for (let index = 0; index < entries.length && removable > 0; index += 1) {
      if (RawPreviewService.isCacheKeyActive(entries[index].cacheKey)) {
        continue;
      }
      RawPreviewService.removeRenderCacheEntry(entries[index]);
      removable -= 1;
    }
  }

  private static removeRenderCacheEntry(entry: RawPreviewCacheEntry): void {
    RawPreviewService.cache.delete(entry.cacheKey);
    RawPreviewService.removeFileIfPresent(entry.result.path);
    if (!RawPreviewService.isNeutralPathReferenced(entry.neutralPath) &&
      !RawPreviewService.isNeutralPathOwnedByBase(entry.neutralPath)) {
      RawPreviewService.removeFileIfPresent(entry.neutralPath);
    }
  }

  private static readBaseCached(baseKey: string): RawPreviewBaseEntry | undefined {
    const entry = RawPreviewService.baseCache.get(baseKey);
    if (entry === undefined) {
      return undefined;
    }
    const expectedBytes = entry.result.rawWidth * entry.result.rawHeight * 4;
    if (entry.result.pixels.length !== expectedBytes || expectedBytes <= 0 ||
      !fileIo.accessSync(entry.result.neutralPath)) {
      RawPreviewService.invalidateBaseEntry(entry);
      return undefined;
    }
    try {
      const stat = fileIo.statSync(entry.result.neutralPath);
      if (stat.size <= 0 || stat.size !== entry.result.neutralBytesWritten) {
        RawPreviewService.invalidateBaseEntry(entry);
        return undefined;
      }
    } catch (_error) {
      RawPreviewService.invalidateBaseEntry(entry);
      return undefined;
    }
    entry.lastUsedAt = Date.now();
    return entry;
  }

  private static storeBase(contextCacheDirectory: string, identity: RawPreviewCacheIdentity,
    result: RawDevelopmentPreviewBaseResult): void {
    const previous = RawPreviewService.baseCache.get(identity.canonicalKey);
    if (previous !== undefined && previous.result.neutralPath !== result.neutralPath &&
      !RawPreviewService.isNeutralPathReferenced(previous.result.neutralPath)) {
      RawPreviewService.removeFileIfPresent(previous.result.neutralPath);
    }
    RawPreviewService.baseCache.set(identity.canonicalKey, {
      baseKey: identity.canonicalKey,
      fileKey: identity.fileKey,
      contextCacheDirectory,
      result,
      lastUsedAt: Date.now()
    });
    RawPreviewService.pruneBaseCache(contextCacheDirectory);
  }

  private static pruneBaseCache(contextCacheDirectory: string): void {
    const entries: RawPreviewBaseEntry[] = [];
    const all = Array.from(RawPreviewService.baseCache.values());
    let totalBytes = 0;
    for (let index = 0; index < all.length; index += 1) {
      if (all[index].contextCacheDirectory === contextCacheDirectory) {
        entries.push(all[index]);
        totalBytes += all[index].result.pixels.length;
      }
    }
    entries.sort((left: RawPreviewBaseEntry, right: RawPreviewBaseEntry): number =>
      left.lastUsedAt - right.lastUsedAt);
    let remainingEntries = entries.length;
    for (let index = 0; index < entries.length &&
      (remainingEntries > MAXIMUM_BASE_ENTRIES_PER_CONTEXT ||
        totalBytes > MAXIMUM_BASE_BYTES_PER_CONTEXT); index += 1) {
      const entry = entries[index];
      if (RawPreviewService.isBaseKeyActive(entry.baseKey)) {
        continue;
      }
      RawPreviewService.baseCache.delete(entry.baseKey);
      totalBytes -= entry.result.pixels.length;
      remainingEntries -= 1;
      if (!RawPreviewService.isNeutralPathReferenced(entry.result.neutralPath)) {
        RawPreviewService.removeFileIfPresent(entry.result.neutralPath);
      }
    }
  }

  private static invalidateBaseEntry(entry: RawPreviewBaseEntry): void {
    RawPreviewService.baseCache.delete(entry.baseKey);
    const renderEntries = Array.from(RawPreviewService.cache.values());
    for (let index = 0; index < renderEntries.length; index += 1) {
      if (renderEntries[index].baseKey === entry.baseKey) {
        RawPreviewService.removeRenderCacheEntry(renderEntries[index]);
      }
    }
    RawPreviewService.removeFileIfPresent(entry.result.neutralPath);
  }

  private static isNeutralPathReferenced(path: string): boolean {
    const entries = Array.from(RawPreviewService.cache.values());
    for (let index = 0; index < entries.length; index += 1) {
      if (entries[index].neutralPath === path) {
        return true;
      }
    }
    return false;
  }

  private static isNeutralPathOwnedByBase(path: string): boolean {
    const entries = Array.from(RawPreviewService.baseCache.values());
    for (let index = 0; index < entries.length; index += 1) {
      if (entries[index].result.neutralPath === path) {
        return true;
      }
    }
    return false;
  }

  private static isCacheKeyActive(cacheKey: string): boolean {
    const requests = Array.from(RawPreviewService.latestRequests.values());
    for (let index = 0; index < requests.length; index += 1) {
      if (requests[index].cacheKey === cacheKey) {
        return true;
      }
    }
    return false;
  }

  private static isBaseKeyActive(baseKey: string): boolean {
    if (RawPreviewService.baseInFlightJobs.has(baseKey)) {
      return true;
    }
    const requests = Array.from(RawPreviewService.latestRequests.values());
    for (let index = 0; index < requests.length; index += 1) {
      if (requests[index].baseKey === baseKey) {
        return true;
      }
    }
    return false;
  }

  private static neutralRenderResult(base: RawDevelopmentPreviewBaseResult,
    adjustments: RawDevelopmentAdjustments): RawDevelopmentPreviewRenderResult {
    return {
      path: base.neutralPath,
      width: base.width,
      height: base.height,
      sourceWidth: base.sourceWidth,
      sourceHeight: base.sourceHeight,
      bytesWritten: base.neutralBytesWritten,
      adjustments,
      shadowClippingRatio: base.shadowClippingRatio,
      highlightClippingRatio: base.highlightClippingRatio,
      clippingSampleCount: base.clippingSampleCount,
      durationMs: base.durationMs,
      warnings: base.warnings.slice()
    };
  }

  private static publicResult(request: RawPreviewRequest, token: RawPreviewToken, fileName: string,
    identity: RawPreviewCacheIdentity, result: RawDevelopmentPreviewRenderResult,
    neutralPath: string, fromCache: boolean, baseDecodeReused: boolean,
    deduplicated: boolean): RawPreviewResult {
    return {
      uri: result.path,
      neutralUri: neutralPath,
      width: result.width,
      height: result.height,
      sourceUri: request.uri,
      fileName,
      maximumLongEdge: request.maximumLongEdge,
      adjustments: result.adjustments,
      shadowClippingRatio: result.shadowClippingRatio,
      highlightClippingRatio: result.highlightClippingRatio,
      clippingSampleCount: result.clippingSampleCount,
      bytesWritten: result.bytesWritten,
      durationMs: result.durationMs,
      warnings: result.warnings.slice(),
      consumerId: token.consumerId,
      requestVersion: token.version,
      cacheKey: identity.fileKey,
      fromCache,
      baseDecodeReused,
      deduplicated
    };
  }

  private static assertCurrent(state: RawPreviewRequestState, token: RawPreviewToken): void {
    if (token.cancelled) {
      throw new RawPreviewError('CANCELLED', 'RAW 调参预览已取消', true);
    }
    if (!RawPreviewService.isCurrent(state)) {
      throw new RawPreviewError('STALE_REQUEST', 'RAW 调参预览已被更新版本替代', true);
    }
  }

  private static isCurrent(state: RawPreviewRequestState): boolean {
    const current = RawPreviewService.latestRequests.get(state.consumerId);
    return current !== undefined && current.version === state.version &&
      current.requestId === state.requestId && current.cacheKey === state.cacheKey &&
      current.baseKey === state.baseKey;
  }

  private static validateRequest(request: RawPreviewRequest, token: RawPreviewToken): void {
    if (request.uri.trim() === '' || token.consumerId.trim() === '') {
      throw new RawPreviewError('INVALID_REQUEST', 'RAW URI 和 consumerId 不能为空', false);
    }
    if (!Number.isInteger(token.version) || token.version < 0) {
      throw new RawPreviewError('INVALID_REQUEST', 'RAW 预览 version 必须是非负整数', false);
    }
    if (!Number.isInteger(request.maximumLongEdge) || request.maximumLongEdge < 64 ||
      request.maximumLongEdge > 2048) {
      throw new RawPreviewError('INVALID_SIZE', 'RAW 预览最长边必须是 64 到 2048 之间的整数', false);
    }
    if (token.cancelled) {
      throw new RawPreviewError('CANCELLED', 'RAW 调参预览已取消', true);
    }
  }

  private static readSourceRevision(uri: string): string {
    let opened: fileIo.File | undefined = undefined;
    try {
      opened = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      const stat = fileIo.statSync(opened.fd);
      return `${uri}|${stat.size}|${stat.mtime}`;
    } catch (error) {
      throw new RawPreviewError(
        'INVALID_REQUEST',
        `无法读取 RAW 源文件版本：${RawDevelopmentService.formatError(error as Error)}`,
        true
      );
    } finally {
      if (opened !== undefined) {
        try {
          fileIo.closeSync(opened);
        } catch (_error) {
        }
      }
    }
  }

  private static resolveFileName(uri: string, requested: string | undefined): string {
    if (requested !== undefined && requested.trim() !== '') {
      return requested.trim();
    }
    let decoded = uri;
    try {
      decoded = decodeURIComponent(uri);
    } catch (_error) {
    }
    const queryIndex = decoded.indexOf('?');
    const clean = queryIndex < 0 ? decoded : decoded.substring(0, queryIndex);
    const segments = clean.split('/');
    const name = segments[segments.length - 1];
    return name === '' ? '未命名-RAW' : name;
  }

  private static ensureDirectory(context: common.Context): string {
    const directory = RawPreviewService.directory(context);
    if (!fileIo.accessSync(directory)) {
      fileIo.mkdirSync(directory);
    }
    if (RawPreviewService.initializedDirectories.indexOf(directory) < 0) {
      // 新进程没有任何可复用内存条目；清理上次崩溃留下的 PNG 与 .tmp.png。
      RawPreviewService.removeMatchingFiles(directory, 'raw-preview-');
      RawPreviewService.initializedDirectories.push(directory);
    }
    return directory;
  }

  private static directory(context: common.Context): string {
    return `${context.cacheDir}/${RAW_PREVIEW_DIRECTORY_NAME}`;
  }

  private static removeMatchingFiles(directory: string, prefix: string): number {
    if (!fileIo.accessSync(directory)) {
      return 0;
    }
    const names = fileIo.listFileSync(directory);
    let removed = 0;
    for (let index = 0; index < names.length; index += 1) {
      if (prefix !== '' && !names[index].startsWith(prefix)) {
        continue;
      }
      if (RawPreviewService.removeFileIfPresent(`${directory}/${names[index]}`)) {
        removed += 1;
      }
    }
    return removed;
  }

  private static removeFileIfPresent(path: string): boolean {
    if (path === '' || !fileIo.accessSync(path)) {
      return false;
    }
    try {
      fileIo.unlinkSync(path);
      return true;
    } catch (_error) {
      return false;
    }
  }
}
