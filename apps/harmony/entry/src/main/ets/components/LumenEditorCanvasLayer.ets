import { lumenText } from '../constants/LumenI18n';
import { image } from '@kit.ImageKit';
import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { EditorCanvasInteractiveState } from '../models/EditorCanvasInteractiveState';
import { EditorLayer } from '../models/EditorSession';
import { LumenEditorCropOverlay } from './LumenEditorCropOverlay';
import { LumenIcon } from './LumenIcon';

/**
 * 画布图层视图只负责像素节点常驻、GPU 交互预览和图层手势。
 * 精确预览的生成、会话更新与历史记录仍由页面协调器负责，避免组件依赖渲染 Service。
 */
@Component
export struct LumenEditorCanvasLayer {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @ObjectLink interactiveState: EditorCanvasInteractiveState;
  @Prop isDarkMode: boolean = true;
  @Prop layer: EditorLayer;
  @Prop basePreviewUri: string = '';
  @Prop exactPreviewUri: string = '';
  @Prop exactPreviewPixelMap?: image.PixelMap = undefined;
  @Prop exactPreviewFrameKey: string = '';
  @Prop exactPreviewWidth: number = 0;
  @Prop exactPreviewHeight: number = 0;
  @Prop showExactPreview: boolean = false;
  @Prop showCropProxy: boolean = false;
  @Prop cropProxyUri: string = '';
  @Prop cropSourceAspect: number = 1.5;
  @Prop cropLeft: number = 0;
  @Prop cropTop: number = 0;
  @Prop cropRight: number = 0;
  @Prop cropBottom: number = 0;
  @Prop liveBrightness: number = 1;
  @Prop liveContrast: number = 1;
  @Prop liveSaturation: number = 1;
  @Prop liveBlur: number = 0;
  @Prop liveColorMatrix: number[] = [
    1, 0, 0, 0, 0,
    0, 1, 0, 0, 0,
    0, 0, 1, 0, 0,
    0, 0, 0, 1, 0
  ];
  @Prop glow: number = 0;
  @Prop highlightBloom: number = 0;
  @Prop gradientSmoothing: number = 0;
  @Prop layerBlendMode: BlendMode = BlendMode.SRC_OVER;
  onMouseSelect: (event: MouseEvent) => void = () => {};
  onSelect: () => void = () => {};
  onMoveStart: (event: GestureEvent) => void = () => {};
  onMoveUpdate: (event: GestureEvent) => void = () => {};
  onMoveFinish: () => void = () => {};
  onInspect: () => void = () => {};
  onLongPressSelect: () => void = () => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  private liveFilter(): ColorFilter {
    return new ColorFilter(this.interactiveApplies()
      ? this.interactiveState.colorMatrix : this.liveColorMatrix);
  }

  private interactiveApplies(): boolean {
    return this.interactiveState.active && this.interactiveState.layerId === this.layer.id;
  }

  private displayedBrightness(): number {
    return this.interactiveApplies() ? this.interactiveState.brightness : this.liveBrightness;
  }

  private displayedContrast(): number {
    return this.interactiveApplies() ? this.interactiveState.contrast : this.liveContrast;
  }

  private displayedSaturation(): number {
    return this.interactiveApplies() ? this.interactiveState.saturation : this.liveSaturation;
  }

  private displayedBlur(): number {
    return this.interactiveApplies() ? this.interactiveState.blur : this.liveBlur;
  }

  private displayedGlow(): number {
    return this.interactiveApplies() ? this.interactiveState.glow : this.glow;
  }

  private displayedHighlightBloom(): number {
    return this.interactiveApplies() ? this.interactiveState.highlightBloom : this.highlightBloom;
  }

  private displayedGradientSmoothing(): number {
    return this.interactiveApplies() ? this.interactiveState.gradientSmoothing : this.gradientSmoothing;
  }

  private glowProxyVisible(): boolean {
    return this.interactiveApplies() && this.interactiveState.glow > 0;
  }

  private highlightBloomProxyVisible(): boolean {
    return this.interactiveApplies() && this.interactiveState.highlightBloom > 0;
  }

  private gradientSmoothingProxyVisible(): boolean {
    return this.interactiveApplies() && this.interactiveState.gradientSmoothing > 0;
  }

  private displayedX(): number {
    return this.interactiveApplies() ? this.interactiveState.x : this.layer.x;
  }

  private displayedY(): number {
    return this.interactiveApplies() ? this.interactiveState.y : this.layer.y;
  }

  private displayedScaleX(): number {
    return this.interactiveApplies() ? this.interactiveState.scaleX : this.layer.scaleX;
  }

  private displayedScaleY(): number {
    return this.interactiveApplies() ? this.interactiveState.scaleY : this.layer.scaleY;
  }

  private displayedRotation(): number {
    return this.interactiveApplies() ? this.interactiveState.rotation : this.layer.rotation;
  }

  private exactPreviewSource(): image.PixelMap | ResourceStr {
    return this.exactPreviewPixelMap === undefined ? this.exactPreviewUri : this.exactPreviewPixelMap;
  }

  private exactFrameWidth(): number {
    if (this.exactPreviewWidth <= 0 || this.exactPreviewHeight <= 0) return this.layer.width;
    const sourceAspect = this.exactPreviewWidth / this.exactPreviewHeight;
    const layerAspect = this.layer.width / Math.max(1, this.layer.height);
    return sourceAspect >= layerAspect ? this.layer.width : this.layer.height * sourceAspect;
  }

  private exactFrameHeight(): number {
    if (this.exactPreviewWidth <= 0 || this.exactPreviewHeight <= 0) return this.layer.height;
    const sourceAspect = this.exactPreviewWidth / this.exactPreviewHeight;
    const layerAspect = this.layer.width / Math.max(1, this.layer.height);
    return sourceAspect >= layerAspect ? this.layer.width / sourceAspect : this.layer.height;
  }

  private exactFrameX(): number { return (this.layer.width - this.exactFrameWidth()) / 2; }
  private exactFrameY(): number { return (this.layer.height - this.exactFrameHeight()) / 2; }

  private proxySourceWidth(): number {
    return this.cropSourceAspect >= this.layer.width / Math.max(1, this.layer.height)
      ? this.layer.width : this.layer.height * this.cropSourceAspect;
  }

