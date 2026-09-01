import { lumenText } from '../constants/LumenI18n';
import { PanoramaProjection } from '../models/LandscapeWorkflow';
import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';

export type LumenPanoramaCoordinateField = 'referenceX' | 'referenceY' | 'currentX' | 'currentY';

/**
 * 全景配方与控制点触控面板。图像 URI 和归一化坐标由页面提供，组件只负责触摸入口
 * 和参数展示，因此不会越过页面直接修改素材集或任务数据。
 */
@Component
export struct LumenPanoramaRecipeControls {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop projection: PanoramaProjection = 'auto';
  @Prop cropToContent: boolean = true;
  @Prop horizonDegrees: number = 0;
  @Prop currentPairLabel: string = '';
  @Prop hasControlPoint: boolean = false;
  @Prop selectedControlIndex: number = -1;
  @Prop controlPointCount: number = 0;
  @Prop referenceImageUri: string = '';
  @Prop currentImageUri: string = '';
  @Prop referenceMarkerX: number = 0;
  @Prop referenceMarkerY: number = 0;
  @Prop currentMarkerX: number = 0;
  @Prop currentMarkerY: number = 0;
  @Prop referenceLabel: string = '参考图';
  @Prop currentLabel: string = '当前图';
  @Prop referenceX: number = 0;
  @Prop referenceY: number = 0;
  @Prop currentX: number = 0;
  @Prop currentY: number = 0;
  @State private precisionExpanded: boolean = false;
  onProjectionChange: (projection: PanoramaProjection) => void =
    (_projection: PanoramaProjection): void => {};
  onCropChange: (cropToContent: boolean) => void = (_cropToContent: boolean): void => {};
  onHorizonChange: (value: number) => void = (_value: number): void => {};
  onMovePair: (direction: number) => void = (_direction: number): void => {};
  onAddControlPoint: () => void = (): void => {};
  onSelectControlPoint: (direction: number) => void = (_direction: number): void => {};
  onRemoveControlPoint: () => void = (): void => {};
  onCoordinateChange: (field: LumenPanoramaCoordinateField, value: number) => void =
    (_field: LumenPanoramaCoordinateField, _value: number): void => {};
  onPreviewTouch: (reference: boolean, event: TouchEvent) => void =
    (_reference: boolean, _event: TouchEvent): void => {};

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }

  private projectionLabel(): string {
    if (this.projection === 'perspective') return '透视';
    if (this.projection === 'cylindrical' || this.projection === 'spherical') return '旧配方 · 透视平面回退';
    return '自动';
  }

  @Builder
  private choice(label: string, selected: boolean, action: () => void) {
    Button(lumenText(label, this.language)).height(34).padding({ left: 12, right: 12 }).fontSize(LUMEN_METRICS.fontSm)
      .fontColor(selected ? this.tokens().accentText : this.tokens().textPrimary)
      .backgroundColor(selected ? this.tokens().accent : this.tokens().control)
      .borderRadius(LUMEN_METRICS.radiusSm).onClick(() => action())
  }

  @Builder
  private ghost(label: string, action: () => void) {
    Button(lumenText(label, this.language)).height(38).padding({ left: 12, right: 12 }).fontSize(LUMEN_METRICS.fontSm)
      .fontColor(this.tokens().textPrimary).backgroundColor(this.tokens().control)
      .borderRadius(LUMEN_METRICS.radiusSm).onClick(() => action())
  }

  @Builder
  private slider(label: string, value: number, minimum: number, maximum: number,
    action: (value: number) => void, step: number = 1) {
    Column({ space: 5 }) {
      Row() {
        Text(lumenText(label, this.language)).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textSecondary)
        Blank()
        Text(lumenText(step < 1 ? value.toFixed(1) : `${Math.round(value)}`, this.language))
          .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textPrimary)
      }.width('100%')
      Slider({ value, min: minimum, max: maximum, step }).width('100%')
        .selectedColor(this.tokens().accent).onChange((nextValue: number) => action(nextValue))
    }.width('100%')
  }

  @Builder
  private touchPreview(reference: boolean) {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.hasControlPoint) {
        Image(reference ? this.referenceImageUri : this.currentImageUri)
          .width(220).height(140).objectFit(ImageFit.Fill)
        Column().width(12).height(12).borderRadius(6).backgroundColor(this.tokens().accent)
          .border({ width: 2, color: '#FFFFFF' })
          .position({
            x: reference ? this.referenceMarkerX : this.currentMarkerX,
            y: reference ? this.referenceMarkerY : this.currentMarkerY
          })
        Text(lumenText(reference ? '参考图 · 点击定位' : '当前图 · 点击同一细节', this.language))
          .fontSize(10).fontColor('#FFFFFF').padding({ left: 7, right: 7, top: 4, bottom: 4 })
          .borderRadius(7).backgroundColor('#77000000').position({ x: 7, y: 109 })
      }
    }
    .width(220).height(140).borderRadius(10).backgroundColor('#111418')
    .border({ width: 1, color: this.tokens().borderStrong }).clip(true)
    .onTouch((event: TouchEvent) => this.onPreviewTouch(reference, event))
  }

  build() {
    Column({ space: 12 }) {
      Text(lumenText(`投影 · ${this.projectionLabel()}`, this.language)).fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.tokens().textSecondary).width('100%')
      Row({ space: 7 }) {
        this.choice('自动', this.projection === 'auto', () => this.onProjectionChange('auto'))
        this.choice('透视', this.projection === 'perspective', () => this.onProjectionChange('perspective'))
      }.width('100%')
      Text(lumenText('当前使用透视平面投影；没有提供未经标定的柱面、球面或 360° 输出', this.language))
        .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).width('100%')
      Row({ space: 7 }) {
        this.choice('自动裁切', this.cropToContent, () => this.onCropChange(true))
        this.choice('保留完整画布', !this.cropToContent, () => this.onCropChange(false))
      }.width('100%')
      this.slider('地平线 · °', this.horizonDegrees, -15, 15,
        (value: number) => this.onHorizonChange(Math.round(value * 10) / 10), 0.1)
      Text(lumenText('控制点 · 自动匹配失败或近景视差时使用', this.language)).fontSize(LUMEN_METRICS.fontSm)
        .fontWeight(FontWeight.Medium).fontColor(this.tokens().textPrimary).width('100%')
      Text(lumenText(this.currentPairLabel, this.language)).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textSecondary)
        .width('100%').maxLines(1)
      Row({ space: 7 }) {
        this.ghost('上一素材对', () => this.onMovePair(-1))
        this.ghost('下一素材对', () => this.onMovePair(1))
        this.ghost('添加控制点', () => this.onAddControlPoint())
      }.width('100%')
      if (this.hasControlPoint) {
        Text(lumenText(`控制点 ${this.selectedControlIndex + 1} / ${this.controlPointCount}`, this.language))
          .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textSecondary).width('100%')
        Row({ space: 7 }) {
          this.ghost('上一个点', () => this.onSelectControlPoint(-1))
          this.ghost('下一个点', () => this.onSelectControlPoint(1))
          this.ghost('删除当前', () => this.onRemoveControlPoint())
        }.width('100%')
        Scroll() {
          Row({ space: 10 }) { this.touchPreview(true); this.touchPreview(false) }
        }.width('100%').height(140).scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
        Row() {
          Text(lumenText('直接点击两张预览中的同一处细节', this.language)).fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.tokens().textTertiary).layoutWeight(1).maxLines(1)
          this.ghost(this.precisionExpanded ? '收起精确坐标' : '精确坐标',
            () => { this.precisionExpanded = !this.precisionExpanded; })
        }.width('100%')
        if (this.precisionExpanded) {
          this.slider(`${this.referenceLabel} · X`, this.referenceX * 100, 0, 100,
            (value: number) => this.onCoordinateChange('referenceX', value))
          this.slider('参考图 · Y', this.referenceY * 100, 0, 100,
            (value: number) => this.onCoordinateChange('referenceY', value))
          this.slider(`${this.currentLabel} · X`, this.currentX * 100, 0, 100,
            (value: number) => this.onCoordinateChange('currentX', value))
          this.slider('当前图 · Y', this.currentY * 100, 0, 100,
            (value: number) => this.onCoordinateChange('currentY', value))
        }
        Text(lumenText('同一素材对至少添加两处相距较远的细节；需要时再展开精确坐标微调。', this.language))
          .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).width('100%')
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
