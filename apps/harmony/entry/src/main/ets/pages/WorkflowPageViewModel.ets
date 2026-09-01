import { LumenPanoramaCoordinateField } from '../components/LumenPanoramaRecipeControls';
import { LumenStandardRecipeNumberId } from '../components/LumenWorkflowRecipeControls';
import {
  LumenTimelapseGradeField,
  LumenTimelapseRecipeNumberId
} from '../components/LumenTimelapseRecipeControls';
import {
  LumenWorkflowRecipeViewModel,
  LumenWorkflowReviewPresentation
} from '../components/LumenWorkflowStartDialog';
import {
  LandscapeWorkflowKind,
  MilkyWayTransientDecision,
  PanoramaControlPoint,
  StackIntent,
  StackMotionObjectDecision,
  TimelapseBadFrameDecision,
  WorkflowAsset,
  WorkflowParameters
} from '../models/LandscapeWorkflow';
import { normalizeOutputColorProfile } from '../services/render/ColorProfileMath';
import {
  addPanoramaRecipeControlPoint,
  movePanoramaRecipePairCursor,
  panoramaRecipeAssetName,
  panoramaRecipeAssetUri,
  panoramaRecipeCoordinate,
  panoramaRecipeMarkerPosition,
  panoramaRecipePairIds,
  panoramaRecipePairLabel,
  removePanoramaRecipeControlPoint,
  selectedPanoramaRecipeControlPoint,
  selectPanoramaRecipeControlPoint,
  updatePanoramaRecipeControlPoint
} from '../services/workflow/PanoramaRecipeMath';
import {
  WorkflowReviewController,
  WorkflowReviewMutation
} from '../services/workflow/WorkflowReviewController';
import {
  workflowMilkyWayRoleLabel,
  workflowReviewCanStart,
  workflowReviewIncludedIds,
  workflowReviewQualityLabel as qualityLabel,
  workflowReviewRecommendedGroupSize
} from '../services/workflow/WorkflowReviewMath';
import { workflowRecipeSummary } from '../services/workflow/WorkflowPresentationMath';
import { WorkflowCatalogService } from '../services/workflow/WorkflowCatalogService';
import {
  copyTimelapseKeyframes,
  normalizeTimelapseKeyframes
} from '../services/workflow/TimelapseKeyframeMath';
import {
  TimelapseRecipeController,
  TimelapseRecipeState
} from '../services/workflow/TimelapseRecipeController';
import { WORKFLOW_CARDS, WorkflowCardDefinition } from './IndexPageContracts';
import { WorkflowPageState } from './IndexPageState';
import { EditorPageQuery } from './EditorPageQuery';

/**
 * 工作流配方与素材审阅 ViewModel。
 *
 * 该对象只操作可观察的 WorkflowPageState，并复用纯规则控制器；它不领取任务、
 * 不访问文件选择器，也不交付结果。页面因此只保留跨域 I/O 与生命周期编排。
 */
export class WorkflowPageViewModel {
  private state: WorkflowPageState;

  constructor(state: WorkflowPageState) {
    this.state = state;
  }