  private proxySourceHeight(): number {
    return this.cropSourceAspect >= this.layer.width / Math.max(1, this.layer.height)
      ? this.layer.width / this.cropSourceAspect : this.layer.height;
  }

  private proxyFrameWidth(): number {
    const aspect = this.cropSourceAspect * Math.max(0.04, 1 - this.cropLeft - this.cropRight) /
      Math.max(0.04, 1 - this.cropTop - this.cropBottom);
    return aspect >= this.layer.width / Math.max(1, this.layer.height)
      ? this.layer.width : this.layer.height * aspect;
  }

  private proxyFrameHeight(): number {
    const aspect = this.cropSourceAspect * Math.max(0.04, 1 - this.cropLeft - this.cropRight) /
      Math.max(0.04, 1 - this.cropTop - this.cropBottom);
    return aspect >= this.layer.width / Math.max(1, this.layer.height)
      ? this.layer.width / aspect : this.layer.height;
  }

  private proxyScale(): number {
    const croppedWidth = this.proxySourceWidth() * Math.max(0.04, 1 - this.cropLeft - this.cropRight);
    return this.proxyFrameWidth() / Math.max(1, croppedWidth);
  }

  @Builder
  private cropProxyContent() {
    Stack({ alignContent: Alignment.TopStart }) {
      Image(this.cropProxyUri)
        .width(this.proxySourceWidth() * this.proxyScale())
        .height(this.proxySourceHeight() * this.proxyScale()).objectFit(ImageFit.Fill)
        .interpolation(ImageInterpolation.High).syncLoad(true)
        .brightness(this.displayedBrightness()).contrast(this.displayedContrast())
        .saturate(this.displayedSaturation()).colorFilter(this.liveFilter()).blur(this.displayedBlur())
        .position({
          x: -this.cropLeft * this.proxySourceWidth() * this.proxyScale(),
          y: -this.cropTop * this.proxySourceHeight() * this.proxyScale()
        })
    }
    .width(this.proxyFrameWidth()).height(this.proxyFrameHeight()).clip(true)
    .position({
      x: (this.layer.width - this.proxyFrameWidth()) / 2,
      y: (this.layer.height - this.proxyFrameHeight()) / 2
    })
    // 裁切代理常驻并预热；应用裁切只切换透明度和 GPU 几何，不在点击后创建/解码新图像节点。
    .opacity(this.showCropProxy && !this.showExactPreview ? 1 : 0)
    .hitTestBehavior(HitTestMode.Transparent)
  }

  @Builder
  private imageContent() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 底图常驻，滑动阶段用 GPU 系数立即反馈；精确帧发布时不会先卸载底图。
      Image(this.basePreviewUri)
        .width(900).height(600).objectFit(ImageFit.Contain).interpolation(ImageInterpolation.High).syncLoad(true)
        .brightness(this.displayedBrightness()).contrast(this.displayedContrast())
        .saturate(this.displayedSaturation()).colorFilter(this.liveFilter()).blur(this.displayedBlur())
        .backgroundColor(Color.Transparent).opacity(this.showExactPreview || this.showCropProxy ? 0 : 1)
        .position({ x: -(900 - this.layer.width) / 2, y: -(600 - this.layer.height) / 2 })

      this.cropProxyContent()

      // 精确帧在发布前已经完整生成；轻量代理常驻，换帧时不会先回退到完整原图。
      Image(this.exactPreviewSource())
        .width(this.exactFrameWidth()).height(this.exactFrameHeight()).objectFit(ImageFit.Fill)
        .interpolation(ImageInterpolation.High)
        // 精确源是已完成的有界帧；同步挂接且不用原图占位，防止重建节点时先闪回未调整图。
        .syncLoad(true)
        // 拖动阶段如果已有精确帧，就在该帧上叠加相对 GPU 增量；不再先闪回原始代理。
        .brightness(this.displayedBrightness()).contrast(this.displayedContrast())
        .saturate(this.displayedSaturation()).colorFilter(this.liveFilter()).blur(this.displayedBlur())
        .backgroundColor(Color.Transparent).opacity(this.showExactPreview ? 1 : 0)
        .position({ x: this.exactFrameX(), y: this.exactFrameY() })

      Image(this.exactPreviewSource())
        .width(this.exactFrameWidth()).height(this.exactFrameHeight()).objectFit(ImageFit.Fill)
        .alt(this.basePreviewUri).syncLoad(false)
        .brightness(this.displayedBrightness()).contrast(this.displayedContrast())
        .saturate(this.displayedSaturation())
        .colorFilter(this.liveFilter()).backgroundColor(Color.Transparent)
        .blur(1 + this.displayedGlow() * 0.1).opacity(Math.min(0.42, this.displayedGlow() / 240))
        .visibility(this.glowProxyVisible() ? Visibility.Visible : Visibility.None)
        .blendMode(BlendMode.SCREEN)
        .position({ x: this.exactFrameX(), y: this.exactFrameY() })

      Image(this.exactPreviewSource())
        .width(this.exactFrameWidth()).height(this.exactFrameHeight()).objectFit(ImageFit.Fill)
        .alt(this.basePreviewUri).syncLoad(false)
        .brightness(this.displayedBrightness()).contrast(this.displayedContrast())
        .saturate(this.displayedSaturation())
        .colorFilter(this.liveFilter()).backgroundColor(Color.Transparent)
        .blur(2 + this.displayedHighlightBloom() * 0.08)
        .opacity(Math.min(0.3, this.displayedHighlightBloom() / 300))
        .visibility(this.highlightBloomProxyVisible() ? Visibility.Visible : Visibility.None)
        .blendMode(BlendMode.SCREEN)
        .position({ x: this.exactFrameX(), y: this.exactFrameY() })

