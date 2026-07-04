import { M0_M1_SPIKES } from '../data/M0M1Spikes';
import {
  REQUIRED_HARMONY_API_LEVEL,
  TARGET_DEVICE_PROFILES,
  TARGET_DEVICE_TYPES
} from '../constants/NativePolicy';
import { ImportedAsset } from '../models/ImportedAsset';
import { LayerPreviewItem, RawExifItem, RawProbeResult } from '../models/M1SpikeResult';
import { SpikeTask } from '../models/SpikeTask';
import { ImportService } from '../services/import/ImportService';
import { ProjectFileService } from '../services/project/ProjectFileService';
import { RawProbeService } from '../services/raw/RawProbeService';
import { M1_LAYER_PREVIEW_ITEMS } from '../services/render/LayerSpikeData';

const EMPTY_IMPORTED_ASSET: ImportedAsset = {
  source: '文件',
  uri: '',
  fileName: '',
  extension: '',
  isRawCandidate: false,
  sizeText: '',
  sizeBytes: 0,
  modifiedTimeText: '',
  isOriginalPhoto: false
};

const EMPTY_RAW_RESULT: RawProbeResult = {
  status: '尚未探测 RAW',
  imageInfo: '尚未读取',
  previewStatus: '尚未生成',
  exifItems: []
};

@Entry
@Component
struct Index {
  @State private selectedTaskId: string = M0_M1_SPIKES[0].id;
  @State private importedAsset: ImportedAsset = EMPTY_IMPORTED_ASSET;
  @State private hasImportedAsset: boolean = false;
  @State private importMessage: string = '尚未导入文件';
  @State private activeImportAction: string = '';
  @State private rawProbeResult: RawProbeResult = EMPTY_RAW_RESULT;
  @State private rawProbeMessage: string = '导入 RAW 后点击探测';
  @State private rawImageInfoText: string = '尚未读取';
  @State private rawPreviewStatusText: string = '尚未生成';
  @State private rawProbeRevision: number = 0;
  @State private canvasScale: number = 1;
  @State private canvasOffsetX: number = 0;
  @State private canvasOffsetY: number = 0;
  @State private layerItems: LayerPreviewItem[] = M1_LAYER_PREVIEW_ITEMS;
  @State private layerProbeMessage: string = '10 个图层已载入，可切换显隐和透明度';
  @State private activeLayerId: string = M1_LAYER_PREVIEW_ITEMS[0].id;
  @State private layerRevision: number = 0;
  @State private projectMessage: string = '尚未保存项目 JSON';
  @State private projectVersionText: string = '尚未读取';
  @State private projectLayerCountText: string = '尚未读取';
  @State private projectPathText: string = '尚未读取';
  @State private projectImportedUriText: string = '尚未读取';
  private lastPanOffsetX: number = 0;
  private lastPanOffsetY: number = 0;

  private getSelectedTask(): SpikeTask {
    const matchedTasks: SpikeTask[] = M0_M1_SPIKES.filter((item: SpikeTask) => item.id === this.selectedTaskId);
    return matchedTasks.length > 0 ? matchedTasks[0] : M0_M1_SPIKES[0];
  }

  private async importFromPhotoLibrary(): Promise<void> {
    if (this.activeImportAction !== '') {
      this.importMessage = '当前已有导入任务，请先完成或取消';
      return;
    }

    this.activeImportAction = 'photo';
    this.hasImportedAsset = false;
    this.importMessage = '正在打开系统图库...';
    try {
      const asset = await ImportService.pickFromPhotoLibrary();
      this.handleImportResult(asset, '图库导入已取消');
    } catch (error) {
      this.importMessage = ImportService.formatImportError(error as Error);
    } finally {
      this.activeImportAction = '';
    }
  }

  private async importFromFilePicker(): Promise<void> {
    if (this.activeImportAction !== '') {
      this.importMessage = '当前已有导入任务，请先完成或取消';
      return;
    }

    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.importMessage = '导入失败：未获取到 UIAbilityContext';
      return;
    }