  loadWorkflowParameterState(kind: LandscapeWorkflowKind, parameters: WorkflowParameters): void {
    const defaults = WorkflowCatalogService.createDefaultParameters(kind);
    this.state.workflowOutputColorProfile = normalizeOutputColorProfile(parameters.outputColorProfile) ?? 'sRGB';
    this.state.workflowHdrMergeMode = parameters.hdrMergeMode ?? defaults.hdrMergeMode ?? 'natural-fusion';
    this.state.workflowHdrDeghostStrength = parameters.hdrDeghostStrength ?? defaults.hdrDeghostStrength ?? 50;
    this.state.workflowHdrToneCompression = parameters.hdrToneCompression ?? defaults.hdrToneCompression ?? 50;
    this.state.workflowFocusSmoothing = parameters.focusDepthSmoothing ?? defaults.focusDepthSmoothing ?? 35;
    this.state.workflowStarRadius = parameters.starReductionRadius ?? defaults.starReductionRadius ?? 2;
    this.state.workflowStarStrength = parameters.starReductionStrength ?? defaults.starReductionStrength ?? 45;
    this.state.workflowMilkyWayTransientSensitivity = parameters.milkyWayTransientSensitivity ??
      defaults.milkyWayTransientSensitivity ?? 65;
    this.state.workflowMilkyWayTransientDecisions = JSON.parse(JSON.stringify(
      parameters.milkyWayTransientDecisions ?? defaults.milkyWayTransientDecisions ?? []
    )) as MilkyWayTransientDecision[];
    this.state.workflowTimelapseFps = parameters.timelapseFramesPerSecond ?? defaults.timelapseFramesPerSecond ?? 25;
    this.state.workflowTimelapseOutputFormat = (parameters.timelapseOutputFormat ?? defaults.timelapseOutputFormat) ===
      'image-sequence' ? 'image-sequence' : 'mp4';
    if (kind === 'timelapse' && this.state.workflowTimelapseOutputFormat === 'mp4') {
      this.state.workflowOutputColorProfile = 'sRGB';
    }
    this.state.workflowTimelapseDeflickerStrength = parameters.timelapseDeflickerStrength ??
      defaults.timelapseDeflickerStrength ?? 80;
    this.state.workflowTimelapseEndExposureEv = parameters.timelapseEndExposureEv ?? defaults.timelapseEndExposureEv ?? 0;
    this.state.workflowTimelapseKeyframes = normalizeTimelapseKeyframes(
      parameters.timelapseKeyframes,
      this.state.workflowTimelapseEndExposureEv
    );
    this.state.workflowTimelapseSelectedKeyframeIndex = 0;
    this.state.workflowTimelapseStabilizationStrength = parameters.timelapseStabilizationStrength ??
      defaults.timelapseStabilizationStrength ?? 100;
    this.state.workflowTimelapseLuminanceRoiPercent = parameters.timelapseLuminanceRoiPercent ??
      defaults.timelapseLuminanceRoiPercent ?? 60;
    this.state.workflowTimelapseBadFramePolicy = parameters.timelapseBadFramePolicy === 'keep' ? 'keep' : 'exclude';
    this.state.workflowTimelapseBadFrameDecisions = JSON.parse(JSON.stringify(
      parameters.timelapseBadFrameDecisions ?? defaults.timelapseBadFrameDecisions ?? []
    )) as TimelapseBadFrameDecision[];
    this.state.workflowStackIntent = parameters.stackIntent ?? defaults.stackIntent ?? 'denoise';
    this.state.workflowStackMethod = parameters.stackBlendMethod ?? defaults.stackBlendMethod ?? 'average';
    this.state.workflowStackOutlierRejection = parameters.stackOutlierRejection ?? defaults.stackOutlierRejection ?? 60;
    this.state.workflowStackMotionSmoothing = parameters.stackMotionSmoothing ?? defaults.stackMotionSmoothing ?? 100;
    this.state.workflowStackFrameExposureSeconds = parameters.stackFrameExposureSeconds ??
      defaults.stackFrameExposureSeconds ?? 1;
    this.state.workflowStackObjectSensitivity = parameters.stackObjectSensitivity ?? defaults.stackObjectSensitivity ?? 70;
    this.state.workflowStackMotionObjectDecisions = JSON.parse(JSON.stringify(
      parameters.stackMotionObjectDecisions ?? defaults.stackMotionObjectDecisions ?? []
    )) as StackMotionObjectDecision[];
    this.state.workflowStackTrailGapRepairRadius = parameters.stackTrailGapRepairRadius ??
      defaults.stackTrailGapRepairRadius ?? 1;
    this.state.workflowPanoramaProjection = parameters.panoramaProjection ?? defaults.panoramaProjection ?? 'auto';
    this.state.workflowPanoramaCropToContent = parameters.panoramaCropToContent ??
      defaults.panoramaCropToContent ?? true;
    this.state.workflowPanoramaHorizonDegrees = parameters.panoramaHorizonDegrees ??
      defaults.panoramaHorizonDegrees ?? 0;
    this.state.workflowPanoramaControlPoints = JSON.parse(JSON.stringify(
      parameters.panoramaControlPoints ?? defaults.panoramaControlPoints ?? []
    )) as PanoramaControlPoint[];
    this.state.workflowPanoramaPairCursor = 0;
    this.state.workflowPanoramaSelectedControlIndex = this.state.workflowPanoramaControlPoints.length - 1;
  }

  getSelectedWorkflowCard(): WorkflowCardDefinition | undefined {
    const matched = WORKFLOW_CARDS.filter((item: WorkflowCardDefinition) => item.kind === this.state.selectedWorkflowKind);
    return matched.length === 0 ? undefined : matched[0];
  }

