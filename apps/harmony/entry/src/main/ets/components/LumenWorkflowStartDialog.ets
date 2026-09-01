import { lumenText } from '../constants/LumenI18n';
import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { OutputColorProfile } from '../models/ColorProfile';
import {
  HdrMergeMode,
  PanoramaProjection,
  StackIntent,
  TimelapseBadFramePolicy,
  TimelapseKeyframe,
  WorkflowAsset,
  WorkflowDiagnostic
} from '../models/LandscapeWorkflow';
import {
  workflowWorkbenchPreviewIndex,
  workflowWorkbenchReviewSummary,
  WorkflowWorkbenchReviewSummary
} from '../models/WorkflowWorkbenchPresentation';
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
import { LumenWorkflowStageBar } from './LumenWorkflowStageBar';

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
 * 专项工作流选材与复核工作台。组件维护配方折叠、预览选择和窄屏分区；页面只提供视图模型、
 * 参数变更回调与最终确认动作，防止工作流表单继续膨胀主页面。
 */
@Component
export struct LumenWorkflowStartDialog {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop modalWidth: number = 580;
  @Prop modalHeight: number = 740;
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
  @Prop canReselect: boolean = false;
  @State private recipeExpanded: boolean = false;
  @State private selectedPreviewAssetId: string = '';
  @State private failedPreviewUri: string = '';
  @State private compactSection: string = 'preview';
  onCancel: () => void = () => {};
  onConfirm: () => void = () => {};
  onReselect: () => void = () => {};
  onApplyRecommendedGroup: () => void = () => {};
  onToggleAsset: (assetId: string) => void = () => {};
  onSetRating: (assetId: string, rating: number) => void = () => {};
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

  private reviewSummary(): WorkflowWorkbenchReviewSummary {
    return workflowWorkbenchReviewSummary(this.reviewItems.map((item: LumenWorkflowReviewPresentation) => item.asset));
  }

  private previewItem(): LumenWorkflowReviewPresentation | undefined {
    const index = workflowWorkbenchPreviewIndex(
      this.reviewItems.map((item: LumenWorkflowReviewPresentation) => item.asset),
      this.selectedPreviewAssetId, this.referenceAssetId
    );
    return index < 0 ? undefined : this.reviewItems[index];
  }

  private previewAssetId(): string { return this.previewItem()?.asset.assetId ?? ''; }

  private previewDiagnostics(): WorkflowDiagnostic[] { return this.previewItem()?.asset.diagnostics ?? []; }

  private referenceName(): string {
    for (let index = 0; index < this.reviewItems.length; index += 1) {
      if (this.reviewItems[index].asset.assetId === this.referenceAssetId) return this.reviewItems[index].asset.displayName;
    }
    return '尚未选择';
  }

  private selectPreview(assetId: string): void {
    this.selectedPreviewAssetId = assetId;
    if (this.modalWidth < 1040) this.compactSection = 'preview';
  }