      Image(this.exactPreviewSource())
        .width(this.exactFrameWidth()).height(this.exactFrameHeight()).objectFit(ImageFit.Fill)
        .alt(this.basePreviewUri).syncLoad(false)
        .brightness(this.displayedBrightness()).contrast(this.displayedContrast())
        .saturate(this.displayedSaturation())
        .colorFilter(this.liveFilter()).backgroundColor(Color.Transparent)
        .blur(0.5 + this.displayedGradientSmoothing() * 0.025)
        .opacity(Math.min(0.2, this.displayedGradientSmoothing() / 500))
        .visibility(this.gradientSmoothingProxyVisible() ? Visibility.Visible : Visibility.None)
        .position({ x: this.exactFrameX(), y: this.exactFrameY() })
    }
    .width(this.layer.width).height(this.layer.height).clip(true)
  }

  @Builder
  private emptyContent() {
    Stack() {
      if (this.layer.type !== '空白图层') {
        Text(this.layer.name)
          .fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().accentText).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
          .backgroundColor(this.tokens().selectedTagBg).borderRadius(LUMEN_METRICS.radiusSm)
          .position({ x: 8, y: 8 })
      }
    }
    .width(this.layer.width).height(this.layer.height).backgroundColor(this.layer.color)
  }

  build() {
    if (this.layer.type === '背景') {
      Column()
        .width(this.layer.width).height(this.layer.height).backgroundColor(this.layer.color)
        .position({ x: this.layer.x, y: this.layer.y })
    } else {
      Stack() {
        if (this.layer.assetUri === '') this.emptyContent()
        else this.imageContent()
      }
      .width(this.layer.width).height(this.layer.height)
      .opacity(this.layer.opacity)
      .scale({ x: this.displayedScaleX(), y: this.displayedScaleY() })
      .rotate({ x: 0, y: 0, z: 1, angle: this.displayedRotation() })
      .blendMode(this.layerBlendMode)
      // 选中态由图层面板表达；画布不再绘制与竖图边缘不匹配的蓝框。
      .border({ width: 0, color: Color.Transparent })
      .position({ x: this.displayedX(), y: this.displayedY() })
      .onClick(() => this.onSelect())
    }
  }
}

/** 完整合成图像覆盖在画布上时，透明热区继续接收图层选择与拖动。 */
@Component
export struct LumenEditorLayerGestureOverlay {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop layer: EditorLayer;
  onMouseSelect: (event: MouseEvent) => void = () => {};
  onSelect: () => void = () => {};
  onMoveStart: (event: GestureEvent) => void = () => {};
  onMoveUpdate: (event: GestureEvent) => void = () => {};
  onMoveFinish: () => void = () => {};
  onInspect: () => void = () => {};
  onLongPressSelect: () => void = () => {};

  build() {
    Stack()
      .width(this.layer.width).height(this.layer.height)
      .backgroundColor('#01000000')
      .scale({ x: this.layer.scaleX, y: this.layer.scaleY })
      .rotate({ x: 0, y: 0, z: 1, angle: this.layer.rotation })
      .border({ width: 0, color: Color.Transparent })
      .position({ x: this.layer.x, y: this.layer.y })
      .onClick(() => this.onSelect())
  }
}

/**
 * 空文档入口直接呈现创作者最常用的起步动作。动作仍由页面控制器执行，组件不接触
 * 文件选择器或会话仓库；这样既保留分层，也避免用户必须先猜到右侧“图层 +”。
 */
@Component
export struct LumenEmptyCanvasHint {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop documentWidth: number = 0;
  @Prop documentHeight: number = 0;
  @Prop colorProfile: string = '';
  onImportImage: () => void = () => {};
  onAddText: () => void = () => {};
  onAddShape: () => void = () => {};
  onAddPixel: () => void = () => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  build() {
    Column({ space: LUMEN_METRICS.spaceSm }) {
      Text(lumenText('新建画布', this.language)).fontSize(LUMEN_METRICS.fontXl).fontWeight(FontWeight.Medium)
        .fontColor(this.tokens().textSecondary).maxLines(1)
      Text(lumenText(`${this.documentWidth} x ${this.documentHeight} · ${this.colorProfile}`, this.language))
        .fontSize(LUMEN_METRICS.fontMd).fontColor(this.tokens().textSecondary).maxLines(1)
      Text(lumenText('从“导入”开始，或添加空白图层组织画面。', this.language))
        .fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textTertiary).maxLines(1)
      Row({ space: 10 }) {
        Button({ type: ButtonType.Normal, stateEffect: true }) {
          Row({ space: 7 }) {
            LumenIcon({ name: 'folder', iconSize: 18, color: this.tokens().accentText })
            Text(lumenText('导入图片为图层', this.language)).fontSize(LUMEN_METRICS.fontSm)
              .fontColor(this.tokens().accentText)
          }
        }.height(48).padding({ left: 16, right: 16 }).borderRadius(10)
          .backgroundColor(this.tokens().accent).onClick(() => this.onImportImage())
        Button(lumenText('添加文字', this.language), { type: ButtonType.Normal, stateEffect: true })
          .height(48).padding({ left: 14, right: 14 }).fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.tokens().textSecondary).backgroundColor(this.tokens().control).borderRadius(10)
          .onClick(() => this.onAddText())
        Button(lumenText('添加形状', this.language), { type: ButtonType.Normal, stateEffect: true })
          .height(48).padding({ left: 14, right: 14 }).fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.tokens().textSecondary).backgroundColor(this.tokens().control).borderRadius(10)
          .onClick(() => this.onAddShape())
        Button(lumenText('透明图层', this.language), { type: ButtonType.Normal, stateEffect: true })
          .height(48).padding({ left: 14, right: 14 }).fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.tokens().textSecondary).backgroundColor(this.tokens().control).borderRadius(10)
          .onClick(() => this.onAddPixel())
      }.margin({ top: 8 })
    }
    .justifyContent(FlexAlign.Center).width('100%').height('100%')
  }
}

/** 保留动作菜单实现供未来复用；当前触屏版本不绑定右键入口。 */
@Component
export struct LumenEditorCanvasContextMenu {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop inspectorVisible: boolean = true;
  @Prop chromeVisible: boolean = true;
  @Prop hasSelectedLayer: boolean = false;
  @Prop hasWorkflowRecipe: boolean = false;
  @Prop canManualTakeover: boolean = false;
  @Prop canDeleteLayer: boolean = false;
  onFitCanvas: () => void = () => {};
  onZoomIn: () => void = () => {};
  onZoomOut: () => void = () => {};
  onToggleInspector: () => void = () => {};
  onToggleChrome: () => void = () => {};
  onOpenInspector: () => void = () => {};
  onManualTakeover: () => void = () => {};
  onReopenRecipe: () => void = () => {};
  onDuplicateLayer: () => void = () => {};
  onDeleteLayer: () => void = () => {};