  selectWorkflowStackIntent(intent: StackIntent): void {
    this.state.workflowStackIntent = intent;
    if (intent === 'remove-people') {
      this.state.workflowStackMethod = 'median';
    } else if (intent === 'light-trails') {
      this.state.workflowStackMethod = 'maximum';
    } else {
      // 降噪与长曝光都用线性平均，但任务语义单独持久化，方便按原配方重算和继续精修。
      this.state.workflowStackMethod = 'average';
    }
  }

  panoramaCurrentPairIds(): string[] {
    return panoramaRecipePairIds(this.workflowReviewIncludedIds(), this.state.workflowPanoramaPairCursor);
  }

  panoramaCurrentPairLabel(): string {
    return panoramaRecipePairLabel(
      this.state.workflowReviewAssets,
      this.workflowReviewIncludedIds(),
      this.state.workflowPanoramaPairCursor
    );
  }

  movePanoramaPairCursor(direction: number): void {
    this.state.workflowPanoramaPairCursor = movePanoramaRecipePairCursor(
      this.workflowReviewIncludedIds().length,
      this.state.workflowPanoramaPairCursor,
      direction
    );
  }

  addPanoramaControlPoint(): void {
    const ids = this.panoramaCurrentPairIds();
    const next = addPanoramaRecipeControlPoint(
      this.state.workflowPanoramaControlPoints,
      ids,
      `panorama-control-${Date.now()}-${this.state.workflowPanoramaControlPoints.length}`
    );
    if (next === undefined) {
      this.state.workflowStatusMessage = '至少保留两张素材后才能添加控制点';
      return;
    }
    this.state.workflowPanoramaControlPoints = next.points;
    this.state.workflowPanoramaSelectedControlIndex = next.selectedIndex;
    this.state.workflowStatusMessage = '已添加控制点；直接在两张预览中点击同一处细节';
  }

  selectedPanoramaControlPoint(): PanoramaControlPoint | undefined {
    return selectedPanoramaRecipeControlPoint(
      this.state.workflowPanoramaControlPoints,
      this.state.workflowPanoramaSelectedControlIndex
    );
  }

  selectPanoramaControlPoint(direction: number): void {
    this.state.workflowPanoramaSelectedControlIndex = selectPanoramaRecipeControlPoint(
      this.state.workflowPanoramaControlPoints.length,
      this.state.workflowPanoramaSelectedControlIndex,
      direction
    );
  }

  updatePanoramaControlPoint(field: LumenPanoramaCoordinateField, percent: number): void {
    this.state.workflowPanoramaControlPoints = updatePanoramaRecipeControlPoint(
      this.state.workflowPanoramaControlPoints,
      this.state.workflowPanoramaSelectedControlIndex,
      field,
      percent / 100
    );
  }

  panoramaControlAssetUri(reference: boolean): string {
    return panoramaRecipeAssetUri(this.state.workflowReviewAssets, this.selectedPanoramaControlPoint(), reference);
  }

  updatePanoramaControlPointFromTouch(reference: boolean, event: TouchEvent): void {
    if (event.type !== TouchType.Up || this.selectedPanoramaControlPoint() === undefined) return;
    const touches = event.changedTouches.length > 0 ? event.changedTouches : event.touches;
    if (touches.length === 0) return;
    const x = Math.max(0, Math.min(1, touches[0].x / 220));
    const y = Math.max(0, Math.min(1, touches[0].y / 140));
    this.updatePanoramaControlPoint(reference ? 'referenceX' : 'currentX', x * 100);
    this.updatePanoramaControlPoint(reference ? 'referenceY' : 'currentY', y * 100);
    this.state.workflowStatusMessage = reference ? '已设置参考图控制点' : '已设置当前图控制点';
  }

  panoramaControlMarkerX(reference: boolean): number {
    const point = this.selectedPanoramaControlPoint();
    if (point === undefined) return 0;
    return panoramaRecipeMarkerPosition(reference ? point.referenceX : point.currentX, 220, 12);
  }

  panoramaControlMarkerY(reference: boolean): number {
    const point = this.selectedPanoramaControlPoint();
    if (point === undefined) return 0;
    return panoramaRecipeMarkerPosition(reference ? point.referenceY : point.currentY, 140, 12);
  }

