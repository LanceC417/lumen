import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { OutputColorProfile } from '../models/ColorProfile';
import {
  HdrMergeMode,
  PanoramaProjection,
  StackIntent,
  TimelapseBadFramePolicy,
  TimelapseKeyframe,
  WorkflowAsset
} from '../models/LandscapeWorkflow';
import { LumenGhostButton, LumenPrimaryButton } from './LumenControls';
import { LumenIcon } from './LumenIcon';
import {
  LumenStandardRecipeNumberId,
  LumenStandardWorkflowRecipeControls,
  LumenWorkflowOutputColorControls
} from './LumenWorkflowRecipeControls';
import {
  LumenTimelapseGradeField,
  LumenTimelapseRecipeControls,
  LumenTimelapseRecipeNumberId
} from './LumenTimelapseRecipeControls';
import { LumenPanoramaCoordinateField, LumenPanoramaRecipeControls } from './LumenPanoramaRecipeControls';
import { LumenWorkflowAssetReviewRow } from './LumenWorkflowAssetReviewRow';

/** 工作流弹窗的只读展示快照。业务参数仍由页面持有并写入任务。 */
export interface LumenWorkflowRecipeViewModel {
  kind: string;
  summary: string;
  outputColorProfile: OutputColorProfile;
  hdrMergeMode: HdrMergeMode;
  hdrToneCompression: number;
  hdrDeghostStrength: number;
  focusSmoothing: number;
  starRadius: number;
  starStrength: number;
  transientSensitivity: number;
  stackIntent: StackIntent;
  stackOutlierRejection: number;
  stackMotionSmoothing: number;
  stackFrameExposureSeconds: number;
  stackObjectSensitivity: number;
  stackTrailGapRepairRadius: number;
  includedFrameCount: number;
  timelapseFps: number;
  timelapseDeflickerStrength: number;
  timelapseStabilizationStrength: number;
  timelapseLuminanceRoiPercent: number;
  timelapseBadFramePolicy: TimelapseBadFramePolicy;
  timelapseKeyframes: TimelapseKeyframe[];
  timelapseSelectedKeyframeIndex: number;
  timelapseNewKeyframePosition: number;
  timelapseOutputFormat: string;
  panoramaProjection: PanoramaProjection;
  panoramaCropToContent: boolean;
  panoramaHorizonDegrees: number;
  panoramaCurrentPairLabel: string;
  panoramaHasControlPoint: boolean;
  panoramaSelectedControlIndex: number;
  panoramaControlPointCount: number;
  panoramaReferenceImageUri: string;
  panoramaCurrentImageUri: string;
  panoramaReferenceMarkerX: number;
  panoramaReferenceMarkerY: number;
  panoramaCurrentMarkerX: number;
  panoramaCurrentMarkerY: number;
  panoramaReferenceLabel: string;
  panoramaCurrentLabel: string;
  panoramaReferenceX: number;
  panoramaReferenceY: number;
  panoramaCurrentX: number;
  panoramaCurrentY: number;
}

export interface LumenWorkflowReviewPresentation {
  asset: WorkflowAsset;
  previewUri: string;
  qualityLabel: string;
  milkyWayRoleLabel: string;
}

const EMPTY_RECIPE: LumenWorkflowRecipeViewModel = {
  kind: '', summary: '', outputColorProfile: 'sRGB', hdrMergeMode: 'natural-fusion',
  hdrToneCompression: 50, hdrDeghostStrength: 50, focusSmoothing: 35,
  starRadius: 2, starStrength: 45, transientSensitivity: 65,
  stackIntent: 'denoise', stackOutlierRejection: 60, stackMotionSmoothing: 100,
  stackFrameExposureSeconds: 1, stackObjectSensitivity: 70, stackTrailGapRepairRadius: 1,
  includedFrameCount: 0, timelapseFps: 25, timelapseDeflickerStrength: 80,
  timelapseStabilizationStrength: 100, timelapseLuminanceRoiPercent: 60,
  timelapseBadFramePolicy: 'exclude', timelapseKeyframes: [], timelapseSelectedKeyframeIndex: 0,
  timelapseNewKeyframePosition: 50, timelapseOutputFormat: 'mp4', panoramaProjection: 'auto',
  panoramaCropToContent: true, panoramaHorizonDegrees: 0, panoramaCurrentPairLabel: '',
  panoramaHasControlPoint: false, panoramaSelectedControlIndex: -1, panoramaControlPointCount: 0,
  panoramaReferenceImageUri: '', panoramaCurrentImageUri: '', panoramaReferenceMarkerX: 0,
  panoramaReferenceMarkerY: 0, panoramaCurrentMarkerX: 0, panoramaCurrentMarkerY: 0,
  panoramaReferenceLabel: '参考图', panoramaCurrentLabel: '当前图', panoramaReferenceX: 0,
  panoramaReferenceY: 0, panoramaCurrentX: 0, panoramaCurrentY: 0
};