  build() {
    Menu() {
      MenuItem({ content: lumenText('适合画布', this.language) }).onClick(() => this.onFitCanvas())
      MenuItem({ content: lumenText('放大画布', this.language) }).onClick(() => this.onZoomIn())
      MenuItem({ content: lumenText('缩小画布', this.language) }).onClick(() => this.onZoomOut())
      MenuItem({ content: lumenText(this.inspectorVisible ? '隐藏检查器' : '显示检查器', this.language) })
        .onClick(() => this.onToggleInspector())
      if (this.hasSelectedLayer) {
        MenuItem({ content: lumenText('打开所选图层检查器', this.language) })
          .onClick(() => this.onOpenInspector())
        if (this.hasWorkflowRecipe) {
          if (this.canManualTakeover) {
            MenuItem({ content: lumenText('进入手动接管', this.language) }).onClick(() => this.onManualTakeover())
          }
          MenuItem({ content: lumenText('重新打开合成配方', this.language) }).onClick(() => this.onReopenRecipe())
        }
        MenuItem({ content: lumenText('复制所选图层', this.language) })
          .onClick(() => this.onDuplicateLayer())
        MenuItem({ content: lumenText('删除所选图层', this.language) })
          .enabled(this.canDeleteLayer).onClick(() => this.onDeleteLayer())
      }
    }
  }
}

/** 页面预先计算好的图层展示快照；组件不读取会话服务或启动像素渲染。 */
export interface LumenEditorCanvasPresentation {
  layer: EditorLayer;
  basePreviewUri: string;
  exactPreviewUri: string;
  exactPreviewPixelMap?: image.PixelMap;
  exactPreviewFrameKey: string;
  exactPreviewWidth: number;
  exactPreviewHeight: number;
  showExactPreview: boolean;
  showCropProxy: boolean;
  cropProxyUri: string;
  cropSourceAspect: number;
  cropLeft: number;
  cropTop: number;
  cropRight: number;
  cropBottom: number;
  liveBrightness: number;
  liveContrast: number;
  liveSaturation: number;
  liveBlur: number;
  liveColorMatrix: number[];
  glow: number;
  highlightBloom: number;
  gradientSmoothing: number;
  layerBlendMode: string;
}

/** 画布表面的不可变展示快照，统一表达文档、视口和右键菜单可用性。 */
export interface LumenEditorCanvasSurfaceState {
  isDarkMode: boolean;
  presentations: LumenEditorCanvasPresentation[];
  compositePreviewUri: string;
  showCompositePreview: boolean;
  compositePreviewStale: boolean;
  requiresCompositePreview: boolean;
  previewPhase: string;
  previewMessage: string;
  awaitingCompositePreview: boolean;
  awaitingAdjustmentPreview: boolean;
  hasImportedAsset: boolean;
  documentWidth: number;
  documentHeight: number;
  documentFrameX: number;
  documentFrameY: number;
  documentFrameWidth: number;
  documentFrameHeight: number;
  colorProfile: string;
  fitScale: number;
  centerOffsetX: number;
  centerOffsetY: number;
  viewportZoom: number;
  viewportOffsetX: number;
  viewportOffsetY: number;
  inspectorVisible: boolean;
  chromeVisible: boolean;
  hasSelectedLayer: boolean;
  hasWorkflowRecipe: boolean;
  canManualTakeover: boolean;
  canDeleteLayer: boolean;
  showShadowClippingWarning: boolean;
  showHighlightClippingWarning: boolean;
  shadowClippingRatio: number;
  highlightClippingRatio: number;
  shadowClippingWarningUri: string;
  highlightClippingWarningUri: string;
  importBusy: boolean;
  importStage: string;
  importMessage: string;
  importCanCancel: boolean;
  importCanChooseWait: boolean;
  importCancelRequested: boolean;
  hasTransparentContent: boolean;
  cropEditing: boolean;
  cropLeft: number;
  cropTop: number;
  cropRight: number;
  cropBottom: number;
  cropSourceAspect: number;
  cropTargetAspect: number;
  cropImageX: number;
  cropImageY: number;
  cropImageWidth: number;
  cropImageHeight: number;
  maskEditing: boolean;
  maskLayer?: EditorLayer;
  maskUri: string;
  maskDensity: number;
  maskOverlayVisible: boolean;
  maskBusy: boolean;
  maskGradientMode: string;
  maskGradientActive: boolean;
  maskGradientStartX: number;
  maskGradientStartY: number;
  maskGradientEndX: number;
  maskGradientEndY: number;
}

/** 画布只上报语义动作，不直接依赖页面、会话服务或持久化实现。 */
export interface LumenEditorCanvasActions {
  onCanvasClick: () => void;
  onCanvasTouch: (event: TouchEvent) => void;
  onCanvasMouse: (event: MouseEvent) => void;
  onCanvasAxis: (event: AxisEvent) => void;
  onPanStart: (event: GestureEvent) => void;
  onPanUpdate: (event: GestureEvent) => void;
  onPanEnd: () => void;
  onPanCancel: () => void;
  onPinchStart: (event: GestureEvent, translateCenter: boolean) => void;
  onPinchUpdate: (event: GestureEvent) => void;
  onPinchEnd: () => void;
  onDoubleTap: () => void;
  onLayerMouseSelect: (layer: EditorLayer, event: MouseEvent) => void;
  onLayerSelect: (layer: EditorLayer) => void;
  onLayerMoveStart: (layer: EditorLayer, event: GestureEvent) => void;
  onLayerMoveUpdate: (layer: EditorLayer, event: GestureEvent) => void;
  onLayerMoveFinish: (layer: EditorLayer) => void;
  onLayerInspect: (layer: EditorLayer) => void;
  onLayerLongPress: (layer: EditorLayer) => void;
  onFitCanvas: () => void;
  onZoomIn: () => void;
  onZoomOut: () => void;
  onToggleInspector: () => void;
  onToggleChrome: () => void;
  onOpenInspector: () => void;
  onManualTakeover: () => void;
  onReopenRecipe: () => void;
  onDuplicateLayer: () => void;
  onDeleteLayer: () => void;
  onRetryPreview: () => void;
  onCancelPreview: () => void;
  onCancelImport: () => void;
  onContinueImport: () => void;
  onImportImageLayer: () => void;
  onAddTextLayer: () => void;
  onAddShapeLayer: () => void;
  onAddPixelLayer: () => void;
  onCropFrameChange: (left: number, top: number, right: number, bottom: number) => void;
  onCropFrameCommit: () => void;
  onMaskTouch: (event: TouchEvent) => void;
}