  selectedPanoramaCoordinate(field: LumenPanoramaCoordinateField): number {
    return panoramaRecipeCoordinate(this.selectedPanoramaControlPoint(), field);
  }

  selectedPanoramaAssetName(reference: boolean): string {
    const point = this.selectedPanoramaControlPoint();
    if (point === undefined) return reference ? '参考图' : '当前图';
    return panoramaRecipeAssetName(
      this.state.workflowReviewAssets,
      reference ? point.referenceAssetId : point.currentAssetId
    );
  }

  removeSelectedPanoramaControlPoint(): void {
    const next = removePanoramaRecipeControlPoint(
      this.state.workflowPanoramaControlPoints,
      this.state.workflowPanoramaSelectedControlIndex
    );
    this.state.workflowPanoramaControlPoints = next.points;
    this.state.workflowPanoramaSelectedControlIndex = next.selectedIndex;
  }

  buildWorkflowParameters(kind: LandscapeWorkflowKind): WorkflowParameters {
    const parameters = WorkflowCatalogService.createDefaultParameters(kind);
    parameters.outputColorProfile = this.state.workflowOutputColorProfile;
    if (kind === 'hdr') {
      parameters.hdrMergeMode = this.state.workflowHdrMergeMode;
      parameters.hdrDeghostStrength = this.state.workflowHdrDeghostStrength;
      parameters.hdrToneCompression = this.state.workflowHdrToneCompression;
    } else if (kind === 'focus-stack') {
      parameters.focusDepthSmoothing = this.state.workflowFocusSmoothing;
    } else if (kind === 'stack') {
      parameters.stackBlendMethod = this.state.workflowStackMethod;
      parameters.stackIntent = this.state.workflowStackIntent;
      parameters.stackOutlierRejection = this.state.workflowStackOutlierRejection;
      parameters.stackMotionSmoothing = this.state.workflowStackMotionSmoothing;
      parameters.stackFrameExposureSeconds = this.state.workflowStackFrameExposureSeconds;
      parameters.stackObjectSensitivity = this.state.workflowStackObjectSensitivity;
      parameters.stackMotionObjectDecisions = JSON.parse(JSON.stringify(
        this.state.workflowStackMotionObjectDecisions
      )) as StackMotionObjectDecision[];
      parameters.stackTrailGapRepairRadius = this.state.workflowStackTrailGapRepairRadius;
    } else if (kind === 'panorama') {
      parameters.panoramaProjection = this.state.workflowPanoramaProjection;
      parameters.panoramaCropToContent = this.state.workflowPanoramaCropToContent;
      parameters.panoramaHorizonDegrees = this.state.workflowPanoramaHorizonDegrees;
      const includedIds = this.workflowReviewIncludedIds();
      parameters.panoramaControlPoints = JSON.parse(JSON.stringify(includedIds.length === 0
        ? this.state.workflowPanoramaControlPoints
        : this.state.workflowPanoramaControlPoints.filter((point: PanoramaControlPoint): boolean =>
          includedIds.indexOf(point.referenceAssetId) >= 0 && includedIds.indexOf(point.currentAssetId) >= 0)
      )) as PanoramaControlPoint[];
    } else if (kind === 'milky-way-star-reduction') {
      parameters.starReductionRadius = this.state.workflowStarRadius;
      parameters.starReductionStrength = this.state.workflowStarStrength;
      parameters.milkyWayTransientSensitivity = this.state.workflowMilkyWayTransientSensitivity;
      parameters.milkyWayTransientDecisions = JSON.parse(JSON.stringify(
        this.state.workflowMilkyWayTransientDecisions
      )) as MilkyWayTransientDecision[];
    } else if (kind === 'timelapse') {
      parameters.timelapseFramesPerSecond = this.state.workflowTimelapseFps;
      parameters.timelapseOutputFormat = this.state.workflowTimelapseOutputFormat === 'image-sequence'
        ? 'image-sequence' : 'mp4';
      parameters.timelapseDeflickerStrength = this.state.workflowTimelapseDeflickerStrength;
      parameters.timelapseEndExposureEv = this.state.workflowTimelapseEndExposureEv;
      parameters.timelapseKeyframes = copyTimelapseKeyframes(this.state.workflowTimelapseKeyframes);
      parameters.timelapseStabilizationStrength = this.state.workflowTimelapseStabilizationStrength;
      parameters.timelapseLuminanceRoiPercent = this.state.workflowTimelapseLuminanceRoiPercent;
      parameters.timelapseBadFramePolicy = this.state.workflowTimelapseBadFramePolicy;
      parameters.timelapseBadFrameDecisions = JSON.parse(JSON.stringify(
        this.state.workflowTimelapseBadFrameDecisions
      )) as TimelapseBadFrameDecision[];
    }
    return parameters;
  }

