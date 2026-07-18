import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { RawExifItem } from '../models/ImageProbeContracts';

/**
 * 项目/照片信息面板。读取 EXIF、RAW 重新显影和入门引导仍由页面回调执行，
 * 组件本身不接触文件、ImageKit 或项目仓库。
 */
@Component
export struct LumenEditorInfoPanel {
  @Prop isDarkMode: boolean = true;
  @Prop projectName: string = '';
  @Prop documentSize: string = '';
  @Prop colorProfile: string = '';
  @Prop layerCount: number = 0;
  @Prop hasImportedAsset: boolean = false;
  @Prop importBusy: boolean = false;
  @Prop hasRawSource: boolean = false;
  @Prop probeMessage: string = '';
  @Prop probeHasExif: boolean = false;
  @Prop imageInfo: string = '';
  @Prop previewStatus: string = '';
  @Prop lastImportName: string = '';
  @Prop exifItems: RawExifItem[] = [];
  @Prop revision: number = 0;
  onProbe: () => void = () => {};
  onDevelopRaw: () => void = () => {};
  onOpenGuide: () => void = () => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  @Builder
  private infoRow(label: string, value: string) {
    Row({ space: LUMEN_METRICS.spaceSm }) {
      Text(label)
        .fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.tokens().textTertiary)
        .width(76)
      Text(value)
        .fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.tokens().textPrimary)
        .layoutWeight(1)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
  }

  build() {
    Column({ space: LUMEN_METRICS.spaceMd }) {
      Text('项目与照片信息')
        .fontSize(LUMEN_METRICS.fontLg)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.tokens().textPrimary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      Column({ space: LUMEN_METRICS.spaceSm }) {
        this.infoRow('项目', this.projectName)
        this.infoRow('画布', this.documentSize)
        this.infoRow('色彩空间', this.colorProfile)
        this.infoRow('图层', `${this.layerCount} 个`)
      }
      .width('100%')
      .padding(LUMEN_METRICS.spaceMd)
      .borderRadius(LUMEN_METRICS.radiusMd)
      .backgroundColor(this.tokens().panelStrong)

      Text('照片信息')
        .fontSize(LUMEN_METRICS.fontMd)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.tokens().textPrimary)

      Button(this.hasImportedAsset ? '读取照片信息' : '导入素材后可读取')
        .width('100%')
        .height(42)
        .fontSize(LUMEN_METRICS.fontSm)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.hasImportedAsset ? this.tokens().accentText : this.tokens().textDisabled)
        .borderRadius(LUMEN_METRICS.radiusSm)
        .backgroundColor(this.hasImportedAsset ? this.tokens().accent : this.tokens().control)
        .enabled(this.hasImportedAsset && !this.importBusy)
        .onClick(() => this.onProbe())

      if (this.hasRawSource) {
        Button('显影 / 重新显影 RAW')
          .width('100%')
          .height(42)
          .fontSize(LUMEN_METRICS.fontSm)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.tokens().textPrimary)
          .borderRadius(LUMEN_METRICS.radiusSm)
          .backgroundColor(this.tokens().control)
          .onClick(() => this.onDevelopRaw())
      }

      Text(this.probeMessage)
        .fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.probeHasExif ? this.tokens().success : this.tokens().textTertiary)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      this.infoRow('图像信息', this.imageInfo)
      this.infoRow('预览状态', this.previewStatus)
      this.infoRow('最近导入', this.hasImportedAsset ? this.lastImportName : '尚未导入素材')

      if (this.exifItems.length > 0) {
        Scroll() {
          Column({ space: LUMEN_METRICS.spaceSm }) {
            ForEach(this.exifItems, (item: RawExifItem) => {
              this.infoRow(item.label, item.value)
            }, (item: RawExifItem) => `${item.label}-${item.value}-${this.revision}`)
          }
          .width('100%')
        }
        .width('100%')
        .height(160)
        .backgroundColor(this.tokens().panel)
        .padding(LUMEN_METRICS.spaceSm)
        .borderRadius(LUMEN_METRICS.radiusMd)
      } else {
        Text('导入素材后可读取基础信息。')
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.tokens().textTertiary)
          .maxLines(2)
      }

      Button('重新查看快速入门')
        .width('100%')
        .height(42)
        .fontSize(LUMEN_METRICS.fontSm)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.tokens().textPrimary)
        .borderRadius(LUMEN_METRICS.radiusSm)
        .backgroundColor(this.tokens().control)
        .onClick(() => this.onOpenGuide())
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .justifyContent(FlexAlign.Start)
    .padding({
      left: LUMEN_METRICS.spaceLg,
      right: LUMEN_METRICS.spaceLg,
      top: LUMEN_METRICS.spaceLg,
      bottom: LUMEN_METRICS.spaceLg
    })
  }
}