/**
 * 专项工作流启动弹窗。组件维护配方折叠状态和素材列表布局；页面只提供视图模型、
 * 参数变更回调与最终确认动作，防止工作流表单继续膨胀主页面。
 */
@Component
export struct LumenWorkflowStartDialog {
  @Prop isDarkMode: boolean = true;
  @Prop modalWidth: number = 580;
  @Prop title: string = '';
  @Prop description: string = '';
  @Prop inputText: string = '';
  @Prop resultText: string = '';
  @Prop recipe: LumenWorkflowRecipeViewModel = EMPTY_RECIPE;
  @Prop showAssetReview: boolean = false;
  @Prop reviewItems: LumenWorkflowReviewPresentation[] = [];
  @Prop referenceAssetId: string = '';
  @Prop groupingSummary: string = '';
  @Prop canApplyRecommendedGroup: boolean = false;
  @Prop statusMessage: string = '';
  @Prop inFlight: boolean = false;
  @Prop primaryLabel: string = '开始处理';
  @Prop primaryEnabled: boolean = true;
  @State private recipeExpanded: boolean = true;
  onCancel: () => void = () => {};
  onConfirm: () => void = () => {};
  onApplyRecommendedGroup: () => void = () => {};
  onToggleAsset: (assetId: string) => void = () => {};
  onCycleMilkyWayRole: (assetId: string) => void = () => {};
  onChooseReference: (assetId: string) => void = () => {};
  onMoveAsset: (assetId: string, direction: number) => void = () => {};
  onStandardNumberChange: (id: LumenStandardRecipeNumberId, value: number) => void = () => {};
  onHdrModeChange: (mode: HdrMergeMode) => void = () => {};
  onStackIntentChange: (intent: StackIntent) => void = () => {};
  onTimelapseNumberChange: (id: LumenTimelapseRecipeNumberId, value: number) => void = () => {};
  onTimelapseBadFramePolicyChange: (policy: TimelapseBadFramePolicy) => void = () => {};
  onTimelapseKeyframeSelect: (index: number) => void = () => {};
  onTimelapseGradeChange: (field: LumenTimelapseGradeField, value: number) => void = () => {};
  onTimelapseKeyframeAdd: () => void = () => {};
  onTimelapseKeyframeRemove: () => void = () => {};
  onTimelapseOutputFormatChange: (format: string) => void = () => {};
  onPanoramaProjectionChange: (projection: PanoramaProjection) => void = () => {};
  onPanoramaCropChange: (enabled: boolean) => void = () => {};
  onPanoramaHorizonChange: (value: number) => void = () => {};
  onPanoramaPairMove: (direction: number) => void = () => {};
  onPanoramaControlPointAdd: () => void = () => {};
  onPanoramaControlPointSelect: (direction: number) => void = () => {};
  onPanoramaControlPointRemove: () => void = () => {};
  onPanoramaCoordinateChange: (field: LumenPanoramaCoordinateField, value: number) => void = () => {};
  onPanoramaPreviewTouch: (reference: boolean, event: TouchEvent) => void = () => {};
  onOutputColorProfileChange: (profile: OutputColorProfile) => void = () => {};

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }

  private includedCount(): number {
    let count = 0;
    for (let index = 0; index < this.reviewItems.length; index += 1) {
      if (this.reviewItems[index].asset.included) count += 1;
    }
    return count;
  }

  @Builder
  private infoRow(label: string, value: string) {
    Row({ space: LUMEN_METRICS.spaceSm }) {
      Text(label).width(72).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textTertiary).maxLines(1)
      Text(value).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textSecondary).maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
    }
    .width('100%').constraintSize({ minHeight: 30 }).alignItems(VerticalAlign.Center)
  }

  @Builder
  private recipeControls() {
    Column({ space: 12 }) {
      if (this.recipe.kind === 'timelapse') {
        LumenTimelapseRecipeControls({
          isDarkMode: this.isDarkMode, fps: this.recipe.timelapseFps,
          deflickerStrength: this.recipe.timelapseDeflickerStrength,
          stabilizationStrength: this.recipe.timelapseStabilizationStrength,
          luminanceRoiPercent: this.recipe.timelapseLuminanceRoiPercent,
          badFramePolicy: this.recipe.timelapseBadFramePolicy, keyframes: this.recipe.timelapseKeyframes,
          selectedKeyframeIndex: this.recipe.timelapseSelectedKeyframeIndex,
          newKeyframePosition: this.recipe.timelapseNewKeyframePosition,
          outputFormat: this.recipe.timelapseOutputFormat,
          onNumberChange: this.onTimelapseNumberChange,
          onBadFramePolicyChange: this.onTimelapseBadFramePolicyChange,
          onSelectKeyframe: this.onTimelapseKeyframeSelect,
          onGradeChange: this.onTimelapseGradeChange,
          onAddKeyframe: this.onTimelapseKeyframeAdd,
          onRemoveKeyframe: this.onTimelapseKeyframeRemove,
          onOutputFormatChange: this.onTimelapseOutputFormatChange
        })
      } else if (this.recipe.kind === 'panorama') {
        LumenPanoramaRecipeControls({
          isDarkMode: this.isDarkMode, projection: this.recipe.panoramaProjection,
          cropToContent: this.recipe.panoramaCropToContent, horizonDegrees: this.recipe.panoramaHorizonDegrees,
          currentPairLabel: this.recipe.panoramaCurrentPairLabel,
          hasControlPoint: this.recipe.panoramaHasControlPoint,
          selectedControlIndex: this.recipe.panoramaSelectedControlIndex,
          controlPointCount: this.recipe.panoramaControlPointCount,
          referenceImageUri: this.recipe.panoramaReferenceImageUri,
          currentImageUri: this.recipe.panoramaCurrentImageUri,
          referenceMarkerX: this.recipe.panoramaReferenceMarkerX,
          referenceMarkerY: this.recipe.panoramaReferenceMarkerY,
          currentMarkerX: this.recipe.panoramaCurrentMarkerX,
          currentMarkerY: this.recipe.panoramaCurrentMarkerY,
          referenceLabel: this.recipe.panoramaReferenceLabel,
          currentLabel: this.recipe.panoramaCurrentLabel,
          referenceX: this.recipe.panoramaReferenceX, referenceY: this.recipe.panoramaReferenceY,
          currentX: this.recipe.panoramaCurrentX, currentY: this.recipe.panoramaCurrentY,
          onProjectionChange: this.onPanoramaProjectionChange, onCropChange: this.onPanoramaCropChange,
          onHorizonChange: this.onPanoramaHorizonChange, onMovePair: this.onPanoramaPairMove,
          onAddControlPoint: this.onPanoramaControlPointAdd,
          onSelectControlPoint: this.onPanoramaControlPointSelect,
          onRemoveControlPoint: this.onPanoramaControlPointRemove,
          onCoordinateChange: this.onPanoramaCoordinateChange,
          onPreviewTouch: this.onPanoramaPreviewTouch
        })
      } else {
        LumenStandardWorkflowRecipeControls({
          isDarkMode: this.isDarkMode, kind: this.recipe.kind, hdrMergeMode: this.recipe.hdrMergeMode,
          hdrToneCompression: this.recipe.hdrToneCompression,
          hdrDeghostStrength: this.recipe.hdrDeghostStrength, focusSmoothing: this.recipe.focusSmoothing,
          starRadius: this.recipe.starRadius, starStrength: this.recipe.starStrength,
          transientSensitivity: this.recipe.transientSensitivity, stackIntent: this.recipe.stackIntent,
          stackOutlierRejection: this.recipe.stackOutlierRejection,
          stackMotionSmoothing: this.recipe.stackMotionSmoothing,
          stackFrameExposureSeconds: this.recipe.stackFrameExposureSeconds,
          stackObjectSensitivity: this.recipe.stackObjectSensitivity,
          stackTrailGapRepairRadius: this.recipe.stackTrailGapRepairRadius,
          includedFrameCount: this.recipe.includedFrameCount,
          onHdrModeChange: this.onHdrModeChange, onStackIntentChange: this.onStackIntentChange,
          onNumberChange: this.onStandardNumberChange
        })
      }
      LumenWorkflowOutputColorControls({
        isDarkMode: this.isDarkMode,
        profile: this.recipe.kind === 'timelapse' && this.recipe.timelapseOutputFormat === 'mp4'
          ? 'sRGB' : this.recipe.outputColorProfile,
        forceSrgb: this.recipe.kind === 'timelapse' && this.recipe.timelapseOutputFormat === 'mp4',
        onSelect: this.onOutputColorProfileChange
      })
    }
    .width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  private recipeSection() {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        Column({ space: 2 }) {
          Text('处理配方').fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
            .fontColor(this.tokens().textPrimary)
          Text(this.recipe.summary).fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.tokens().textTertiary).maxLines(1)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        LumenIcon({ name: this.recipeExpanded ? 'up' : 'down', iconSize: 18, color: this.tokens().icon })
      }
      .width('100%').padding({ left: 12, right: 12, top: 10, bottom: 10 })
      .borderRadius(LUMEN_METRICS.radiusSm).backgroundColor(this.tokens().panelMuted)
      .onClick(() => { this.recipeExpanded = !this.recipeExpanded; })
      if (this.recipeExpanded) this.recipeControls()
    }.width('100%')
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor(this.tokens().shadow)
        .onClick(() => { if (!this.inFlight) this.onCancel(); })
      Column() {
        Column({ space: 5 }) {
          Text(this.title).fontSize(LUMEN_METRICS.fontXl).fontWeight(FontWeight.Medium)
            .fontColor(this.tokens().textPrimary)
          Text(this.description).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textTertiary).maxLines(2)
        }
        .width('100%').alignItems(HorizontalAlign.Start)
        .padding({ left: 22, right: 22, top: 20, bottom: 16 })
        .border({ width: { bottom: 1 }, color: this.tokens().divider })

        Column({ space: 14 }) {
          this.infoRow('需要', this.inputText)
          this.infoRow('得到', this.resultText)
          this.recipeSection()
          if (this.showAssetReview) {
            Row() {
              Text(`素材检查 · ${this.includedCount()}/${this.reviewItems.length} 张参与`)
                .fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
                .fontColor(this.tokens().textPrimary)
              Blank()
              Text('轻触勾选 · 上下拖动排序').fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.tokens().textTertiary)
            }.width('100%')
            if (this.groupingSummary !== '') {
              Row({ space: 8 }) {
                Text(this.groupingSummary).layoutWeight(1).fontSize(LUMEN_METRICS.fontXs)
                  .fontColor(this.tokens().textSecondary).maxLines(2)
                if (this.canApplyRecommendedGroup) {
                  Button('采用建议组').height(32).padding({ left: 11, right: 11 })
                    .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().accentText)
                    .borderRadius(9).backgroundColor(this.tokens().accent)
                    .onClick(() => this.onApplyRecommendedGroup())
                }
              }
              .width('100%').padding({ left: 10, right: 10, top: 8, bottom: 8 })
              .borderRadius(LUMEN_METRICS.radiusSm).backgroundColor(this.tokens().panelMuted)
            }
            Scroll() {
              Column({ space: 6 }) {
                ForEach(this.reviewItems, (item: LumenWorkflowReviewPresentation) => {
                  LumenWorkflowAssetReviewRow({
                    isDarkMode: this.isDarkMode, asset: item.asset, previewUri: item.previewUri,
                    qualityLabel: item.qualityLabel, milkyWay: this.recipe.kind === 'milky-way-star-reduction',
                    milkyWayRoleLabel: item.milkyWayRoleLabel, referenceAssetId: this.referenceAssetId,
                    onToggleIncluded: this.onToggleAsset, onCycleMilkyWayRole: this.onCycleMilkyWayRole,
                    onChooseReference: this.onChooseReference, onMove: this.onMoveAsset
                  })
                }, (item: LumenWorkflowReviewPresentation): string => item.asset.assetId)
              }.width('100%')
            }.width('100%').height(260).scrollBar(BarState.Auto)
          }
          if (this.statusMessage !== '') {
            Text(this.statusMessage).fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.tokens().textTertiary).width('100%').maxLines(2)
          }
        }
        .width('100%').alignItems(HorizontalAlign.Start).padding(22)

        Row({ space: LUMEN_METRICS.spaceSm }) {
          Blank()
          LumenGhostButton({ isDarkMode: this.isDarkMode, label: '取消', action: this.onCancel })
          LumenPrimaryButton({ isDarkMode: this.isDarkMode, label: this.primaryLabel,
            isEnabled: this.primaryEnabled, action: this.onConfirm })
        }
        .width('100%').padding({ left: 22, right: 22, top: 14, bottom: 14 })
        .border({ width: { top: 1 }, color: this.tokens().divider })
      }
      .width(this.modalWidth).borderRadius(14).backgroundColor(this.tokens().panelElevated)
      .border({ width: 1, color: this.tokens().border }).clip(true)
    }.width('100%').height('100%')
  }
}
