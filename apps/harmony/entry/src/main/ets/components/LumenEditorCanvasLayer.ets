import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { EditorLayer } from '../models/EditorSession';

/**
 * 画布图层视图只负责像素节点常驻、GPU 交互预览和图层手势。
 * 精确预览的生成、会话更新与历史记录仍由页面协调器负责，避免组件依赖渲染 Service。
 */
@Component
export struct LumenEditorCanvasLayer {
  @Prop isDarkMode: boolean = true;
  @Prop layer: EditorLayer;
  @Prop basePreviewUri: string = '';
  @Prop exactPreviewUri: string = '';
  @Prop showExactPreview: boolean = false;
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
    return new ColorFilter(this.liveColorMatrix);
  }

  @Builder
  private imageContent() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 底图常驻，滑动阶段用 GPU 系数立即反馈；精确帧发布时不会先卸载底图。
      Image(this.basePreviewUri)
        .width(900).height(600).objectFit(ImageFit.Contain).syncLoad(true)
        .brightness(this.liveBrightness).contrast(this.liveContrast).saturate(this.liveSaturation)
        .colorFilter(this.liveFilter()).blur(this.liveBlur)
        .backgroundColor(Color.Transparent)
        .position({ x: -(900 - this.layer.width) / 2, y: -(600 - this.layer.height) / 2 })

      // 精确帧节点同样常驻；未就绪时透明并以底图作为 alt，避免切源白屏。
      Image(this.exactPreviewUri)
        .width(900).height(600).objectFit(ImageFit.Contain).alt(this.basePreviewUri).syncLoad(true)
        .backgroundColor(Color.Transparent).opacity(this.showExactPreview ? 1 : 0)
        .position({ x: -(900 - this.layer.width) / 2, y: -(600 - this.layer.height) / 2 })

      Image(this.exactPreviewUri)
        .width(900).height(600).objectFit(ImageFit.Contain).alt(this.basePreviewUri).syncLoad(true)
        .brightness(this.liveBrightness).contrast(this.liveContrast).saturate(this.liveSaturation)
        .colorFilter(this.liveFilter()).backgroundColor(Color.Transparent)
        .blur(1 + this.glow * 0.1).opacity(Math.min(0.42, this.glow / 240))
        .visibility(this.glow > 0 ? Visibility.Visible : Visibility.None)
        .blendMode(BlendMode.SCREEN)
        .position({ x: -(900 - this.layer.width) / 2, y: -(600 - this.layer.height) / 2 })

      Image(this.exactPreviewUri)
        .width(900).height(600).objectFit(ImageFit.Contain).alt(this.basePreviewUri).syncLoad(true)
        .brightness(this.liveBrightness).contrast(this.liveContrast).saturate(this.liveSaturation)
        .colorFilter(this.liveFilter()).backgroundColor(Color.Transparent)
        .blur(2 + this.highlightBloom * 0.08).opacity(Math.min(0.3, this.highlightBloom / 300))
        .visibility(this.highlightBloom > 0 ? Visibility.Visible : Visibility.None)
        .blendMode(BlendMode.SCREEN)
        .position({ x: -(900 - this.layer.width) / 2, y: -(600 - this.layer.height) / 2 })

      Image(this.exactPreviewUri)
        .width(900).height(600).objectFit(ImageFit.Contain).alt(this.basePreviewUri).syncLoad(true)
        .brightness(this.liveBrightness).contrast(this.liveContrast).saturate(this.liveSaturation)
        .colorFilter(this.liveFilter()).backgroundColor(Color.Transparent)
        .blur(0.5 + this.gradientSmoothing * 0.025)
        .opacity(Math.min(0.2, this.gradientSmoothing / 500))
        .visibility(this.gradientSmoothing > 0 ? Visibility.Visible : Visibility.None)
        .position({ x: -(900 - this.layer.width) / 2, y: -(600 - this.layer.height) / 2 })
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
      .scale({ x: this.layer.scaleX, y: this.layer.scaleY })
      .rotate({ x: 0, y: 0, z: 1, angle: this.layer.rotation })
      .blendMode(this.layerBlendMode)
      // 选中态由图层面板表达；画布不再绘制与竖图边缘不匹配的蓝框。
      .border({ width: 0, color: Color.Transparent })
      .position({ x: this.layer.x, y: this.layer.y })
      .onMouse((event: MouseEvent) => this.onMouseSelect(event))
      .onClick(() => this.onSelect())
      .priorityGesture(
        GestureGroup(GestureMode.Parallel,
          PanGesture({ fingers: 1, direction: PanDirection.All })
            .onActionStart((event: GestureEvent) => this.onMoveStart(event))
            .onActionUpdate((event: GestureEvent) => this.onMoveUpdate(event))
            .onActionEnd(() => this.onMoveFinish())
            .onActionCancel(() => this.onMoveFinish()),
          TapGesture({ fingers: 1, count: 2 }).onAction(() => this.onInspect()),
          LongPressGesture({ fingers: 1, repeat: false, duration: 420 })
            .onAction(() => this.onLongPressSelect())
        )
      )
    }
  }
}

