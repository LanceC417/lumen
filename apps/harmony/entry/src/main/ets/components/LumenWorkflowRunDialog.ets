import { lumenText } from '../constants/LumenI18n';
import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { WorkflowDiagnostic } from '../models/LandscapeWorkflow';
import { LumenGhostButton, LumenPrimaryButton } from './LumenControls';
import { LumenIcon, LumenOverflowIcon } from './LumenIcon';
import { LumenWorkflowReviewPresentation } from './LumenWorkflowStartDialog';
import { LumenWorkflowStageBar } from './LumenWorkflowStageBar';

/**
 * A single persisted-job snapshot rendered as a processing/result workbench.
 * All mutations and delivery are parent callbacks. No timers, fabricated ETA, risk or sample images.
 */
@Component
export struct LumenWorkflowRunDialog {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop modalWidth: number = 1160;
  @Prop modalHeight: number = 740;
  @Prop title: string = '风光专项';
  @Prop statusLabel: string = '';
  @Prop progress: number = 0;
  @Prop stageLabel: string = '';
  @Prop message: string = '';
  @Prop resultUri: string = '';
  @Prop diagnosticUri: string = '';
  @Prop assets: LumenWorkflowReviewPresentation[] = [];
  @Prop diagnostics: WorkflowDiagnostic[] = [];
  @Prop succeeded: boolean = false;
  @Prop running: boolean = false;
  @Prop transitioning: boolean = false;
  @Prop deliveryBusy: boolean = false;
  @Prop canResume: boolean = false;
  @Prop canCancel: boolean = false;
  @Prop hasImage: boolean = false;
  @Prop hasVideo: boolean = false;
  @Prop hasSequence: boolean = false;
  @Prop hasTemporalReview: boolean = false;
  @Prop hasTimelapseReview: boolean = false;
  @Prop menuItems: MenuElement[] = [];
  @State private previewMode: string = 'result';
  @State private selectedSourceAssetId: string = '';
  @State private failedPreviewUri: string = '';
  @State private compactSection: string = 'preview';
  onClose: () => void = () => {};
  onPause: () => void = () => {};
  onResume: () => void = () => {};
  onCancel: () => void = () => {};
  onOpenProject: () => void = () => {};
  onSaveImage: () => void = () => {};
  onSaveVideo: () => void = () => {};
  onSaveSequence: () => void = () => {};
  onTemporalReview: () => void = () => {};
  onTimelapseReview: () => void = () => {};
  onEditRecipe: () => void = () => {};

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }

  private localizedMenuItems(): MenuElement[] {
    const items: MenuElement[] = [];
    for (const item of this.menuItems) {
      const value = item.value;
      items.push({ value: typeof value === 'string' ? lumenText(value, this.language) : value, action: item.action });
    }
    return items;
  }

  private progressPercent(): number {
    return Number.isFinite(this.progress) ? Math.round(Math.max(0, Math.min(1, this.progress)) * 100) : 0;
  }

  private sourceItem(): LumenWorkflowReviewPresentation | undefined {
    for (let index = 0; index < this.assets.length; index += 1) {
      if (this.assets[index].asset.assetId === this.selectedSourceAssetId) return this.assets[index];
    }
    return undefined;
  }

  private previewUri(): string {
    if (this.previewMode === 'source' && this.sourceItem() !== undefined) return this.sourceItem()?.previewUri ?? '';
    if (this.previewMode === 'diagnostic' && this.diagnosticUri !== '') return this.diagnosticUri;
    return this.resultUri;
  }

  private previewLabel(): string {
    if (this.previewMode === 'source' && this.sourceItem() !== undefined) return this.sourceItem()?.asset.displayName ?? '来源素材';
    return this.previewMode === 'diagnostic' && this.diagnosticUri !== '' ? '诊断图 · 非成片' : '处理结果';
  }

  private selectSource(assetId: string): void {
    this.selectedSourceAssetId = assetId;
    this.previewMode = 'source';
    this.compactSection = 'preview';
  }

  @Builder
  private assetRow(item: LumenWorkflowReviewPresentation) {
    Row({ space: 10 }) {
      Stack() {
        if (item.previewUri !== '' && item.asset.state === 'available') {
          Image(item.previewUri).width('100%').height('100%').objectFit(ImageFit.Cover)
        } else {
          LumenIcon({ name: 'layers', iconSize: 22, color: this.tokens().icon })
        }
      }.width(62).height(46).borderRadius(8).backgroundColor(this.tokens().layerThumb).clip(true)
      Column({ space: 4 }) {
        Text(item.asset.displayName).width('100%').fontSize(LUMEN_METRICS.fontXs)
          .fontWeight(FontWeight.Medium).fontColor(this.tokens().textPrimary)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(lumenText(item.asset.included ? '参与处理' : '未参与', this.language)).fontSize(10)
          .fontColor(item.asset.included ? this.tokens().success : this.tokens().textTertiary)
        Text(lumenText(item.qualityLabel, this.language)).width('100%').fontSize(10).fontColor(this.tokens().textTertiary)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
    }.width('100%').padding(10).borderRadius(10)
      .backgroundColor(this.previewMode === 'source' && this.selectedSourceAssetId === item.asset.assetId
        ? this.tokens().layerRowActive : this.tokens().panelMuted)
      .border({ width: 1, color: this.previewMode === 'source' && this.selectedSourceAssetId === item.asset.assetId
        ? this.tokens().accent : Color.Transparent })
      .onClick(() => this.selectSource(item.asset.assetId))
  }

  @Builder
  private assetPane() {
    Column({ space: 12 }) {
      Text(lumenText(`素材组 · ${this.assets.length} 张`, this.language)).width('100%').fontSize(LUMEN_METRICS.fontSm)
        .fontWeight(FontWeight.Medium).fontColor(this.tokens().textPrimary)
      Text(lumenText('点击查看来源，不改变完成时配方', this.language)).width('100%').fontSize(10).fontColor(this.tokens().textTertiary)
      Scroll() {
        Column({ space: 8 }) {
          ForEach(this.assets, (item: LumenWorkflowReviewPresentation) => {
            this.assetRow(item)
          }, (item: LumenWorkflowReviewPresentation): string => item.asset.assetId)
          if (this.assets.length === 0) {
            Text(lumenText('当前未读取到素材列表，任务状态与已生成产物仍会保留。', this.language))
              .width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).lineHeight(18)
          }
        }.width('100%')
      }.width('100%').layoutWeight(1).scrollBar(BarState.Auto)
    }.width('100%').height('100%').padding(14).alignItems(HorizontalAlign.Start)
      .backgroundColor(this.tokens().sideBar)
  }

  @Builder
  private previewChoice(mode: string, label: string) {
    Button(lumenText(label, this.language)).height(34).padding({ left: 12, right: 12 }).fontSize(LUMEN_METRICS.fontXs)
      .fontColor(this.previewMode === mode ? this.tokens().accent : this.tokens().textTertiary)
      .backgroundColor(this.previewMode === mode ? this.tokens().warningBg : this.tokens().control)
      .borderRadius(8).onClick(() => { this.previewMode = mode; })
  }

  @Builder
  private emptyPreview() {
    Column({ space: 14 }) {
      if (this.previewMode === 'source' && this.sourceItem() !== undefined) {
        LumenIcon({ name: 'layers', iconSize: 42, color: this.tokens().textTertiary })
        Text(lumenText('该素材暂时无法预览', this.language)).fontSize(20).fontWeight(FontWeight.Medium).fontColor(this.tokens().textPrimary)
        Text(lumenText('可切回处理结果，或选择其他来源素材。', this.language)).fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.tokens().textTertiary).textAlign(TextAlign.Center)
      } else if (this.running || this.transitioning) {
        LoadingProgress().width(38).height(38).color(this.tokens().accent)
        Text(lumenText(this.transitioning ? '正在收尾当前操作' : '正在本机处理', this.language)).fontSize(21)
          .fontWeight(FontWeight.Medium).fontColor(this.tokens().textPrimary)
        Text(lumenText(this.stageLabel, this.language)).fontSize(LUMEN_METRICS.fontMd).fontColor(this.tokens().textSecondary)
        Text(lumenText('处理结果将在实际写入后显示。\n可查看左侧来源素材，或返回首页等待。', this.language))
          .fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textTertiary).lineHeight(21)
          .textAlign(TextAlign.Center)
      } else if (this.succeeded && this.hasVideo) {
        LumenIcon({ name: 'redo', iconSize: 42, color: this.tokens().accent })
        Text(lumenText('延时视频已生成', this.language)).fontSize(21).fontWeight(FontWeight.Medium).fontColor(this.tokens().textPrimary)
        Text(lumenText('已生成的 MP4 可保存到文件；当前工作台不提供视频播放。', this.language))
          .fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textTertiary).lineHeight(21)
          .textAlign(TextAlign.Center)
      } else if (this.succeeded && this.hasSequence) {
        LumenIcon({ name: 'layers', iconSize: 42, color: this.tokens().accent })
        Text(lumenText('图像序列已生成', this.language)).fontSize(21).fontWeight(FontWeight.Medium).fontColor(this.tokens().textPrimary)
        Text(lumenText('可保存全部 PNG 帧，并在序列复核中检查坏帧和亮度曲线。', this.language))
          .fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textTertiary).lineHeight(21)
          .textAlign(TextAlign.Center)
      } else {
        LumenIcon({ name: 'layers', iconSize: 42, color: this.tokens().textTertiary })
        Text(lumenText(this.previewMode === 'source' ? '该素材暂时无法预览' : '暂无可显示的成片', this.language))
          .fontSize(20).fontWeight(FontWeight.Medium).fontColor(this.tokens().textPrimary)
        Text(lumenText('查看右侧任务信息；已有来源与配方不会被这次状态变化覆盖。', this.language))
          .fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textTertiary).lineHeight(21)
          .textAlign(TextAlign.Center)
      }
    }.width('100%').padding(24)
  }

  @Builder
  private previewImage(uri: string) {
    Image(uri).width('100%').height('100%').objectFit(ImageFit.Contain)
      .onError(() => { this.failedPreviewUri = uri; })
      .onComplete(() => { if (this.failedPreviewUri === uri) this.failedPreviewUri = ''; })
    if (this.failedPreviewUri === uri) {
      Text(lumenText('这张图片的预览无法载入。可查看其他来源或返回任务列表，已保存的任务不会被修改。', this.language))
        .fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textSecondary).padding(18)
        .backgroundColor(this.tokens().panelMuted).borderRadius(10)
    }
  }

  @Builder
  private previewPane() {
    Column({ space: 12 }) {
      Text(lumenText(this.previewLabel(), this.language)).width('100%').fontSize(LUMEN_METRICS.fontXs)
        .fontColor(this.tokens().textSecondary).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      Stack() {
        if (this.previewUri() !== '') {
          this.previewImage(this.previewUri())
        } else {
          this.emptyPreview()
        }
      }.width('100%').layoutWeight(1)
      Row({ space: 6 }) {
        this.previewChoice('result', this.succeeded ? '结果' : '处理进度')
        if (this.diagnosticUri !== '') this.previewChoice('diagnostic', '诊断图')
        if (this.sourceItem() !== undefined) this.previewChoice('source', '来源素材')
      }
      .padding({ left: 6, right: 6, top: 6, bottom: 6 }).borderRadius(12)
      .backgroundColor(this.tokens().panelElevated)
    }.width('100%').height('100%').padding(18).backgroundColor(this.tokens().workspace)
  }

  @Builder
  private diagnosticCard(item: WorkflowDiagnostic) {
    Column({ space: 7 }) {
      Text(lumenText(item.severity === 'error' ? '需要处理' : item.severity === 'warning' ? '检查提示' : '处理信息', this.language))
        .fontSize(10).fontColor(item.severity === 'error' ? this.tokens().danger :
          item.severity === 'warning' ? this.tokens().warning : this.tokens().textTertiary)
      Text(lumenText(item.message, this.language)).width('100%').fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
        .fontColor(this.tokens().textPrimary)
      if (item.recoverySuggestion !== '') {
        Text(lumenText(item.recoverySuggestion, this.language)).width('100%').fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.tokens().textSecondary).lineHeight(19)
      }
    }.width('100%').padding(13).alignItems(HorizontalAlign.Start).borderRadius(10)
      .backgroundColor(this.tokens().panelMuted)
      .border({ width: { left: 3 }, color: item.severity === 'error' ? this.tokens().danger :
        item.severity === 'warning' ? this.tokens().warning : this.tokens().infoText })
  }

  @Builder
  private inspectorPane() {
    Scroll() {
      Column({ space: 14 }) {
        Text(lumenText(this.succeeded ? '结果复核' : '任务状态', this.language)).width('100%').fontSize(LUMEN_METRICS.fontMd)
          .fontWeight(FontWeight.Medium).fontColor(this.tokens().textPrimary)
        Column({ space: 7 }) {
          Text(lumenText(this.statusLabel, this.language)).width('100%').fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
            .fontColor(this.succeeded ? this.tokens().success : this.tokens().accent)
          if (this.stageLabel !== '') {
            Text(lumenText(this.stageLabel, this.language)).width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textSecondary)
          }
          if (this.message !== '') {
            Text(lumenText(this.message, this.language)).width('100%').fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.tokens().textTertiary).lineHeight(19)
          }
        }.width('100%').padding(13).borderRadius(10).backgroundColor(this.tokens().panelMuted)
        if (this.diagnostics.length > 0) {
          ForEach(this.diagnostics, (item: WorkflowDiagnostic) => {
            this.diagnosticCard(item)
          }, (item: WorkflowDiagnostic): string => item.id)
        } else {
          Text(lumenText(this.running ? '当前阶段尚未产生诊断信息。' : '本次任务未提供额外诊断；请结合原图检查实际成片。', this.language))
            .width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).lineHeight(19)
        }
        if (this.succeeded) {
          if (this.hasTemporalReview) {
            LumenGhostButton({ isDarkMode: this.isDarkMode, label: '逐项复核候选',
              isEnabled: !this.deliveryBusy, action: this.onTemporalReview })
          }
          if (this.hasTimelapseReview) {
            LumenGhostButton({ isDarkMode: this.isDarkMode, label: '检查坏帧与亮度曲线',
              isEnabled: !this.deliveryBusy, action: this.onTimelapseReview })
          }
          if (this.hasImage) {
            Text(lumenText('继续精调会打开原项目中的结果图层。诊断图默认隐藏，导出前请保持隐藏。', this.language))
              .width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).lineHeight(19)
          }
        }
        if (!this.running && !this.transitioning && !(this.canCancel && !this.canResume)) {
          LumenGhostButton({ isDarkMode: this.isDarkMode, label: '调整配方后重新计算',
            isEnabled: !this.deliveryBusy, action: this.onEditRecipe })
          Text(lumenText('重新计算将建立独立任务，保留本次结果。', this.language)).width('100%').fontSize(10)
            .fontColor(this.tokens().textTertiary).lineHeight(18)
        }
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

  @Builder
  private footerActions() {
    Scroll() {
      Row({ space: 8 }) {
        if (this.running && !this.transitioning) {
          LumenGhostButton({ isDarkMode: this.isDarkMode, label: '暂停', action: this.onPause })
        }
        if (this.canResume && !this.transitioning) {
          LumenPrimaryButton({ isDarkMode: this.isDarkMode, label: '继续处理', action: this.onResume })
        }
        if (this.canCancel && !this.transitioning) {
          LumenGhostButton({ isDarkMode: this.isDarkMode, label: '取消任务', action: this.onCancel })
        }
        if (this.succeeded) {
          if (this.hasVideo) {
            LumenPrimaryButton({ isDarkMode: this.isDarkMode, label: this.deliveryBusy ? '保存中' : '保存视频',
              isEnabled: !this.deliveryBusy, action: this.onSaveVideo })
          }
          if (this.hasSequence) {
            LumenGhostButton({ isDarkMode: this.isDarkMode, label: this.deliveryBusy ? '保存中' : '保存图像序列',
              isEnabled: !this.deliveryBusy, action: this.onSaveSequence })
          }
          if (this.hasImage) {
            LumenGhostButton({ isDarkMode: this.isDarkMode, label: this.deliveryBusy ? '保存中' : '保存成片',
              isEnabled: !this.deliveryBusy, action: this.onSaveImage })
            LumenPrimaryButton({ isDarkMode: this.isDarkMode, label: '继续精调与导出',
              isEnabled: !this.deliveryBusy, action: this.onOpenProject })
          }
        }
      }
    }.height(48).constraintSize({ maxWidth: this.modalWidth - 40 })
      .scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor(this.tokens().shadow)
      Column() {
        Column({ space: 12 }) {
          Row({ space: 12 }) {
            Column({ space: 4 }) {
              Text(lumenText(this.title, this.language)).fontSize(LUMEN_METRICS.fontXl).fontWeight(FontWeight.Medium)
                .fontColor(this.tokens().textPrimary).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(lumenText(this.statusLabel, this.language)).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            if (this.menuItems.length > 0 && !this.running && !this.transitioning &&
              !(this.canCancel && !this.canResume) && !this.deliveryBusy) {
              Button({ type: ButtonType.Normal }) {
                LumenOverflowIcon({ iconSize: 18, color: this.tokens().textSecondary })
              }.width(36).height(36).padding(0)
                .backgroundColor(this.tokens().control).borderRadius(8)
                .accessibilityText(lumenText('更多任务操作', this.language)).enabled(!this.deliveryBusy)
                .bindMenu(this.localizedMenuItems(), { placement: Placement.BottomRight })
            }
            LumenGhostButton({ isDarkMode: this.isDarkMode, label: this.running || this.transitioning ? '后台继续' : '关闭',
              action: this.onClose })
          }.width('100%')
          LumenWorkflowStageBar({ isDarkMode: this.isDarkMode, currentStep: this.succeeded ? 4 : 3,
            compact: this.modalWidth < 1040 })
        }.width('100%').padding({ left: 20, right: 20, top: 16, bottom: 12 })
          .border({ width: { bottom: 1 }, color: this.tokens().divider })
        if (this.modalWidth >= 1040) {
          Row() {
            Column() { this.assetPane() }.width(260).height('100%')
              .border({ width: { right: 1 }, color: this.tokens().divider })
            Column() { this.previewPane() }.layoutWeight(1).height('100%')
            Column() { this.inspectorPane() }.width(330).height('100%')
              .border({ width: { left: 1 }, color: this.tokens().divider })
          }.width('100%').layoutWeight(1)
        } else {
          Row({ space: 6 }) {
            this.compactTab('assets', `素材 ${this.assets.length}`)
            this.compactTab('preview', '预览')
            this.compactTab('inspect', '诊断与操作')
          }.width('100%').padding({ left: 12, right: 12, top: 10, bottom: 10 })
          Column() {
            if (this.compactSection === 'assets') this.assetPane()
            else if (this.compactSection === 'inspect') this.inspectorPane()
            else this.previewPane()
          }.width('100%').layoutWeight(1)
        }
        Column({ space: 10 }) {
          Row({ space: 12 }) {
            Text(lumenText(this.stageLabel === '' ? this.statusLabel : this.stageLabel, this.language)).layoutWeight(1)
              .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textSecondary)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(lumenText(`${this.progressPercent()}%`, this.language)).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().accent)
          }.width('100%')
          Progress({ value: this.progressPercent(), total: 100, type: ProgressType.Linear })
            .width('100%').height(3).color(this.tokens().accent)
          Row() { Blank(); this.footerActions() }.width('100%')
        }.width('100%').padding({ left: 20, right: 20, top: 12, bottom: 14 })
          .border({ width: { top: 1 }, color: this.tokens().divider }).backgroundColor(this.tokens().statusBar)
      }.width(this.modalWidth).height(this.modalHeight).borderRadius(14).backgroundColor(this.tokens().panelElevated)
        .border({ width: 1, color: this.tokens().border }).clip(true)
    }.width('100%').height('100%')
  }
}