  applyTimelapseRecipeState(state: TimelapseRecipeState): void {
    this.state.workflowTimelapseKeyframes = state.keyframes;
    this.state.workflowTimelapseSelectedKeyframeIndex = state.selectedIndex;
    this.state.workflowTimelapseEndExposureEv = state.endExposureEv;
  }

  applyStandardRecipeNumber(id: LumenStandardRecipeNumberId, value: number): void {
    if (id === 'hdr-tone') this.state.workflowHdrToneCompression = value;
    else if (id === 'hdr-deghost') this.state.workflowHdrDeghostStrength = value;
    else if (id === 'focus-smoothing') this.state.workflowFocusSmoothing = value;
    else if (id === 'star-radius') this.state.workflowStarRadius = Math.round(value * 10) / 10;
    else if (id === 'star-strength') this.state.workflowStarStrength = value;
    else if (id === 'transient-sensitivity') this.state.workflowMilkyWayTransientSensitivity = Math.round(value);
    else if (id === 'stack-outlier') this.state.workflowStackOutlierRejection = value;
    else if (id === 'stack-motion-smoothing') this.state.workflowStackMotionSmoothing = value;
    else if (id === 'stack-frame-exposure') this.state.workflowStackFrameExposureSeconds = value;
    else if (id === 'stack-object-sensitivity') this.state.workflowStackObjectSensitivity = value;
    else if (id === 'stack-gap-repair') this.state.workflowStackTrailGapRepairRadius = value;
  }

  applyTimelapseRecipeNumber(id: LumenTimelapseRecipeNumberId, value: number): void {
    if (id === 'fps') this.state.workflowTimelapseFps = value;
    else if (id === 'deflicker') this.state.workflowTimelapseDeflickerStrength = value;
    else if (id === 'stabilization') this.state.workflowTimelapseStabilizationStrength = value;
    else if (id === 'roi') this.state.workflowTimelapseLuminanceRoiPercent = value;
    else if (id === 'new-position') this.state.workflowTimelapseNewKeyframePosition = value;
  }

  applyTimelapseGrade(field: LumenTimelapseGradeField, value: number): void {
    this.applyTimelapseRecipeState(TimelapseRecipeController.update(
      this.state.workflowTimelapseKeyframes,
      this.state.workflowTimelapseSelectedKeyframeIndex,
      this.state.workflowTimelapseEndExposureEv,
      field,
      value
    ));
  }