/** 完整合成图像覆盖在画布上时，透明热区继续接收图层选择与拖动。 */
@Component
export struct LumenEditorLayerGestureOverlay {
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
      .onMouse((event: MouseEvent) => this.onMouseSelect(event))
      .onClick(() => this.onSelect())
      .priorityGesture(
        GestureGroup(GestureMode.Parallel,
          PanGesture({ fingers: 1, direction: PanDirection.All })
            .onActionStart((event: GestureEvent) => this.onMoveStart(event))
            .onActionUpdate((event: GestureEvent) => this.onMoveUpdate(event))
            .onActionEnd(() => this.onMoveFinish())
            .onActionCancel(() => this.onMoveFinish()),
          TapGesture({ fingers: 1, count: 2 }).onAction(() => this.onInspect()),
          LongPressGesture({ fingers: 1, repeat: false, duration: 420 })
            .onAction(() => this.onLongPressSelect())
        )
      )
  }
}

/** 空文档提示是纯展示组件，不包含导入或项目创建逻辑。 */
@Component
export struct LumenEmptyCanvasHint {
  @Prop isDarkMode: boolean = true;
  @Prop documentWidth: number = 0;
  @Prop documentHeight: number = 0;
  @Prop colorProfile: string = '';

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  build() {
    Column({ space: LUMEN_METRICS.spaceSm }) {
      Text('新建画布').fontSize(LUMEN_METRICS.fontXl).fontWeight(FontWeight.Medium)
        .fontColor(this.tokens().textSecondary).maxLines(1)
      Text(`${this.documentWidth} x ${this.documentHeight} · ${this.colorProfile}`)
        .fontSize(LUMEN_METRICS.fontMd).fontColor(this.tokens().textSecondary).maxLines(1)
      Text('从“导入”开始，或添加空白图层组织画面。')
        .fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textTertiary).maxLines(1)
    }
    .justifyContent(FlexAlign.Center).width('100%').height('100%')
  }
}

