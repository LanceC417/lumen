import { lumenText } from '../constants/LumenI18n';
import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { WorkflowAsset } from '../models/LandscapeWorkflow';
import { workflowWorkbenchQualityPercent } from '../models/WorkflowWorkbenchPresentation';
import { LumenIcon } from './LumenIcon';

/**
 * 工作流素材复核行。
 *
 * 这里只负责勾选、参考帧、银河角色、预览与显式排序；质量分析、角色规则和资产持久化
 * 均由页面/服务完成，防止展示组件悄悄改变工作流契约。
 */
@Component
export struct LumenWorkflowAssetReviewRow {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop asset: WorkflowAsset;
  @Prop previewUri: string = '';
  @Prop qualityLabel: string = '';
  @Prop milkyWay: boolean = false;
  @Prop milkyWayRoleLabel: string = '';
  @Prop referenceAssetId: string = '';
  @Prop selected: boolean = false;
  @Prop busy: boolean = false;
  onPreview: (assetId: string) => void = () => {};
  onToggleIncluded: (assetId: string) => void = () => {};
  onSetRating: (assetId: string, rating: number) => void = () => {};
  onCycleMilkyWayRole: (assetId: string) => void = () => {};
  onChooseReference: (assetId: string) => void = () => {};
  onMove: (assetId: string, direction: number) => void = () => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  build() {
    Column({ space: 8 }) {
      Row({ space: 9 }) {
        Button(lumenText(this.asset.included ? '✓' : '', this.language)).width(44).height(44).padding(0)
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.asset.included ? this.tokens().accentText : this.tokens().textTertiary)
          .backgroundColor(this.asset.included ? this.tokens().accent : this.tokens().control)
          .borderRadius(8).enabled(!this.busy && this.asset.state === 'available')
          .accessibilityText(`${lumenText(this.asset.included ? '排除此素材' : '加入素材', this.language)} ${this.asset.displayName}`)
          .onClick(() => this.onToggleIncluded(this.asset.assetId))
        Row({ space: 9 }) {
          Stack() {
            if (this.asset.state === 'available' && this.previewUri !== '') {
              Image(this.previewUri).width('100%').height('100%').objectFit(ImageFit.Cover)
            } else {
              LumenIcon({ name: 'layers', iconSize: 20, color: this.tokens().icon })
            }
          }.width(54).height(42).borderRadius(7).backgroundColor(this.tokens().layerThumb).clip(true)
          Column({ space: 4 }) {
            Text(this.asset.displayName).fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
              .fontColor(this.asset.included ? this.tokens().textPrimary : this.tokens().textTertiary)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(lumenText(this.asset.pixelWidth > 0 ? `${this.asset.pixelWidth} × ${this.asset.pixelHeight}` : '无法读取尺寸', this.language))
              .fontSize(10).fontColor(this.tokens().textTertiary).maxLines(1)
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        }.layoutWeight(1).onClick(() => this.onPreview(this.asset.assetId))
      }.width('100%')
      if (this.asset.qualityAnalysis?.status === 'analyzed') {
        Row({ space: 7 }) {
          Progress({ value: workflowWorkbenchQualityPercent(this.asset.qualityAnalysis?.qualityScore),
            total: 100, type: ProgressType.Linear }).layoutWeight(1).height(3)
            .color(this.asset.included ? this.tokens().success : this.tokens().textDisabled)
          Text(lumenText(`${workflowWorkbenchQualityPercent(this.asset.qualityAnalysis?.qualityScore)} 分`, this.language))
            .fontSize(10).fontColor(this.tokens().textTertiary)
        }
        .width('100%')
      }
      Text(lumenText(this.qualityLabel, this.language)).width('100%').fontSize(10).fontColor(this.tokens().textTertiary)
        .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        .onClick(() => this.onPreview(this.asset.assetId))
      Column({ space: 1 }) {
        Text(lumenText('我的评分', this.language)).width('100%').fontSize(10)
          .fontColor(this.tokens().textTertiary)
        Row({ space: 2 }) {
          ForEach([1, 2, 3, 4, 5], (rating: number) => {
            Button((this.asset.userRating ?? 0) >= rating ? '★' : '☆', { type: ButtonType.Normal, stateEffect: true })
              .width(44).height(44).padding(0).fontSize(19)
              .fontColor((this.asset.userRating ?? 0) >= rating ? this.tokens().warning : this.tokens().textTertiary)
              .backgroundColor(Color.Transparent).borderRadius(8).enabled(!this.busy)
              .accessibilityText(`${rating} ${lumenText('星', this.language)}`)
              .onClick(() => this.onSetRating(this.asset.assetId, rating))
          }, (rating: number): string => `${this.asset.assetId}-rating-${rating}-${this.asset.userRating ?? 0}`)
        }.width('100%')
      }.width('100%').alignItems(HorizontalAlign.Start)
      if (this.asset.included) {
        Row({ space: 5 }) {
          Button(lumenText(this.referenceAssetId === this.asset.assetId ? '参考帧' : '设为参考', this.language))
            .layoutWeight(1).height(44).padding({ left: 6, right: 6 }).fontSize(10)
            .fontColor(this.referenceAssetId === this.asset.assetId ? this.tokens().accent : this.tokens().textSecondary)
            .backgroundColor(this.referenceAssetId === this.asset.assetId ? this.tokens().warningBg : this.tokens().control)
            .borderRadius(7).enabled(!this.busy).onClick(() => this.onChooseReference(this.asset.assetId))
          if (this.milkyWay) {
            Button(lumenText(this.milkyWayRoleLabel, this.language)).layoutWeight(1).height(44)
              .padding({ left: 6, right: 6 }).fontSize(10)
              .fontColor(this.tokens().textSecondary).backgroundColor(this.tokens().control).borderRadius(7)
              .enabled(!this.busy).onClick(() => this.onCycleMilkyWayRole(this.asset.assetId))
          }
        }.width('100%')
      }
      Row({ space: 5 }) {
        Blank()
        Button(lumenText('↑', this.language)).width(44).height(44).padding(0).fontSize(14).fontColor(this.tokens().textSecondary)
          .backgroundColor(this.tokens().control).borderRadius(7).accessibilityText(lumenText('向前移动素材', this.language))
          .enabled(!this.busy)
          .onClick(() => this.onMove(this.asset.assetId, -1))
        Button(lumenText('↓', this.language)).width(44).height(44).padding(0).fontSize(14).fontColor(this.tokens().textSecondary)
          .backgroundColor(this.tokens().control).borderRadius(7).accessibilityText(lumenText('向后移动素材', this.language))
          .enabled(!this.busy)
          .onClick(() => this.onMove(this.asset.assetId, 1))
      }.width('100%')
    }
    .width('100%')
    .padding(10)
    .borderRadius(LUMEN_METRICS.radiusSm)
    .backgroundColor(this.selected ? this.tokens().layerRowActive : this.tokens().panelMuted)
    .border({ width: 1, color: this.selected ? this.tokens().accent : Color.Transparent })
  }
}