    this.activeImportAction = 'file';
    this.hasImportedAsset = false;
    this.importMessage = '正在打开文件选择器...';
    try {
      const asset = await ImportService.pickFromFile(hostContext);
      this.handleImportResult(asset, '文件导入已取消');
    } catch (error) {
      this.importMessage = ImportService.formatImportError(error as Error);
    } finally {
      this.activeImportAction = '';
    }
  }

  private handleImportResult(asset: ImportedAsset | undefined, cancelMessage: string): void {
    if (asset === undefined) {
      this.importMessage = cancelMessage;
      return;
    }

    this.importedAsset = asset;
    this.hasImportedAsset = true;
    this.importMessage = `${asset.source}导入成功：${asset.fileName}`;
    this.rawProbeMessage = asset.isRawCandidate ? 'RAW 已导入，可进入 M1-003 探测' : '图片已导入，可继续验证项目读写';
    this.rawProbeResult = EMPTY_RAW_RESULT;
    this.rawImageInfoText = '尚未读取';
    this.rawPreviewStatusText = '尚未生成';
    this.rawProbeRevision += 1;
    this.projectMessage = '已导入新文件，请重新保存项目 JSON';
    this.projectVersionText = '尚未读取';
    this.projectLayerCountText = '尚未读取';
    this.projectPathText = '尚未读取';
    this.projectImportedUriText = '尚未读取';
    this.selectedTaskId = 'M1-002';
  }

  private async runRawProbe(): Promise<void> {
    if (!this.hasImportedAsset) {
      this.rawProbeMessage = '请先通过图库或文件入口导入 RAW';
      return;
    }

    this.rawProbeMessage = '正在用 ImageKit 探测 RAW...';
    try {
      const result = await RawProbeService.probe(this.importedAsset);
      this.rawProbeResult = result;
      this.rawImageInfoText = result.imageInfo;
      this.rawPreviewStatusText = result.previewStatus;
      this.rawProbeMessage = result.status;
      this.rawProbeRevision += 1;
      this.selectedTaskId = 'M1-003';
    } catch (error) {
      this.rawProbeMessage = RawProbeService.formatError(error as Error);
    }
  }

  private resetCanvasProbe(): void {
    this.canvasScale = 1;
    this.canvasOffsetX = 0;
    this.canvasOffsetY = 0;
    this.lastPanOffsetX = 0;
    this.lastPanOffsetY = 0;
  }

  private zoomCanvas(delta: number): void {
    const nextScale = this.canvasScale + delta;
    this.canvasScale = Math.max(0.5, Math.min(3, nextScale));
    this.selectedTaskId = 'M1-004';
  }

  private updateLayerVisibility(layerId: string): void {
    let nextVisible: boolean = true;
    const layerName = this.getLayerName(layerId);
    this.layerItems = this.layerItems.map((layer: LayerPreviewItem) => {
      if (layer.id !== layerId) {
        return layer;
      }
      nextVisible = !layer.visible;
      return {
        id: layer.id,
        name: layer.name,
        visible: nextVisible,
        opacity: layer.opacity,
        color: layer.color,
        x: layer.x,
        y: layer.y,
        width: layer.width,
        height: layer.height
      };
    });
    this.activeLayerId = layerId;
    this.layerRevision += 1;
    this.layerProbeMessage = `${nextVisible ? '已显示' : '已隐藏'}：${layerName}`;
    this.selectedTaskId = 'M1-005';
  }

  private updateLayerOpacity(layerId: string, delta: number): void {
    let nextOpacity: number = 1;
    const layerName = this.getLayerName(layerId);
    this.layerItems = this.layerItems.map((layer: LayerPreviewItem) => {
      if (layer.id !== layerId) {
        return layer;
      }
      nextOpacity = Math.max(0.1, Math.min(1, layer.opacity + delta));
      return {
        id: layer.id,
        name: layer.name,
        visible: layer.visible,
        opacity: nextOpacity,
        color: layer.color,
        x: layer.x,
        y: layer.y,
        width: layer.width,
        height: layer.height
      };
    });
    this.activeLayerId = layerId;
    this.layerRevision += 1;
    this.layerProbeMessage = `${layerName} 不透明度：${Math.round(nextOpacity * 100)}%`;
    this.selectedTaskId = 'M1-005';
  }

  private getLayerName(layerId: string): string {
    const matchedLayers = this.layerItems.filter((layer: LayerPreviewItem) => layer.id === layerId);
    return matchedLayers.length > 0 ? matchedLayers[0].name : '未知图层';
  }

  private getLayerVisible(layerId: string): boolean {
    const matchedLayers = this.layerItems.filter((layer: LayerPreviewItem) => layer.id === layerId);
    return matchedLayers.length > 0 ? matchedLayers[0].visible : false;
  }

  private getLayerOpacityPercent(layerId: string): string {
    const matchedLayers = this.layerItems.filter((layer: LayerPreviewItem) => layer.id === layerId);
    if (matchedLayers.length === 0) {
      return '--';
    }
    return `${Math.round(matchedLayers[0].opacity * 100)}%`;
  }

  private selectLayer(layerId: string): void {
    this.activeLayerId = layerId;
    this.layerRevision += 1;
    this.layerProbeMessage = `当前操作图层：${this.getLayerName(layerId)}`;
    this.selectedTaskId = 'M1-005';
  }

  private getLayerRenderKey(layer: LayerPreviewItem): string {
    // ArkUI ForEach 会根据 key 复用子组件，M1 验收需要把显隐和透明度变化也纳入 key。
    const opacityValue = Math.round(layer.opacity * 100);
    const activeFlag = this.activeLayerId === layer.id ? 'active' : 'idle';
    return `${layer.id}-${layer.visible}-${opacityValue}-${activeFlag}-${this.layerRevision}`;
  }

  private runProjectRoundTrip(): void {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.projectMessage = '项目文件验证失败：未获取到 Context';
      return;
    }
    if (!this.hasImportedAsset) {
      this.projectMessage = '请先导入一张图片或 RAW，再保存项目 JSON';
      return;
    }

    try {
      const result = ProjectFileService.runRoundTrip(hostContext, this.importedAsset, this.layerItems);
      this.projectMessage = result.status;
      this.projectVersionText = result.documentVersion.toString();
      this.projectLayerCountText = result.layerCount.toString();
      this.projectPathText = result.path;
      this.projectImportedUriText = result.importedUri;
      this.selectedTaskId = 'M1-006';
    } catch (error) {
      this.projectMessage = ProjectFileService.formatError(error as Error);
    }
  }

  build() {
    Row() {
      Column({ space: 18 }) {
        this.header()
        this.actionBar()
        this.taskAndDetail()
      }
      .width('96%')
      .padding(32)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F1F5F9')
    .justifyContent(FlexAlign.Start)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

  @Builder
  private header() {
    Row() {
      Column({ space: 8 }) {
        Text('Lumen')
          .fontSize(40)
          .fontWeight(FontWeight.Bold)

        Text('M0 / M1 技术门禁启动台')
          .fontSize(18)
          .fontColor('#52606D')
      }
      .alignItems(HorizontalAlign.Start)

      Blank()

      Text(`API ${REQUIRED_HARMONY_API_LEVEL}+`)
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor('#0F172A')
        .padding({ left: 12, right: 12, top: 6, bottom: 6 })
        .borderRadius(6)
        .backgroundColor('#DFF6DD')
    }
    .width('100%')

    Row({ space: 8 }) {
      ForEach(TARGET_DEVICE_TYPES, (deviceType: string) => {
        Text(deviceType)
          .fontSize(12)
          .fontColor('#334155')
          .padding({ left: 10, right: 10, top: 4, bottom: 4 })
          .borderRadius(6)
          .backgroundColor('#E2E8F0')
      }, (deviceType: string) => deviceType)
    }

    Row({ space: 8 }) {
      ForEach(TARGET_DEVICE_PROFILES, (profile: string) => {
        Text(profile)
          .fontSize(12)
          .fontColor('#334155')
          .padding({ left: 10, right: 10, top: 4, bottom: 4 })
          .borderRadius(6)
          .backgroundColor('#E0F2FE')
      }, (profile: string) => profile)
    }
  }

  @Builder
  private actionBar() {
    Row({ space: 12 }) {
      Button('新建项目')
        .onClick(() => {
          this.runProjectRoundTrip();
        })

      Button('图库导入')
        .enabled(this.activeImportAction !== 'photo')
        .onClick(() => {
          this.importFromPhotoLibrary();
        })

      Button('文件 / RAW 导入')
        .enabled(this.activeImportAction !== 'file')
        .onClick(() => {
          this.importFromFilePicker();
        })

      Button('RAW / EXIF 探测')
        .onClick(() => {
          this.runRawProbe();
        })
    }
  }

  @Builder
  private taskAndDetail() {
    Row({ space: 20 }) {
      Column({ space: 10 }) {
        Text('门禁任务')
          .fontSize(20)
          .fontWeight(FontWeight.Bold)

        ForEach(M0_M1_SPIKES, (task: SpikeTask) => {
          Row() {
            Column({ space: 4 }) {
              Text(`${task.id} ${task.title}`)
                .fontSize(15)
                .fontWeight(FontWeight.Medium)

              Text(`${task.phase} · ${task.status}`)
                .fontSize(12)
                .fontColor('#64748B')
            }
            .alignItems(HorizontalAlign.Start)

            Blank()
          }
          .width('100%')
          .padding(12)
          .borderRadius(8)
          .backgroundColor(this.selectedTaskId === task.id ? '#E8F4FF' : '#FFFFFF')
          .onClick(() => {
            this.selectedTaskId = task.id;
          })
        }, (task: SpikeTask) => task.id)
      }
      .width('36%')
      .padding(16)
      .borderRadius(8)
      .backgroundColor('#F8FAFC')

      Column({ space: 14 }) {
        Text(this.getSelectedTask().title)
          .fontSize(24)
          .fontWeight(FontWeight.Bold)

        Text('请选择任务并执行对应真机验证。')
          .fontSize(14)
          .fontColor('#64748B')

        Divider()

        if (this.selectedTaskId === 'M1-003') {
          this.rawProbePanel()
        } else if (this.selectedTaskId === 'M1-004') {
          this.canvasProbePanel()
        } else if (this.selectedTaskId === 'M1-005') {
          this.layerProbePanel()
        } else if (this.selectedTaskId === 'M1-006') {
          this.projectProbePanel()
        } else {
          this.importProbePanel()
        }
      }
      .width('64%')
      .padding(20)
      .borderRadius(8)
      .backgroundColor('#FFFFFF')
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  private importProbePanel() {
    Text('导入验证')
      .fontSize(16)
      .fontWeight(FontWeight.Medium)

    Text(this.importMessage)
      .fontSize(14)
      .fontColor(this.hasImportedAsset ? '#166534' : '#64748B')

    if (this.hasImportedAsset) {
      Column({ space: 8 }) {
        this.importInfoRow('来源', this.importedAsset.source)
        this.importInfoRow('文件名', this.importedAsset.fileName)
        this.importInfoRow('扩展名', this.importedAsset.extension)
        this.importInfoRow('文件大小', this.importedAsset.sizeText)
        this.importInfoRow('修改时间', this.importedAsset.modifiedTimeText)
        this.importInfoRow('RAW 候选', this.importedAsset.isRawCandidate ? '是' : '否')
        this.importInfoRow('原图选择', this.importedAsset.isOriginalPhoto ? '是' : '否')
        this.importInfoRow('URI', this.importedAsset.uri)
      }
      .width('100%')
      .padding(12)
      .borderRadius(8)
      .backgroundColor('#F8FAFC')
    }
  }

  @Builder
  private rawProbePanel() {
    Row({ space: 12 }) {
      Button('执行 RAW / EXIF 探测')
        .onClick(() => {
          this.runRawProbe();
        })

      Text(this.rawProbeMessage)
        .fontSize(13)
        .fontColor('#166534')
    }

    Column({ space: 8 }) {
      Row({ space: 10 }) {
        Text('图像信息')
          .width(72)
          .fontSize(12)
          .fontColor('#64748B')

        Text(this.rawImageInfoText)
          .fontSize(12)
          .fontColor('#334155')
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }
      .width('100%')

      Row({ space: 10 }) {
        Text('预览状态')
          .width(72)
          .fontSize(12)
          .fontColor('#64748B')

        Text(this.rawPreviewStatusText)
          .fontSize(12)
          .fontColor('#334155')
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }
      .width('100%')

      ForEach(this.rawProbeResult.exifItems, (item: RawExifItem) => {
        this.importInfoRow(item.label, item.value)
      }, (item: RawExifItem) => `${item.label}-${item.value}-${this.rawProbeRevision}`)
    }
    .width('100%')
    .padding(12)
    .borderRadius(8)
    .backgroundColor('#F8FAFC')
  }

  @Builder
  private canvasProbePanel() {
    Row({ space: 10 }) {
      Button('-')
        .width(44)
        .onClick(() => {
          this.zoomCanvas(-0.1);
        })

      Text(`${this.canvasScale.toFixed(2)}x`)
        .fontSize(14)
        .fontColor('#334155')

      Button('+')
        .width(44)
        .onClick(() => {
          this.zoomCanvas(0.1);
        })

      Button('重置')
        .onClick(() => {
          this.resetCanvasProbe();
        })
    }

    Stack() {
      this.canvasPreviewContent()
    }
    .width('100%')
    .height(280)
    .borderRadius(8)
    .backgroundColor('#F8FAFC')
    .gesture(
      PanGesture({ fingers: 1, direction: PanDirection.All })
        .onActionStart(() => {
          this.lastPanOffsetX = 0;
          this.lastPanOffsetY = 0;
        })
        .onActionUpdate((event: GestureEvent) => {
          // GestureEvent 的 offset 是本次手势累计值，需要转成增量，否则画布会越拖越快。
          const deltaX = event.offsetX - this.lastPanOffsetX;
          const deltaY = event.offsetY - this.lastPanOffsetY;
          this.canvasOffsetX += deltaX;
          this.canvasOffsetY += deltaY;
          this.lastPanOffsetX = event.offsetX;
          this.lastPanOffsetY = event.offsetY;
          this.selectedTaskId = 'M1-004';
        })
        .onActionEnd(() => {
          this.lastPanOffsetX = 0;
          this.lastPanOffsetY = 0;
        })
    )
  }

  @Builder
  private canvasPreviewContent() {
    Stack() {
      if (this.hasImportedAsset && !this.importedAsset.isRawCandidate) {
        // 普通图片先走 ArkUI Image 预览，验证平移和缩放的交互链路。
        Image(this.importedAsset.uri)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
      } else {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('#BFDBFE')

        Text(this.hasImportedAsset ? 'RAW 需先完成解码预览' : '请先导入普通图片')
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor('#0F172A')
      }

      Text(`offset: ${this.canvasOffsetX.toFixed(0)}, ${this.canvasOffsetY.toFixed(0)}`)
        .fontSize(12)
        .fontColor('#475569')
        .padding(8)
        .backgroundColor('#FFFFFFCC')
        .borderRadius(6)
        .position({ x: 12, y: 12 })
    }
    .width(320)
    .height(210)
    .borderRadius(8)
    .clip(true)
    .backgroundColor('#E2E8F0')
    .scale({ x: this.canvasScale, y: this.canvasScale })
    .translate({ x: this.canvasOffsetX, y: this.canvasOffsetY })
  }

  @Builder
  private layerProbePanel() {
    Text(this.layerProbeMessage)
      .fontSize(14)
      .fontColor('#166534')

    Text('操作预期：隐藏/显示会让上方对应图层消失或恢复；淡化/加深会让对应图层变淡或变实。当前被操作图层会出现蓝色描边。')
      .fontSize(12)
      .fontColor('#64748B')

    this.activeLayerQuickControl()

    Row({ space: 14 }) {
      Stack() {
        ForEach(this.layerItems, (layer: LayerPreviewItem) => {
          if (layer.visible) {
            this.layerPreviewItem(layer)
          }
        }, (layer: LayerPreviewItem) => this.getLayerRenderKey(layer))
      }
      .width('56%')
      .height(336)
      .borderRadius(8)
      .backgroundColor('#F8FAFC')

      Scroll() {
        Column({ space: 8 }) {
          ForEach(this.layerItems, (layer: LayerPreviewItem) => {
            Row({ space: 8 }) {
              Button(layer.visible ? '隐藏图层' : '显示图层')
                .width(86)
                .onClick(() => {
                  this.updateLayerVisibility(layer.id);
                })

              Column({ space: 2 }) {
                Text(layer.name)
                  .fontSize(12)
                  .fontColor('#334155')

                Text(layer.visible ? '当前显示' : '当前隐藏')
                  .fontSize(10)
                  .fontColor(layer.visible ? '#15803D' : '#94A3B8')
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Button('淡化')
                .width(54)
                .onClick(() => {
                  this.updateLayerOpacity(layer.id, -0.1);
                })

              Text(`${Math.round(layer.opacity * 100)}%`)
                .fontSize(12)
                .fontColor('#64748B')
                .width(44)

              Button('加深')
                .width(54)
                .onClick(() => {
                  this.updateLayerOpacity(layer.id, 0.1);
                })
            }
            .width('100%')
            .padding(8)
            .borderRadius(8)
            .backgroundColor(this.activeLayerId === layer.id ? '#E0F2FE' : '#FFFFFF')
            .onClick(() => {
              this.selectLayer(layer.id);
            })
          }, (layer: LayerPreviewItem) => this.getLayerRenderKey(layer))
        }
        .width('100%')
      }
      .height(336)
      .layoutWeight(1)
      .padding(10)
      .borderRadius(8)
      .backgroundColor('#F8FAFC')
    }
    .width('100%')
  }

  @Builder
  private activeLayerQuickControl() {
    Row({ space: 10 }) {
      Column({ space: 2 }) {
        Text(`当前图层：${this.getLayerName(this.activeLayerId)}`)
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor('#0F172A')

        Text(`${this.getLayerVisible(this.activeLayerId) ? '显示' : '隐藏'} · ${this.getLayerOpacityPercent(this.activeLayerId)}`)
          .fontSize(10)
          .fontColor('#64748B')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Button(this.getLayerVisible(this.activeLayerId) ? '隐藏当前' : '显示当前')
        .width(84)
        .onClick(() => {
          this.updateLayerVisibility(this.activeLayerId);
        })

      Button('淡化当前')
        .width(78)
        .onClick(() => {
          this.updateLayerOpacity(this.activeLayerId, -0.1);
        })

      Button('加深当前')
        .width(78)
        .onClick(() => {
          this.updateLayerOpacity(this.activeLayerId, 0.1);
        })
    }
    .width('100%')
    .padding(10)
    .borderRadius(8)
    .backgroundColor('#E0F2FE')
  }

  @Builder
  private layerPreviewItem(layer: LayerPreviewItem) {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(layer.color)

      if (this.hasImportedAsset && !this.importedAsset.isRawCandidate) {
        // M1 用同一张导入图模拟 10 个图片图层，正式版会替换为独立图层资源。
        Image(this.importedAsset.uri)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
          .opacity(0.52)
      }

      Text(layer.name)
        .fontSize(10)
        .fontColor('#FFFFFF')
        .padding({ left: 6, right: 6, top: 3, bottom: 3 })
        .backgroundColor('#0F172ACC')
        .borderRadius(4)
        .position({ x: 8, y: 8 })

      if (this.activeLayerId === layer.id) {
        Text('当前操作')
          .fontSize(10)
          .fontColor('#0F172A')
          .padding({ left: 6, right: 6, top: 3, bottom: 3 })
          .backgroundColor('#BAE6FD')
          .borderRadius(4)
          .position({ x: 8, y: 32 })
      }
    }
    .width(layer.width)
    .height(layer.height)
    .borderRadius(8)
    .clip(true)
    .opacity(layer.opacity)
    .border({
      width: this.activeLayerId === layer.id ? 3 : 0,
      color: '#0284C7'
    })
    .position({ x: layer.x, y: layer.y })
    .onClick(() => {
      this.selectLayer(layer.id);
    })
  }

  @Builder
  private projectProbePanel() {
    Row({ space: 12 }) {
      Button('保存并读取项目 JSON')
        .onClick(() => {
          this.runProjectRoundTrip();
        })

      Text(this.projectMessage)
        .fontSize(13)
        .fontColor('#166534')
    }

    Column({ space: 8 }) {
      Row({ space: 10 }) {
        Text('版本')
          .width(72)
          .fontSize(12)
          .fontColor('#64748B')

        Text(this.projectVersionText)
          .fontSize(12)
          .fontColor('#334155')
          .layoutWeight(1)
      }
      .width('100%')

      Row({ space: 10 }) {
        Text('图层数')
          .width(72)
          .fontSize(12)
          .fontColor('#64748B')

        Text(this.projectLayerCountText)
          .fontSize(12)
          .fontColor('#334155')
          .layoutWeight(1)
      }
      .width('100%')

      Row({ space: 10 }) {
        Text('路径')
          .width(72)
          .fontSize(12)
          .fontColor('#64748B')

        Text(this.projectPathText)
          .fontSize(12)
          .fontColor('#334155')
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }
      .width('100%')

      Row({ space: 10 }) {
        Text('导入 URI')
          .width(72)
          .fontSize(12)
          .fontColor('#64748B')

        Text(this.projectImportedUriText)
          .fontSize(12)
          .fontColor('#334155')
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }
      .width('100%')
    }
    .width('100%')
    .padding(12)
    .borderRadius(8)
    .backgroundColor('#F8FAFC')
  }

  @Builder
  private importInfoRow(label: string, value: string) {
    Row({ space: 10 }) {
      Text(label)
        .width(72)
        .fontSize(12)
        .fontColor('#64748B')

      Text(value)
        .fontSize(12)
        .fontColor('#334155')
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
    }
    .width('100%')
  }
}