/** 桌面右键菜单只表达可用动作；页面继续负责权限判断之外的业务执行。 */
@Component
export struct LumenEditorCanvasContextMenu {
  @Prop inspectorVisible: boolean = true;
  @Prop chromeVisible: boolean = true;
  @Prop hasSelectedLayer: boolean = false;
  @Prop hasWorkflowRecipe: boolean = false;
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
      MenuItem({ content: '适合画布', labelInfo: 'Ctrl + 0' }).onClick(() => this.onFitCanvas())
      MenuItem({ content: '放大画布', labelInfo: 'Ctrl + +' }).onClick(() => this.onZoomIn())
      MenuItem({ content: '缩小画布', labelInfo: 'Ctrl + -' }).onClick(() => this.onZoomOut())
      MenuItem({ content: this.inspectorVisible ? '隐藏检查器' : '显示检查器', labelInfo: 'Tab' })
        .onClick(() => this.onToggleInspector())
      MenuItem({ content: this.chromeVisible ? '隐藏顶部栏' : '显示顶部栏', labelInfo: 'Ctrl + Shift + F' })
        .onClick(() => this.onToggleChrome())
      if (this.hasSelectedLayer) {
        MenuItem({ content: '打开所选图层检查器', labelInfo: '双击图层' })
          .onClick(() => this.onOpenInspector())
        if (this.hasWorkflowRecipe) {
          MenuItem({ content: '进入手动接管' }).onClick(() => this.onManualTakeover())
          MenuItem({ content: '重新打开合成配方' }).onClick(() => this.onReopenRecipe())
        }
        MenuItem({ content: '复制所选图层', labelInfo: 'Ctrl + D' })
          .onClick(() => this.onDuplicateLayer())
        MenuItem({ content: '删除所选图层', labelInfo: 'Delete' })
          .enabled(this.canDeleteLayer).onClick(() => this.onDeleteLayer())
      }
      MenuItem({ content: '滚轮平移 · Ctrl + 滚轮缩放', labelInfo: '空格 + 拖拽平移' })
        .enabled(false)
    }
  }
}

/** 页面预先计算好的图层展示快照；组件不读取会话服务或启动像素渲染。 */
export interface LumenEditorCanvasPresentation {
  layer: EditorLayer;
  basePreviewUri: string;
  exactPreviewUri: string;
  showExactPreview: boolean;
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
  awaitingCompositePreview: boolean;
  hasImportedAsset: boolean;
  documentWidth: number;
  documentHeight: number;
  colorProfile: string;
  fitScale: number;
  viewportZoom: number;
  viewportOffsetX: number;
  viewportOffsetY: number;
  inspectorVisible: boolean;
  chromeVisible: boolean;
  hasSelectedLayer: boolean;
  hasWorkflowRecipe: boolean;
  canDeleteLayer: boolean;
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
  onPinchStart: () => void;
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
}

/**
 * 编辑器画布表面统一拥有画布像素树、图层手势、双指视口手势和桌面右键菜单。
 * 页面只传入不可变展示快照与语义回调，因此后续修改画布布局时无需进入 Index.ets
 * 理解 RAW、项目持久化或工作流执行细节。
 */