/** 蒙版编辑只在主画布追加覆盖层与手柄，不替换或复制原有图层渲染节点。 */
@Component
export struct LumenEditorMaskOverlay {
  @Prop isDarkMode: boolean = true;
  @Prop layer: EditorLayer;
  @Prop maskUri: string = '';
  @Prop maskDensity: number = 100;
  @Prop overlayVisible: boolean = true;
  @Prop busy: boolean = false;
  @Prop gradientMode: string = '';
  @Prop gradientActive: boolean = false;
  @Prop startX: number = 0.5;
  @Prop startY: number = 0;
  @Prop endX: number = 0.5;
  @Prop endY: number = 1;
  onMaskTouch: (event: TouchEvent) => void = (_event: TouchEvent): void => {};

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }
  private handleStartX(): number { return this.startX * this.layer.width; }
  private handleStartY(): number { return this.startY * this.layer.height; }
  private handleEndX(): number { return this.endX * this.layer.width; }
  private handleEndY(): number { return this.endY * this.layer.height; }
  private handleDistance(): number {
    const deltaX = this.handleEndX() - this.handleStartX();
    const deltaY = this.handleEndY() - this.handleStartY();
    return Math.sqrt(deltaX * deltaX + deltaY * deltaY);
  }
  private handleAngle(): number {
    return Math.atan2(this.handleEndY() - this.handleStartY(),
      this.handleEndX() - this.handleStartX()) * 180 / Math.PI;
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.overlayVisible && this.maskUri !== '') {
        Image(this.maskUri).width(this.layer.width).height(this.layer.height).objectFit(ImageFit.Fill)
          .opacity(0.46 * this.maskDensity / 100)
          .colorFilter(new ColorFilter([
            1, 0, 0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0, 1, 0
          ])).hitTestBehavior(HitTestMode.Transparent)
      }
      if (this.gradientMode !== '') {
        if (this.gradientMode === 'radial') {
          Column()
            .width(Math.max(2, Math.abs(this.handleEndX() - this.handleStartX()) * 2))
            .height(Math.max(2, Math.abs(this.handleEndY() - this.handleStartY()) * 2))
            .border({ width: 2, color: '#FFFFFFFF' }).borderRadius(999)
            .backgroundColor(Color.Transparent).position({
              x: this.handleStartX() - Math.abs(this.handleEndX() - this.handleStartX()),
              y: this.handleStartY() - Math.abs(this.handleEndY() - this.handleStartY())
            }).hitTestBehavior(HitTestMode.Transparent)
        } else {
          Column().width(Math.max(2, this.handleDistance())).height(2).backgroundColor('#FFFFFFFF')
            .position({
              x: (this.handleStartX() + this.handleEndX() - this.handleDistance()) / 2,
              y: (this.handleStartY() + this.handleEndY()) / 2 - 1
            }).rotate({ x: 0, y: 0, z: 1, angle: this.handleAngle() })
            .hitTestBehavior(HitTestMode.Transparent)
        }
        Circle().width(18).height(18).backgroundColor(this.tokens().accent)
          .border({ width: 3, color: '#FFFFFFFF' })
          .position({ x: this.handleStartX() - 9, y: this.handleStartY() - 9 })
          .hitTestBehavior(HitTestMode.Transparent)
        Circle().width(18).height(18)
          .backgroundColor(this.gradientActive ? '#FFFFFFFF' : this.tokens().accent)
          .border({ width: 3, color: this.gradientActive ? this.tokens().accent : '#FFFFFFFF' })
          .position({ x: this.handleEndX() - 9, y: this.handleEndY() - 9 })
          .hitTestBehavior(HitTestMode.Transparent)
      }
      Column().width(this.layer.width).height(this.layer.height).backgroundColor(Color.Transparent)
        .enabled(!this.busy).onTouch((event: TouchEvent) => this.onMaskTouch(event))
    }
    .width(this.layer.width).height(this.layer.height)
    .scale({ x: this.layer.scaleX, y: this.layer.scaleY })
    .rotate({ x: 0, y: 0, z: 1, angle: this.layer.rotation })
    .position({ x: this.layer.x, y: this.layer.y })
  }
}

/**
 * 编辑器画布表面统一拥有画布像素树、触控视口手势和桌面右键菜单。
 * 页面只传入不可变展示快照与语义回调，因此后续修改画布布局时无需进入 Index.ets
 * 理解 RAW、项目持久化或工作流执行细节。
 */