  /** 配方组件只读取该展示快照，不直接接触任务仓储或页面生命周期。 */
  recipePresentation(): LumenWorkflowRecipeViewModel {
    return {
      kind: this.state.selectedWorkflowKind,
      summary: workflowRecipeSummary({
        kind: this.state.selectedWorkflowKind,
        hdrMergeMode: this.state.workflowHdrMergeMode,
        hdrDeghostStrength: this.state.workflowHdrDeghostStrength,
        focusSmoothing: this.state.workflowFocusSmoothing,
        stackIntent: this.state.workflowStackIntent,
        panoramaProjection: this.state.workflowPanoramaProjection,
        panoramaCropToContent: this.state.workflowPanoramaCropToContent,
        panoramaHorizonDegrees: this.state.workflowPanoramaHorizonDegrees,
        panoramaControlPointCount: this.state.workflowPanoramaControlPoints.length,
        starRadius: this.state.workflowStarRadius,
        starStrength: this.state.workflowStarStrength,
        timelapseFps: this.state.workflowTimelapseFps,
        timelapseOutputFormat: this.state.workflowTimelapseOutputFormat
      }),
      outputColorProfile: this.state.workflowOutputColorProfile,
      hdrMergeMode: this.state.workflowHdrMergeMode,
      hdrToneCompression: this.state.workflowHdrToneCompression,
      hdrDeghostStrength: this.state.workflowHdrDeghostStrength,
      focusSmoothing: this.state.workflowFocusSmoothing,
      starRadius: this.state.workflowStarRadius,
      starStrength: this.state.workflowStarStrength,
      transientSensitivity: this.state.workflowMilkyWayTransientSensitivity,
      stackIntent: this.state.workflowStackIntent,
      stackOutlierRejection: this.state.workflowStackOutlierRejection,
      stackMotionSmoothing: this.state.workflowStackMotionSmoothing,
      stackFrameExposureSeconds: this.state.workflowStackFrameExposureSeconds,
      stackObjectSensitivity: this.state.workflowStackObjectSensitivity,
      stackTrailGapRepairRadius: this.state.workflowStackTrailGapRepairRadius,
      includedFrameCount: this.workflowReviewIncludedIds().length,
      timelapseFps: this.state.workflowTimelapseFps,
      timelapseDeflickerStrength: this.state.workflowTimelapseDeflickerStrength,
      timelapseStabilizationStrength: this.state.workflowTimelapseStabilizationStrength,
      timelapseLuminanceRoiPercent: this.state.workflowTimelapseLuminanceRoiPercent,
      timelapseBadFramePolicy: this.state.workflowTimelapseBadFramePolicy,
      timelapseKeyframes: this.state.workflowTimelapseKeyframes,
      timelapseSelectedKeyframeIndex: this.state.workflowTimelapseSelectedKeyframeIndex,
      timelapseNewKeyframePosition: this.state.workflowTimelapseNewKeyframePosition,
      timelapseOutputFormat: this.state.workflowTimelapseOutputFormat,
      panoramaProjection: this.state.workflowPanoramaProjection,
      panoramaCropToContent: this.state.workflowPanoramaCropToContent,
      panoramaHorizonDegrees: this.state.workflowPanoramaHorizonDegrees,
      panoramaCurrentPairLabel: this.panoramaCurrentPairLabel(),
      panoramaHasControlPoint: this.selectedPanoramaControlPoint() !== undefined,
      panoramaSelectedControlIndex: this.state.workflowPanoramaSelectedControlIndex,
      panoramaControlPointCount: this.state.workflowPanoramaControlPoints.length,
      panoramaReferenceImageUri: EditorPageQuery.displayImageUri(this.panoramaControlAssetUri(true)),
      panoramaCurrentImageUri: EditorPageQuery.displayImageUri(this.panoramaControlAssetUri(false)),
      panoramaReferenceMarkerX: this.panoramaControlMarkerX(true),
      panoramaReferenceMarkerY: this.panoramaControlMarkerY(true),
      panoramaCurrentMarkerX: this.panoramaControlMarkerX(false),
      panoramaCurrentMarkerY: this.panoramaControlMarkerY(false),
      panoramaReferenceLabel: this.selectedPanoramaAssetName(true),
      panoramaCurrentLabel: this.selectedPanoramaAssetName(false),
      panoramaReferenceX: this.selectedPanoramaCoordinate('referenceX'),
      panoramaReferenceY: this.selectedPanoramaCoordinate('referenceY'),
      panoramaCurrentX: this.selectedPanoramaCoordinate('currentX'),
      panoramaCurrentY: this.selectedPanoramaCoordinate('currentY')
    };
  }

  reviewPresentations(): LumenWorkflowReviewPresentation[] {
    const result: LumenWorkflowReviewPresentation[] = [];
    for (let index = 0; index < this.state.workflowReviewAssets.length; index += 1) {
      const asset = this.state.workflowReviewAssets[index];
      result.push({
        asset,
        previewUri: asset.state === 'available' && asset.localUri.trim() !== ''
          ? EditorPageQuery.displayImageUri(asset.localUri) : '',
        qualityLabel: this.workflowReviewQualityLabel(asset),
        milkyWayRoleLabel: workflowMilkyWayRoleLabel(asset.milkyWayRole)
      });
    }
    return result;
  }

  dialogPrimaryEnabled(): boolean {
    return !this.state.workflowInFlight && (
      this.state.workflowRecomputeSourceTaskId !== '' ||
      (this.state.workflowRecomputeSourceLayerId !== '' && this.workflowReviewCanStart()) ||
      (this.state.workflowRecomputeSourceTaskId === '' && this.state.workflowRecomputeSourceLayerId === '' &&
        (this.state.workflowPendingAssetSetId === '' || this.workflowReviewCanStart()))
    );
  }