@Component
export struct LumenEditorCanvasSurface {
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
    onPinchStart: (): void => {},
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
    onDeleteLayer: (): void => {}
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
  private canvasContent() {
    Stack({ alignContent: Alignment.TopStart }) {
      Stack() {
        if (this.state.showCompositePreview) {
          Image(this.state.compositePreviewUri)
            .width(900).height(600).objectFit(ImageFit.Fill).syncLoad(true)

          if (this.state.compositePreviewStale) {
            Row({ space: 6 }) {
              LoadingProgress().width(13).height(13).color('#FFFFFF')
              Text('正在更新合成').fontSize(10).fontColor('#FFFFFF')
            }
            .padding({ left: 9, right: 9, top: 6, bottom: 6 })
            .borderRadius(10).backgroundColor('#99000000').position({ x: 12, y: 12 })
          }

          ForEach(this.state.presentations, (item: LumenEditorCanvasPresentation) => {
            if (item.layer.type !== '背景') this.layerGestures(item)
          }, (item: LumenEditorCanvasPresentation) =>
            `hit-${item.layer.id}-${item.layer.x}-${item.layer.y}-${item.layer.width}-${item.layer.height}-` +
            `${item.layer.scaleX}-${item.layer.scaleY}-${item.layer.rotation}`)
        } else if (this.state.awaitingCompositePreview) {
          Column({ space: 10 }) {
            LoadingProgress().width(28).height(28).color(this.tokens().accent)
            Text('正在生成完整合成预览')
              .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textSecondary)
          }
          .width(900).height(600).justifyContent(FlexAlign.Center)
        } else {
          ForEach(this.state.presentations, (item: LumenEditorCanvasPresentation) => {
            LumenEditorCanvasLayer({
              isDarkMode: this.state.isDarkMode,
              layer: item.layer,
              basePreviewUri: item.basePreviewUri,
              exactPreviewUri: item.exactPreviewUri,
              showExactPreview: item.showExactPreview,
              liveBrightness: item.liveBrightness,
              liveContrast: item.liveContrast,
              liveSaturation: item.liveSaturation,
              liveBlur: item.liveBlur,
              liveColorMatrix: item.liveColorMatrix,
              glow: item.glow,
              highlightBloom: item.highlightBloom,
              gradientSmoothing: item.gradientSmoothing,
              layerBlendMode: this.resolveLayerBlendMode(item.layerBlendMode),
              onMouseSelect: (event: MouseEvent): void => this.actions.onLayerMouseSelect(item.layer, event),
              onSelect: (): void => this.actions.onLayerSelect(item.layer),
              onMoveStart: (event: GestureEvent): void => this.actions.onLayerMoveStart(item.layer, event),
              onMoveUpdate: (event: GestureEvent): void => this.actions.onLayerMoveUpdate(item.layer, event),
              onMoveFinish: (): void => this.actions.onLayerMoveFinish(item.layer),
              onInspect: (): void => this.actions.onLayerInspect(item.layer),
              onLongPressSelect: (): void => this.actions.onLayerLongPress(item.layer)
            })
          }, (item: LumenEditorCanvasPresentation) =>
            `${item.layer.id}-${item.layer.visible}-${item.layer.opacity}-${item.layer.x}-${item.layer.y}-` +
            `${item.layer.width}-${item.layer.height}-${item.layer.scaleX}-${item.layer.scaleY}-` +
            `${item.layer.rotation}-${item.layer.cropPercent}-${item.layer.parentGroupId}`)
        }

        if (!this.state.hasImportedAsset) {
          LumenEmptyCanvasHint({
            isDarkMode: this.state.isDarkMode,
            documentWidth: this.state.documentWidth,
            documentHeight: this.state.documentHeight,
            colorProfile: this.state.colorProfile
          })
        }
      }
      .width(900).height(600).backgroundColor(this.tokens().canvas)
      .scale({ x: this.state.fitScale * this.state.viewportZoom, y: this.state.fitScale * this.state.viewportZoom })
      .translate({ x: this.state.viewportOffsetX, y: this.state.viewportOffsetY })
    }
    .width(900).height(600)
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      this.canvasContent()
    }
    .width('100%').layoutWeight(1).height('100%').zIndex(0)
    .backgroundColor(this.tokens().canvas)
    .onClick(() => this.actions.onCanvasClick())
    .onTouch((event: TouchEvent) => this.actions.onCanvasTouch(event))
    .onMouse((event: MouseEvent) => this.actions.onCanvasMouse(event))
    .onAxisEvent((event: AxisEvent) => this.actions.onCanvasAxis(event))
    .bindContextMenu(this.contextMenu, ResponseType.RightClick)
    .gesture(
      GestureGroup(GestureMode.Parallel,
        PanGesture({ fingers: 2, direction: PanDirection.All })
          .onActionStart((event: GestureEvent) => this.actions.onPanStart(event))
          .onActionUpdate((event: GestureEvent) => this.actions.onPanUpdate(event))
          .onActionEnd(() => this.actions.onPanEnd())
          .onActionCancel(() => this.actions.onPanCancel()),
        PinchGesture({ fingers: 2, distance: 5 })
          .onActionStart(() => this.actions.onPinchStart())
          .onActionUpdate((event: GestureEvent) => this.actions.onPinchUpdate(event))
          .onActionEnd(() => this.actions.onPinchEnd()),
        TapGesture({ fingers: 1, count: 2 }).onAction(() => this.actions.onDoubleTap())
      )
    )
  }
}