@Component
export struct LumenEditorCanvasSurface {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @ObjectLink interactiveState: EditorCanvasInteractiveState;
  @Prop state: LumenEditorCanvasSurfaceState;
  actions: LumenEditorCanvasActions = {
    onCanvasClick: (): void => {},
    onCanvasTouch: (_event: TouchEvent): void => {},
    onCanvasMouse: (_event: MouseEvent): void => {},
    onCanvasAxis: (_event: AxisEvent): void => {},
    onPanStart: (_event: GestureEvent): void => {},
    onPanUpdate: (_event: GestureEvent): void => {},
    onPanEnd: (): void => {},
    onPanCancel: (): void => {},
    onPinchStart: (_event: GestureEvent, _translateCenter: boolean): void => {},
    onPinchUpdate: (_event: GestureEvent): void => {},
    onPinchEnd: (): void => {},
    onDoubleTap: (): void => {},
    onLayerMouseSelect: (_layer: EditorLayer, _event: MouseEvent): void => {},
    onLayerSelect: (_layer: EditorLayer): void => {},
    onLayerMoveStart: (_layer: EditorLayer, _event: GestureEvent): void => {},
    onLayerMoveUpdate: (_layer: EditorLayer, _event: GestureEvent): void => {},
    onLayerMoveFinish: (_layer: EditorLayer): void => {},
    onLayerInspect: (_layer: EditorLayer): void => {},
    onLayerLongPress: (_layer: EditorLayer): void => {},
    onFitCanvas: (): void => {},
    onZoomIn: (): void => {},
    onZoomOut: (): void => {},
    onToggleInspector: (): void => {},
    onToggleChrome: (): void => {},
    onOpenInspector: (): void => {},
    onManualTakeover: (): void => {},
    onReopenRecipe: (): void => {},
    onDuplicateLayer: (): void => {},
    onDeleteLayer: (): void => {},
    onRetryPreview: (): void => {},
    onCancelPreview: (): void => {},
    onCancelImport: (): void => {},
    onContinueImport: (): void => {},
    onImportImageLayer: (): void => {},
    onAddTextLayer: (): void => {},
    onAddShapeLayer: (): void => {},
    onAddPixelLayer: (): void => {},
    onCropFrameChange: (_left: number, _top: number, _right: number, _bottom: number): void => {},
    onCropFrameCommit: (): void => {},
    onMaskTouch: (_event: TouchEvent): void => {}
  };

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.state.isDarkMode);
  }

  /** ArkUI 枚举只留在组件边界，页面和纯展示计算使用可持久化的字符串模式。 */
  private resolveLayerBlendMode(mode: string): BlendMode {
    if (mode === 'screen') return BlendMode.SCREEN;
    if (mode === 'multiply') return BlendMode.MULTIPLY;
    if (mode === 'overlay') return BlendMode.OVERLAY;
    if (mode === 'soft-light') return BlendMode.SOFT_LIGHT;
    if (mode === 'hard-light') return BlendMode.HARD_LIGHT;
    if (mode === 'color') return BlendMode.COLOR;
    if (mode === 'luminosity') return BlendMode.LUMINOSITY;
    return BlendMode.SRC_OVER;
  }

  @Builder
  private contextMenu() {
    LumenEditorCanvasContextMenu({
      inspectorVisible: this.state.inspectorVisible,
      chromeVisible: this.state.chromeVisible,
      hasSelectedLayer: this.state.hasSelectedLayer,
      hasWorkflowRecipe: this.state.hasWorkflowRecipe,
      canManualTakeover: this.state.canManualTakeover,
      canDeleteLayer: this.state.canDeleteLayer,
      onFitCanvas: (): void => this.actions.onFitCanvas(),
      onZoomIn: (): void => this.actions.onZoomIn(),
      onZoomOut: (): void => this.actions.onZoomOut(),
      onToggleInspector: (): void => this.actions.onToggleInspector(),
      onToggleChrome: (): void => this.actions.onToggleChrome(),
      onOpenInspector: (): void => this.actions.onOpenInspector(),
      onManualTakeover: (): void => this.actions.onManualTakeover(),
      onReopenRecipe: (): void => this.actions.onReopenRecipe(),
      onDuplicateLayer: (): void => this.actions.onDuplicateLayer(),
      onDeleteLayer: (): void => this.actions.onDeleteLayer()
    })
  }

  @Builder
  private layerGestures(presentation: LumenEditorCanvasPresentation) {
    LumenEditorLayerGestureOverlay({
      layer: presentation.layer,
      onMouseSelect: (event: MouseEvent): void => this.actions.onLayerMouseSelect(presentation.layer, event),
      onSelect: (): void => this.actions.onLayerSelect(presentation.layer),
      onMoveStart: (event: GestureEvent): void => this.actions.onLayerMoveStart(presentation.layer, event),
      onMoveUpdate: (event: GestureEvent): void => this.actions.onLayerMoveUpdate(presentation.layer, event),
      onMoveFinish: (): void => this.actions.onLayerMoveFinish(presentation.layer),
      onInspect: (): void => this.actions.onLayerInspect(presentation.layer),
      onLongPressSelect: (): void => this.actions.onLayerLongPress(presentation.layer)
    })
  }

  @Builder
  private canvasLayer(presentation: LumenEditorCanvasPresentation) {
    LumenEditorCanvasLayer({
      interactiveState: this.interactiveState,
      isDarkMode: this.state.isDarkMode,
      layer: presentation.layer,
      basePreviewUri: presentation.basePreviewUri,
      exactPreviewUri: presentation.exactPreviewUri,
      exactPreviewPixelMap: presentation.exactPreviewPixelMap,
      exactPreviewFrameKey: presentation.exactPreviewFrameKey,
      exactPreviewWidth: presentation.exactPreviewWidth,
      exactPreviewHeight: presentation.exactPreviewHeight,
      // 裁切框必须覆盖未裁切的完整画面；否则已生成的几何帧会被再次缩放，框与像素不再同坐标。
      showExactPreview: presentation.showExactPreview && !this.state.cropEditing,
      showCropProxy: presentation.showCropProxy && !this.state.cropEditing,
      cropProxyUri: presentation.cropProxyUri,
      cropSourceAspect: presentation.cropSourceAspect,
      cropLeft: presentation.cropLeft,
      cropTop: presentation.cropTop,
      cropRight: presentation.cropRight,
      cropBottom: presentation.cropBottom,
      liveBrightness: presentation.liveBrightness,
      liveContrast: presentation.liveContrast,
      liveSaturation: presentation.liveSaturation,
      liveBlur: presentation.liveBlur,
      liveColorMatrix: presentation.liveColorMatrix,
      glow: presentation.glow,
      highlightBloom: presentation.highlightBloom,
      gradientSmoothing: presentation.gradientSmoothing,
      layerBlendMode: this.resolveLayerBlendMode(presentation.layerBlendMode),
      onMouseSelect: (event: MouseEvent): void => this.actions.onLayerMouseSelect(presentation.layer, event),
      onSelect: (): void => this.actions.onLayerSelect(presentation.layer),
      onMoveStart: (event: GestureEvent): void => this.actions.onLayerMoveStart(presentation.layer, event),
      onMoveUpdate: (event: GestureEvent): void => this.actions.onLayerMoveUpdate(presentation.layer, event),
      onMoveFinish: (): void => this.actions.onLayerMoveFinish(presentation.layer),
      onInspect: (): void => this.actions.onLayerInspect(presentation.layer),
      onLongPressSelect: (): void => this.actions.onLayerLongPress(presentation.layer)
    })
  }

  @Builder
  private canvasContent() {
    Stack({ alignContent: Alignment.TopStart }) {
      Stack() {
        if (this.state.hasTransparentContent) {
          // 棋盘格与合成结果共用同一份文档矩形；铺满 900×600 会让非 3:2 文档的
          // 信箱留白也显示为“透明内容”。
          Image($r('app.media.lumen_checkerboard'))
            .width(this.state.documentFrameWidth).height(this.state.documentFrameHeight)
            .objectFit(ImageFit.Fill).syncLoad(true).hitTestBehavior(HitTestMode.Transparent)
            .position({ x: this.state.documentFrameX, y: this.state.documentFrameY })
        }
        if (this.state.showCompositePreview) {
          // 合成栅格已按文档比例编码，这里只做等比放置，不再拉伸到 3:2 工作区。
          Image(this.state.compositePreviewUri)
            .width(this.state.documentFrameWidth).height(this.state.documentFrameHeight)
            .objectFit(ImageFit.Fill).syncLoad(true)
            .position({ x: this.state.documentFrameX, y: this.state.documentFrameY })

          if (this.state.compositePreviewStale) {
            Row({ space: 6 }) {
              LoadingProgress().width(13).height(13).color('#FFFFFF')
              Text(lumenText('正在更新合成', this.language)).fontSize(10).fontColor('#FFFFFF')
            }
            .padding({ left: 9, right: 9, top: 6, bottom: 6 })
            .borderRadius(10).backgroundColor('#99000000').position({ x: 12, y: 12 })
          }

          ForEach(this.state.presentations, (item: LumenEditorCanvasPresentation) => {
            if (item.layer.type !== '背景') this.layerGestures(item)
          }, (item: LumenEditorCanvasPresentation) => `hit-${item.layer.id}`)
        } else if (this.state.awaitingCompositePreview) {
          Column({ space: 10 }) {
            LoadingProgress().width(28).height(28).color(this.tokens().accent)
            Text(lumenText(this.state.previewMessage === '' ? '正在生成合成预览' : this.state.previewMessage, this.language))
              .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textSecondary)
            Button(lumenText('取消', this.language), { type: ButtonType.Normal })
              .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textSecondary)
              .height(48).padding({ left: 14, right: 14 }).borderRadius(10)
              .backgroundColor(this.tokens().control)
              .onClick(() => this.actions.onCancelPreview())
          }
          .width(900).height(600).justifyContent(FlexAlign.Center)
        } else {
          // 图层节点必须常驻：完成帧只更新 Image 的 PixelMap 属性，不卸载整个子树。
          // 若把 frameKey 放进 ForEach 键，ArkUI 会先移除旧纹理再挂接新纹理，
          // 真机上会出现一帧空白画布。精确帧自身已带 frameKey，属性变更依然会刷新图像源。
          ForEach(this.state.presentations, (item: LumenEditorCanvasPresentation) => {
            this.canvasLayer(item)
          }, (item: LumenEditorCanvasPresentation): string => item.layer.id)
        }

        if (this.state.awaitingAdjustmentPreview) {
          Row({ space: 6 }) {
            LoadingProgress().width(13).height(13).color('#FFFFFF')
            Text(lumenText('正在生成高清预览', this.language)).fontSize(10).fontColor('#FFFFFF')
          }
          .padding({ left: 9, right: 9, top: 6, bottom: 6 })
          .borderRadius(10).backgroundColor('#99000000').position({ x: 12, y: 12 })
          .hitTestBehavior(HitTestMode.Transparent)
        }

        if (this.state.showShadowClippingWarning || this.state.showHighlightClippingWarning) {
          if (this.state.showShadowClippingWarning && this.state.shadowClippingWarningUri !== '') {
            Image(this.state.shadowClippingWarningUri)
              .width(this.state.documentFrameWidth).height(this.state.documentFrameHeight).objectFit(ImageFit.Fill)
              .position({ x: this.state.documentFrameX, y: this.state.documentFrameY })
              .syncLoad(true).hitTestBehavior(HitTestMode.Transparent)
          }
          if (this.state.showHighlightClippingWarning && this.state.highlightClippingWarningUri !== '') {
            Image(this.state.highlightClippingWarningUri)
              .width(this.state.documentFrameWidth).height(this.state.documentFrameHeight).objectFit(ImageFit.Fill)
              .position({ x: this.state.documentFrameX, y: this.state.documentFrameY })
              .syncLoad(true).hitTestBehavior(HitTestMode.Transparent)
          }
          Column().width(this.state.documentFrameWidth).height(this.state.documentFrameHeight).border({
            width: 3,
            color: this.state.showHighlightClippingWarning ? '#FFE14B5A' : '#FF4A8FDF'
          }).position({ x: this.state.documentFrameX, y: this.state.documentFrameY })
            .hitTestBehavior(HitTestMode.Transparent)
          Column({ space: 6 }) {
            if (this.state.showHighlightClippingWarning) {
              Text(lumenText(`▲ 高光警告 ${(this.state.highlightClippingRatio * 100).toFixed(1)}%`, this.language))
                .fontSize(12).fontColor('#FFFFFFFF').padding({ left: 9, right: 9, top: 6, bottom: 6 })
                .borderRadius(8).backgroundColor('#CC9B2634')
            }
            if (this.state.showShadowClippingWarning) {
              Text(lumenText(`▼ 阴影警告 ${(this.state.shadowClippingRatio * 100).toFixed(1)}%`, this.language))
                .fontSize(12).fontColor('#FFFFFFFF').padding({ left: 9, right: 9, top: 6, bottom: 6 })
                .borderRadius(8).backgroundColor('#CC24558E')
            }
          }.position({ x: 12, y: this.state.compositePreviewStale ? 54 : 12 })
            .hitTestBehavior(HitTestMode.Transparent)
        }

        if (!this.state.hasImportedAsset) {
          LumenEmptyCanvasHint({
            isDarkMode: this.state.isDarkMode,
            documentWidth: this.state.documentWidth,
            documentHeight: this.state.documentHeight,
            colorProfile: this.state.colorProfile,
            onImportImage: (): void => this.actions.onImportImageLayer(),
            onAddText: (): void => this.actions.onAddTextLayer(),
            onAddShape: (): void => this.actions.onAddShapeLayer(),
            onAddPixel: (): void => this.actions.onAddPixelLayer()
          })
        }

        if (this.state.importBusy && this.state.importStage !== '') {
          Column({ space: 10 }) {
            if (!this.state.importCancelRequested) {
              LoadingProgress().width(28).height(28).color(this.tokens().accent)
            }
            Text(lumenText(this.state.importCancelRequested ? '正在取消导入' : this.state.importStage, this.language))
              .fontSize(LUMEN_METRICS.fontMd).fontWeight(FontWeight.Medium)
              .fontColor(this.tokens().textPrimary)
            Text(lumenText(this.state.importMessage, this.language)).fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.tokens().textSecondary).textAlign(TextAlign.Center).maxLines(3)
            if (this.state.importCanChooseWait) {
              Button(lumenText('继续等待', this.language), { type: ButtonType.Normal }).height(48).padding({ left: 20, right: 20 })
                .fontColor('#FFFFFF').backgroundColor(this.tokens().accent).borderRadius(10)
                .onClick(() => this.actions.onContinueImport())
            }
            if (this.state.importCanCancel) {
              Button(lumenText(this.state.importCanChooseWait ? '取消并返回' : '取消', this.language), { type: ButtonType.Normal })
                .height(48).padding({ left: 20, right: 20 }).fontColor(this.tokens().textSecondary)
                .backgroundColor(this.tokens().control).borderRadius(10)
                .onClick(() => this.actions.onCancelImport())
            }
          }.width(360).padding(22).borderRadius(16).backgroundColor(this.tokens().panelElevated)
            .border({ width: 1, color: this.tokens().border }).position({ x: 270, y: 190 })
        }

        if (this.state.requiresCompositePreview &&
          (this.state.previewPhase === 'failed' || this.state.previewPhase === 'cancelled')) {
          Column({ space: 8 }) {
            Text(lumenText(this.state.previewPhase === 'failed' ? '预览未完成' : '预览已取消', this.language))
              .fontSize(LUMEN_METRICS.fontMd).fontWeight(FontWeight.Medium)
              .fontColor(this.tokens().textPrimary)
            Text(lumenText(this.state.previewMessage === '' ? '暂时无法生成合成预览' : this.state.previewMessage, this.language))
              .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textSecondary)
              .textAlign(TextAlign.Center).constraintSize({ maxWidth: 320 }).maxLines(3)
            Button(lumenText('重试', this.language), { type: ButtonType.Normal })
              .fontSize(LUMEN_METRICS.fontSm).fontColor('#FFFFFF')
              .height(48).padding({ left: 20, right: 20 }).borderRadius(12)
              .backgroundColor(this.tokens().accent)
              .onClick(() => this.actions.onRetryPreview())
          }
          .padding(18).borderRadius(16).backgroundColor(this.tokens().panelElevated)
          .border({ width: 1, color: this.tokens().border })
          .position({ x: 280, y: 210 })
        }

        if (this.state.cropEditing && this.state.hasImportedAsset) {
          LumenEditorCropOverlay({
            leftMargin: this.state.cropLeft,
            topMargin: this.state.cropTop,
            rightMargin: this.state.cropRight,
            bottomMargin: this.state.cropBottom,
            contentWidth: this.state.cropImageWidth,
            contentHeight: this.state.cropImageHeight,
            interactionScale: this.state.fitScale * this.state.viewportZoom,
            sourceAspect: this.state.cropSourceAspect,
            targetAspect: this.state.cropTargetAspect,
            onFrameChange: (left: number, top: number, right: number, bottom: number): void =>
              this.actions.onCropFrameChange(left, top, right, bottom),
            onFrameCommit: (): void => this.actions.onCropFrameCommit()
          })
          .position({ x: this.state.cropImageX, y: this.state.cropImageY })
        }
        if (this.state.maskEditing && this.state.maskLayer !== undefined) {
          LumenEditorMaskOverlay({
            isDarkMode: this.state.isDarkMode,
            layer: this.state.maskLayer,
            maskUri: this.state.maskUri,
            maskDensity: this.state.maskDensity,
            overlayVisible: this.state.maskOverlayVisible,
            busy: this.state.maskBusy,
            gradientMode: this.state.maskGradientMode,
            gradientActive: this.state.maskGradientActive,
            startX: this.state.maskGradientStartX,
            startY: this.state.maskGradientStartY,
            endX: this.state.maskGradientEndX,
            endY: this.state.maskGradientEndY,
            onMaskTouch: (event: TouchEvent): void => this.actions.onMaskTouch(event)
          })
        }
      }
      .width(900).height(600).backgroundColor(this.tokens().canvas)
      .scale({ x: this.state.fitScale * this.state.viewportZoom, y: this.state.fitScale * this.state.viewportZoom })
      .translate({
        x: this.state.centerOffsetX + this.state.viewportOffsetX,
        y: this.state.centerOffsetY + this.state.viewportOffsetY
      })
    }
    .width(900).height(600)
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      this.canvasContent()
    }
    .width('100%').layoutWeight(1).height('100%').zIndex(0)
    .backgroundColor(this.tokens().workspace)
    .onClick(() => this.actions.onCanvasClick())
    .onTouch((event: TouchEvent) => this.actions.onCanvasTouch(event))
    .gesture(
      GestureGroup(GestureMode.Parallel,
        // 浏览模式遵循系统照片应用：单指平移视口、双指缩放。图层变换仅由显式工具触发，
        // 避免普通浏览手势误改图层并把照片移出画布。
        PanGesture({ fingers: 1, direction: PanDirection.All })
          .onActionStart((event: GestureEvent) => { if (!this.state.cropEditing && !this.state.maskEditing) this.actions.onPanStart(event); })
          .onActionUpdate((event: GestureEvent) => { if (!this.state.cropEditing && !this.state.maskEditing) this.actions.onPanUpdate(event); })
          .onActionEnd(() => { if (!this.state.cropEditing && !this.state.maskEditing) this.actions.onPanEnd(); })
          .onActionCancel(() => { if (!this.state.cropEditing && !this.state.maskEditing) this.actions.onPanCancel(); }),
        PinchGesture({ fingers: 2, distance: 5 })
          .onActionStart((event: GestureEvent) => {
            if (!this.state.cropEditing) this.actions.onPinchStart(event, this.state.maskEditing);
          })
          .onActionUpdate((event: GestureEvent) => { if (!this.state.cropEditing) this.actions.onPinchUpdate(event); })
          .onActionEnd(() => { if (!this.state.cropEditing) this.actions.onPinchEnd(); }),
        TapGesture({ fingers: 1, count: 2 })
          .onAction(() => { if (!this.state.cropEditing && !this.state.maskEditing) this.actions.onDoubleTap(); })
      )
    )
  }
}
