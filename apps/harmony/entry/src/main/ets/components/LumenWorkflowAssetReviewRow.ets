import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { WorkflowAsset } from '../models/LandscapeWorkflow';
import { LumenIcon } from './LumenIcon';

/**
 * 工作流素材复核行。
 *
 * 这里只负责勾选、参考帧、银河角色和纵向排序手势；质量分析、角色规则和资产持久化
 * 均由页面/服务完成，防止展示组件悄悄改变工作流契约。
 */
@Component
export struct LumenWorkflowAssetReviewRow {
  @Prop isDarkMode: boolean = true;
  @Prop asset: WorkflowAsset;
  @Prop previewUri: string = '';
  @Prop qualityLabel: string = '';
  @Prop milkyWay: boolean = false;
  @Prop milkyWayRoleLabel: string = '';
  @Prop referenceAssetId: string = '';
  onToggleIncluded: (assetId: string) => void = () => {};
  onCycleMilkyWayRole: (assetId: string) => void = () => {};
  onChooseReference: (assetId: string) => void = () => {};
  onMove: (assetId: string, direction: number) => void = () => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  build() {
    Row({ space: 10 }) {
      Button(this.asset.included ? '✓' : '')
        .width(34)
        .height(34)
        .padding(0)
        .fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.asset.included ? this.tokens().accentText : this.tokens().textTertiary)
        .backgroundColor(this.asset.included ? this.tokens().accent : this.tokens().control)
        .borderRadius(LUMEN_METRICS.radiusSm)
        .enabled(this.asset.state === 'available')
        .onClick(() => this.onToggleIncluded(this.asset.assetId))

      Stack() {
        if (this.asset.state === 'available' && this.previewUri !== '') {
          Image(this.previewUri)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Cover)
        } else {
          LumenIcon({ name: 'layers', iconSize: 20, color: this.tokens().icon })
        }
      }
      .width(46)
      .height(34)
      .borderRadius(7)
      .backgroundColor(this.tokens().layerThumb)
      .clip(true)

      Column({ space: 3 }) {
        Text(this.asset.displayName)
          .fontSize(LUMEN_METRICS.fontSm)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.asset.included ? this.tokens().textPrimary : this.tokens().textTertiary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.qualityLabel)
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.tokens().textTertiary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      if (this.asset.included) {
        if (this.milkyWay) {
          Button(this.milkyWayRoleLabel)
            .height(32)
            .padding({ left: 10, right: 10 })
            .fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.asset.assetId === this.referenceAssetId
              ? this.tokens().textTertiary : this.tokens().textSecondary)
            .backgroundColor(this.tokens().control)
            .borderRadius(LUMEN_METRICS.radiusSm)
            .onClick(() => this.onCycleMilkyWayRole(this.asset.assetId))
        }
        Button(this.referenceAssetId === this.asset.assetId ? '参考帧' : '设为参考')
          .height(32)
          .padding({ left: 10, right: 10 })
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.referenceAssetId === this.asset.assetId
            ? this.tokens().accentText : this.tokens().textSecondary)
          .backgroundColor(this.referenceAssetId === this.asset.assetId
            ? this.tokens().accent : this.tokens().control)
          .borderRadius(LUMEN_METRICS.radiusSm)
          .onClick(() => this.onChooseReference(this.asset.assetId))
      }
      LumenIcon({ name: 'menu', iconSize: 17, color: this.tokens().textTertiary })
    }
    .width('100%')
    .padding({ left: 10, right: 10, top: 8, bottom: 8 })
    .borderRadius(LUMEN_METRICS.radiusSm)
    .backgroundColor(this.tokens().panelMuted)
    .gesture(
      PanGesture({ fingers: 1, direction: PanDirection.Vertical })
        .onActionEnd((event: GestureEvent) => {
          if (Math.abs(event.offsetY) > 24) {
            this.onMove(this.asset.assetId, event.offsetY < 0 ? -1 : 1);
          }
        })
    )
  }
}