  addTimelapseKeyframe(): void {
    this.applyTimelapseRecipeState(TimelapseRecipeController.add(
      this.state.workflowTimelapseKeyframes,
      this.state.workflowTimelapseSelectedKeyframeIndex,
      this.state.workflowTimelapseEndExposureEv,
      this.state.workflowTimelapseNewKeyframePosition
    ));
  }

  removeTimelapseKeyframe(index: number): void {
    this.applyTimelapseRecipeState(TimelapseRecipeController.remove(
      this.state.workflowTimelapseKeyframes,
      index,
      this.state.workflowTimelapseEndExposureEv
    ));
  }

  workflowReviewIncludedIds(): string[] {
    return workflowReviewIncludedIds(this.state.workflowReviewAssets);
  }

  workflowReviewCanApplyRecommendedGroup(): boolean {
    if (this.state.workflowReviewRecommendedGroupId === '' || this.state.selectedWorkflowKind === '') {
      return false;
    }
    try {
      const contract = WorkflowCatalogService.getContract(this.state.selectedWorkflowKind as LandscapeWorkflowKind);
      const count = workflowReviewRecommendedGroupSize(
        this.state.workflowReviewAssets, this.state.workflowReviewRecommendedGroupId);
      return count >= contract.minimumAssetCount && count <= contract.maximumAssetCount;
    } catch (_error) {
      return false;
    }
  }

  applyWorkflowRecommendedGroup(): void {
    if (!this.workflowReviewCanApplyRecommendedGroup()) {
      this.state.workflowStatusMessage = '建议组素材数量不足，请保留当前手动选择';
      return;
    }
    this.applyWorkflowReviewMutation(WorkflowReviewController.applyRecommendedGroup(
      this.state.workflowReviewAssets,
      this.state.workflowReviewRecommendedGroupId
    ));
  }

  workflowReviewQualityLabel(asset: WorkflowAsset): string {
    return qualityLabel(asset);
  }

  toggleWorkflowReviewAsset(assetId: string): void {
    this.applyWorkflowReviewMutation(WorkflowReviewController.toggleAsset(
      this.state.workflowReviewAssets,
      assetId,
      this.state.workflowReviewReferenceAssetId
    ));
  }

  setWorkflowReviewRating(assetId: string, rating: number): void {
    this.applyWorkflowReviewMutation(WorkflowReviewController.setRating(
      this.state.workflowReviewAssets,
      assetId,
      rating,
      this.state.workflowReviewReferenceAssetId
    ));
  }

  chooseWorkflowReference(assetId: string): void {
    this.applyWorkflowReviewMutation(WorkflowReviewController.chooseReference(
      this.state.workflowReviewAssets,
      assetId,
      this.state.selectedWorkflowKind === 'milky-way-star-reduction',
      this.state.workflowReviewReferenceAssetId
    ));
  }

  cycleWorkflowMilkyWayRole(assetId: string): void {
    this.applyWorkflowReviewMutation(WorkflowReviewController.cycleMilkyWayRole(
      this.state.workflowReviewAssets,
      assetId,
      this.state.workflowReviewReferenceAssetId
    ));
  }

  moveWorkflowReviewAsset(assetId: string, direction: number): void {
    this.applyWorkflowReviewMutation(WorkflowReviewController.moveAsset(
      this.state.workflowReviewAssets,
      assetId,
      direction,
      this.state.workflowReviewReferenceAssetId
    ));
  }

  applyWorkflowReviewMutation(mutation: WorkflowReviewMutation): void {
    this.state.workflowReviewAssets = mutation.assets;
    this.state.workflowReviewReferenceAssetId = mutation.referenceAssetId;
    if (mutation.message !== '') this.state.workflowStatusMessage = mutation.message;
  }

  workflowReviewCanStart(): boolean {
    if ((this.state.workflowPendingAssetSetId === '' && this.state.workflowRevisionAssetSetId === '') ||
      this.state.workflowReviewReferenceAssetId === '') {
      return false;
    }
    try {
      const contract = WorkflowCatalogService.getContract(this.state.selectedWorkflowKind as LandscapeWorkflowKind);
      return workflowReviewCanStart(
        this.state.workflowReviewAssets,
        this.state.workflowReviewReferenceAssetId,
        contract.minimumAssetCount,
        contract.maximumAssetCount,
        this.state.selectedWorkflowKind === 'milky-way-star-reduction'
      );
    } catch (_error) {
      return false;
    }
  }
}