  @Builder
  private infoRow(label: string, value: string) {
    Row({ space: LUMEN_METRICS.spaceSm }) {
      Text(lumenText(label, this.language)).width(72).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textTertiary).maxLines(1)
      Text(label === '参考帧' ? value : lumenText(value, this.language))
        .fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textSecondary).maxLines(3)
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
    .width('100%').alignItems(HorizontalAlign.Start).enabled(!this.inFlight)
  }

  @Builder
  private recipeSection() {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        Column({ space: 2 }) {
          Text(lumenText('处理配方', this.language)).fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
            .fontColor(this.tokens().textPrimary)
          Text(lumenText(this.recipe.summary, this.language)).fontSize(LUMEN_METRICS.fontXs)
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

  @Builder
  private assetPane() {
    Column({ space: 10 }) {
      Column({ space: 4 }) {
        Text(lumenText(this.showAssetReview ? `素材组 · ${this.includedCount()} / ${this.reviewItems.length} 张` : '素材组', this.language))
          .fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium).fontColor(this.tokens().textPrimary)
        Text(lumenText('点击缩略图预览 · 箭头调整顺序', this.language)).fontSize(10).fontColor(this.tokens().textTertiary)
      }.width('100%').alignItems(HorizontalAlign.Start).padding({ left: 4, right: 4, top: 4, bottom: 4 })
      if (this.reviewItems.length > 0) {
        Scroll() {
          Column({ space: 8 }) {
            ForEach(this.reviewItems, (item: LumenWorkflowReviewPresentation) => {
              LumenWorkflowAssetReviewRow({
                isDarkMode: this.isDarkMode, asset: item.asset, previewUri: item.previewUri,
                qualityLabel: item.qualityLabel, milkyWay: this.recipe.kind === 'milky-way-star-reduction',
                milkyWayRoleLabel: item.milkyWayRoleLabel, referenceAssetId: this.referenceAssetId,
                selected: this.previewAssetId() === item.asset.assetId,
                busy: this.inFlight,
                onPreview: (assetId: string): void => this.selectPreview(assetId),
                onToggleIncluded: this.onToggleAsset, onCycleMilkyWayRole: this.onCycleMilkyWayRole,
                onSetRating: this.onSetRating,
                onChooseReference: this.onChooseReference, onMove: this.onMoveAsset
              })
            }, (item: LumenWorkflowReviewPresentation): string => item.asset.assetId)
          }.width('100%')
        }.width('100%').layoutWeight(1).scrollBar(BarState.Auto)
      } else {
        Text(lumenText('选中的照片会托管到本机素材组；原文件保持不变。', this.language))
          .width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).lineHeight(19)
          .padding(12).borderRadius(10).backgroundColor(this.tokens().panelMuted)
        Blank()
      }
    }.width('100%').height('100%').padding(12).alignItems(HorizontalAlign.Start)
      .backgroundColor(this.tokens().sideBar)
  }

  @Builder
  private previewImage(uri: string) {
    Image(uri).width('100%').height('100%').objectFit(ImageFit.Contain)
      .onError(() => { this.failedPreviewUri = uri; })
      .onComplete(() => { if (this.failedPreviewUri === uri) this.failedPreviewUri = ''; })
    if (this.failedPreviewUri === uri) {
      Text(lumenText('这张素材的预览无法载入，请查看检查信息或选择其他素材。', this.language))
        .fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textSecondary).padding(18)
        .backgroundColor(this.tokens().panelMuted).borderRadius(10)
    }
  }

  @Builder
  private previewPane() {
    Column({ space: 12 }) {
      if (this.previewItem() !== undefined) {
        Row({ space: 8 }) {
          Text(this.previewItem()?.asset.displayName ?? '').fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.tokens().textSecondary).layoutWeight(1).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(lumenText(this.previewAssetId() === this.referenceAssetId ? '参考帧' :
            this.previewItem()?.asset.included ? '参与合成' : '已排除', this.language))
            .fontSize(10).fontColor(this.tokens().accent).padding({ left: 8, right: 8, top: 5, bottom: 5 })
            .borderRadius(7).backgroundColor(this.tokens().warningBg)
        }.width('100%')
        Stack() {
          if (this.previewItem()?.previewUri !== '' && this.previewItem()?.asset.state === 'available') {
            this.previewImage(this.previewItem()?.previewUri ?? '')
          } else {
            Column({ space: 10 }) {
              LumenIcon({ name: 'layers', iconSize: 36, color: this.tokens().textTertiary })
              Text(lumenText('该素材暂时无法预览', this.language)).fontSize(LUMEN_METRICS.fontMd).fontColor(this.tokens().textSecondary)
              Text(lumenText('查看检查区的具体原因，或排除此素材。', this.language)).fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.tokens().textTertiary)
            }
          }
        }.width('100%').layoutWeight(1)
        Text(lumenText('原图预览 · 检查结果来自实际素材；合成后的诊断将在处理完成后提供。', this.language))
          .width('100%').fontSize(10).fontColor(this.tokens().textTertiary).textAlign(TextAlign.Center)
          .padding({ top: 8, bottom: 8 })
      } else {
        Blank()
        LumenIcon({ name: 'layers', iconSize: 46, color: this.tokens().accent })
        Text(lumenText(this.inFlight ? '正在准备素材' : '选择参与处理的照片', this.language)).fontSize(21)
          .fontWeight(FontWeight.Medium).fontColor(this.tokens().textPrimary).textAlign(TextAlign.Center)
        Text(lumenText(this.inputText, this.language)).fontSize(LUMEN_METRICS.fontMd).fontColor(this.tokens().textSecondary)
          .textAlign(TextAlign.Center)
        Text(lumenText('先检查素材与参考帧，再按配方自动处理。\n未处理前不会显示模拟结果。', this.language))
          .fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textTertiary).lineHeight(21)
          .textAlign(TextAlign.Center)
        if (this.inFlight) LoadingProgress().width(30).height(30).color(this.tokens().accent)
        Blank()
      }
    }.width('100%').height('100%').padding(20).backgroundColor(this.tokens().workspace)
  }

  @Builder
  private diagnosticCard(diagnostic: WorkflowDiagnostic) {
    Column({ space: 6 }) {
      Text(lumenText(diagnostic.message, this.language)).fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
        .fontColor(this.tokens().textPrimary).width('100%')
      if (diagnostic.recoverySuggestion !== '') {
        Text(lumenText(diagnostic.recoverySuggestion, this.language)).fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.tokens().textSecondary).lineHeight(18).width('100%')
      }
    }.width('100%').padding(12).borderRadius(10).backgroundColor(this.tokens().panelMuted)
      .border({ width: { left: 3 }, color: diagnostic.severity === 'error' ? this.tokens().danger :
        diagnostic.severity === 'warning' ? this.tokens().warning : this.tokens().infoText })
  }

  @Builder
  private reviewSection() {
    Column({ space: 12 }) {
      Text(lumenText(this.showAssetReview ? '自动检查 · 素材复核' : '准备情况', this.language))
        .fontSize(LUMEN_METRICS.fontMd).fontWeight(FontWeight.Medium).fontColor(this.tokens().textPrimary)
      this.infoRow('需要', this.inputText)
      this.infoRow('得到', this.resultText)
      if (this.showAssetReview) {
        this.infoRow('可读取', `${this.reviewSummary().availableCount} / ${this.reviewItems.length} 张`)
        this.infoRow('基础检查', `${this.reviewSummary().analyzedCount} / ${this.reviewSummary().selectedCount} 张参与素材`)
        this.infoRow('参考帧', this.referenceName())
        if (this.reviewSummary().attentionCount > 0 || this.reviewSummary().unavailableAnalysisCount > 0) {
          Text(lumenText(`${this.reviewSummary().attentionCount} 张参与素材有提示；` +
            `${this.reviewSummary().unavailableAnalysisCount} 张缺少质量分析。请逐张复核后决定是否保留。`, this.language))
            .width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().warning)
            .lineHeight(18).padding(12).borderRadius(10).backgroundColor(this.tokens().warningBg)
        } else {
          Text(lumenText('参与素材的基础检查已完成。曝光剪切、运动和接缝仍需结合原图及处理结果判断。', this.language))
            .width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textSecondary)
            .lineHeight(18).padding(12).borderRadius(10).backgroundColor(this.tokens().panelMuted)
        }
        if (this.groupingSummary !== '') {
          Column({ space: 10 }) {
            Text(lumenText('分组建议', this.language)).fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
              .fontColor(this.tokens().textPrimary)
            Text(lumenText(this.groupingSummary, this.language)).width('100%').fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.tokens().textSecondary).lineHeight(18)
            if (this.canApplyRecommendedGroup) {
              Button(lumenText('采用建议组', this.language)).height(36).fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.tokens().accentText).borderRadius(9).backgroundColor(this.tokens().accent)
                .enabled(!this.inFlight).onClick(() => this.onApplyRecommendedGroup())
            }
          }.width('100%').padding(12).alignItems(HorizontalAlign.Start).borderRadius(10)
            .backgroundColor(this.tokens().panelMuted)
        }
        if (this.previewItem() !== undefined) {
          Text(lumenText('当前预览素材', this.language)).width('100%').fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
            .fontColor(this.tokens().textPrimary).margin({ top: 4 })
          Text(this.previewItem()?.asset.displayName ?? '').width('100%').fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.tokens().textSecondary)
          Text(lumenText(this.previewItem()?.qualityLabel ?? '', this.language)).width('100%').fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.tokens().textTertiary).lineHeight(18)
          ForEach(this.previewDiagnostics(), (diagnostic: WorkflowDiagnostic) => {
            this.diagnosticCard(diagnostic)
          }, (diagnostic: WorkflowDiagnostic): string => diagnostic.id)
        }
      } else {
        Text(lumenText('支持先使用默认配方；需要时展开下方参数。选择后将复制素材并检查清晰度、曝光与分组。', this.language))
          .width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).lineHeight(19)
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  private inspectorPane() {
    Scroll() {
      Column({ space: 20 }) {
        if (this.statusMessage !== '') {
          Text(lumenText(this.statusMessage, this.language)).width('100%').fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.tokens().textSecondary).lineHeight(19).padding(12).borderRadius(10)
            .backgroundColor(this.tokens().panelMuted)
        }
        this.reviewSection()
        this.recipeSection()
      }.width('100%').padding(18).alignItems(HorizontalAlign.Start)
    }.width('100%').height('100%').scrollBar(BarState.Auto).backgroundColor(this.tokens().sideBar)
  }

  @Builder
  private compactTab(id: string, label: string) {
    Button(lumenText(label, this.language)).layoutWeight(1).height(36).fontSize(LUMEN_METRICS.fontSm)
      .fontColor(this.compactSection === id ? this.tokens().accent : this.tokens().textSecondary)
      .backgroundColor(this.compactSection === id ? this.tokens().warningBg : this.tokens().control)
      .borderRadius(8).onClick(() => { this.compactSection = id; })
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor(this.tokens().shadow)
        .onClick(() => { if (!this.inFlight) this.onCancel(); })
      Column() {
        Column({ space: 12 }) {
          Row({ space: 14 }) {
            Column({ space: 4 }) {
              Text(lumenText(this.title, this.language)).fontSize(LUMEN_METRICS.fontXl).fontWeight(FontWeight.Medium)
                .fontColor(this.tokens().textPrimary).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(lumenText(this.description, this.language)).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).maxLines(2)
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            if (this.showAssetReview && this.canReselect) {
              LumenGhostButton({ isDarkMode: this.isDarkMode, label: '重新选择', isEnabled: !this.inFlight,
                action: this.onReselect })
            }
            Text(lumenText(this.showAssetReview ? '检查与确认' : '选择素材', this.language)).fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.tokens().accent).padding({ left: 10, right: 10, top: 7, bottom: 7 })
              .borderRadius(8).backgroundColor(this.tokens().warningBg)
          }.width('100%')
          LumenWorkflowStageBar({ isDarkMode: this.isDarkMode, currentStep: this.showAssetReview ? 2 : 1,
            compact: this.modalWidth < 1040 })
        }.width('100%').padding({ left: 20, right: 20, top: 16, bottom: 12 })
          .border({ width: { bottom: 1 }, color: this.tokens().divider })

        if (this.modalWidth >= 1040) {
          Row() {
            Column() { this.assetPane() }.width(270).height('100%')
              .border({ width: { right: 1 }, color: this.tokens().divider })
            Column() { this.previewPane() }.layoutWeight(1).height('100%')
            Column() { this.inspectorPane() }.width(330).height('100%')
              .border({ width: { left: 1 }, color: this.tokens().divider })
          }.width('100%').layoutWeight(1)
        } else {
          Row({ space: 6 }) {
            this.compactTab('assets', `素材 ${this.reviewItems.length}`)
            this.compactTab('preview', '预览')
            this.compactTab('inspect', '检查与配方')
          }.width('100%').padding({ left: 12, right: 12, top: 10, bottom: 10 })
          Column() {
            if (this.compactSection === 'assets') this.assetPane()
            else if (this.compactSection === 'inspect') this.inspectorPane()
            else this.previewPane()
          }.width('100%').layoutWeight(1)
        }

        Row({ space: LUMEN_METRICS.spaceSm }) {
          Column({ space: 4 }) {
            Text(lumenText(this.showAssetReview ? `已选 ${this.reviewSummary().selectedCount} 张 · 原片不变` : '本机处理 · 原片不变', this.language))
              .fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium).fontColor(this.tokens().textPrimary)
            if (this.statusMessage !== '') {
              Text(lumenText(this.statusMessage, this.language)).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
                .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          LumenGhostButton({ isDarkMode: this.isDarkMode, label: '取消', isEnabled: !this.inFlight, action: this.onCancel })
          LumenPrimaryButton({ isDarkMode: this.isDarkMode, label: this.primaryLabel,
            isEnabled: this.primaryEnabled && !this.inFlight, action: this.onConfirm })
        }
        .width('100%').padding({ left: 22, right: 22, top: 14, bottom: 14 })
        .border({ width: { top: 1 }, color: this.tokens().divider })
      }
      .width(this.modalWidth).height(this.modalHeight).borderRadius(14).backgroundColor(this.tokens().panelElevated)
      .border({ width: 1, color: this.tokens().border }).clip(true)
    }.width('100%').height('100%')
  }
}
