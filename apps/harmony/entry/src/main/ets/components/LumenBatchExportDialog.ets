import { lumenText } from '../constants/LumenI18n';
import { LumenIcon } from './LumenIcon';
import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { CanvasExportFormat } from '../models/CanvasExportContracts';
import { BatchExportItem, BatchExportQueue, BatchExportQueueStatus } from '../models/BatchExportContracts';
import { ProjectMetadata } from '../models/ProjectStorage';

export type LumenBatchExportQueueAction =
  'report' | 'run' | 'resume' | 'pause' | 'retry' | 'cancel' | 'delete';

/**
 * 批量导出的纯交互视图。
 *
 * 页面只把项目摘要、持久化队列和当前输出参数传进来；本组件负责列表布局、选择反馈
 * 与队列按钮的状态映射。选目录、创建队列、恢复队列和反馈失败项仍由 Index 编排，
 * 因而这里不会直接访问文件系统或仓库服务。新人修改界面时不需要理解导出执行器。
 */
@Component
export struct LumenBatchExportDialog {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop modalWidth: number = 900;
  @Prop modalHeight: number = 650;
  @Prop busy: boolean = false;
  @Prop message: string = '';
  @Prop projects: ProjectMetadata[] = [];
  @Prop selectedProjectIds: string[] = [];
  @Prop queues: BatchExportQueue[] = [];
  @Prop format: CanvasExportFormat = 'JPEG';
  @Prop quality: number = 95;
  @Prop transparentBackground: boolean = false;
  @Prop keepMetadata: boolean = true;
  onClose: () => void = (): void => {};
  onRefresh: () => void = (): void => {};
  onStart: () => void = (): void => {};
  onSelectedProjectIdsChange: (ids: string[]) => void = (_ids: string[]): void => {};
  onFormatChange: (format: CanvasExportFormat) => void = (_format: CanvasExportFormat): void => {};
  onQualityChange: (quality: number) => void = (_quality: number): void => {};
  onTransparentBackgroundChange: (enabled: boolean) => void = (_enabled: boolean): void => {};
  onKeepMetadataChange: (enabled: boolean) => void = (_enabled: boolean): void => {};
  onQueueAction: (action: LumenBatchExportQueueAction, queueId: string) => void =
    (_action: LumenBatchExportQueueAction, _queueId: string): void => {};

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }

  private projectSelected(projectId: string): boolean {
    return this.selectedProjectIds.indexOf(projectId) >= 0;
  }

  private queueFailures(queue: BatchExportQueue): BatchExportItem[] {
    return queue.items.filter((item: BatchExportItem) => item.status === 'failed');
  }

  private queueStatusLabel(status: BatchExportQueueStatus): string {
    switch (status) {
      case 'queued': return '等待开始';
      case 'running': return '正在导出';
      case 'pause-requested': return '正在暂停';
      case 'paused': return '已暂停';
      case 'cancel-requested': return '正在取消';
      case 'cancelled': return '已取消';
      case 'failed': return '部分失败';
      case 'succeeded': return '全部完成';
      default: return '等待处理';
    }
  }

  private toggleProject(projectId: string): void {
    const nextIds = this.selectedProjectIds.slice();
    const existingIndex = nextIds.indexOf(projectId);
    if (existingIndex >= 0) {
      nextIds.splice(existingIndex, 1);
    } else if (nextIds.length < 100) {
      nextIds.push(projectId);
    }
    this.onSelectedProjectIdsChange(nextIds);
  }

  private selectAllProjects(): void {
    const ids: string[] = [];
    for (let index = 0; index < this.projects.length && index < 100; index += 1) {
      ids.push(this.projects[index].projectId);
    }
    this.onSelectedProjectIdsChange(ids);
  }

  @Builder
  private choice(label: string, selected: boolean, action: () => void) {
    Button(lumenText(label, this.language)).layoutWeight(1).height(34).fontSize(LUMEN_METRICS.fontXs)
      .fontColor(selected ? this.tokens().accentText : this.tokens().textPrimary)
      .backgroundColor(selected ? this.tokens().accent : this.tokens().control)
      .borderRadius(10).onClick(() => action())
  }

  @Builder
  private ghost(label: string, action: () => void) {
    Button(lumenText(label, this.language)).height(34).padding({ left: 12, right: 12 }).fontSize(LUMEN_METRICS.fontXs)
      .fontColor(this.tokens().textPrimary).backgroundColor(this.tokens().control)
      .borderRadius(9).onClick(() => action())
  }

  @Builder
  private projectPicker() {
    Column({ space: 10 }) {
      Row() {
        Text(lumenText(`选择项目 · ${this.selectedProjectIds.length}`, this.language)).fontSize(LUMEN_METRICS.fontSm)
          .fontWeight(FontWeight.Medium).fontColor(this.tokens().textPrimary)
        Blank()
        Button(lumenText('全选', this.language)).height(30).fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.tokens().textSecondary).borderRadius(9).backgroundColor(this.tokens().control)
          .onClick(() => this.selectAllProjects())
      }.width('100%')
      Scroll() {
        Column({ space: 7 }) {
          if (this.projects.length === 0) {
            Text(lumenText('还没有可导出的已保存项目。', this.language)).width('100%').fontSize(LUMEN_METRICS.fontSm)
              .fontColor(this.tokens().textTertiary).padding({ top: 30, bottom: 30 })
              .textAlign(TextAlign.Center)
          }
          ForEach(this.projects, (project: ProjectMetadata) => {
            Row({ space: 10 }) {
              LumenIcon({
                name: this.projectSelected(project.projectId) ? 'mask' : 'layers', iconSize: 18,
                color: this.projectSelected(project.projectId) ? this.tokens().iconActive : this.tokens().icon
              })
              Column({ space: 2 }) {
                Text(project.name).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textPrimary)
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(lumenText(`${project.layerCount} 个图层 · ${project.isRaw ? '含 RAW' : '图像项目'}`, this.language))
                  .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            }
            .width('100%').height(52).padding({ left: 12, right: 12 }).borderRadius(10)
            .backgroundColor(this.projectSelected(project.projectId)
              ? this.tokens().layerRowActive : this.tokens().panelStrong)
            .onClick(() => this.toggleProject(project.projectId))
          }, (project: ProjectMetadata) => `${project.projectId}-${this.projectSelected(project.projectId)}`)
        }.width('100%').alignItems(HorizontalAlign.Start)
      }.width('100%').height(230).scrollBar(BarState.Off)
      this.outputSettings()
    }.width(330).alignItems(HorizontalAlign.Start)
  }

  @Builder
  private outputSettings() {
    Text(lumenText('输出设置', this.language)).width('100%').fontSize(LUMEN_METRICS.fontSm)
      .fontWeight(FontWeight.Medium).fontColor(this.tokens().textPrimary)
    Row({ space: 8 }) {
      this.choice('JPEG', this.format === 'JPEG', () => this.onFormatChange('JPEG'))
      this.choice('PNG', this.format === 'PNG', () => this.onFormatChange('PNG'))
      this.choice('TIFF', this.format === 'TIFF', () => this.onFormatChange('TIFF'))
    }.width('100%')
    if (this.format === 'JPEG') {
      Column({ space: 5 }) {
        Row() {
          Text(lumenText('JPEG 质量', this.language)).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textSecondary)
          Blank()
          Text(lumenText(`${Math.round(this.quality)}`, this.language)).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textPrimary)
        }.width('100%')
        Slider({ value: this.quality, min: 50, max: 100, step: 1 }).width('100%')
          .selectedColor(this.tokens().accent).onChange((value: number) => this.onQualityChange(value))
      }.width('100%')
    } else {
      Button(lumenText(this.transparentBackground ? '透明背景 · 开' : '透明背景 · 关', this.language)).width('100%').height(34)
        .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textPrimary).borderRadius(10)
        .backgroundColor(this.tokens().control)
        .onClick(() => this.onTransparentBackgroundChange(!this.transparentBackground))
    }
    Button(lumenText(this.keepMetadata ? '拍摄信息 · 保留' : '拍摄信息 · 移除', this.language)).width('100%').height(34)
      .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textPrimary).borderRadius(10)
      .backgroundColor(this.tokens().control).onClick(() => this.onKeepMetadataChange(!this.keepMetadata))
    Button(lumenText(this.busy ? '正在导出' : '选择位置并开始', this.language)).width('100%').height(40)
      .fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium).fontColor(this.tokens().accentText)
      .backgroundColor(this.tokens().accent).borderRadius(LUMEN_METRICS.radiusSm)
      .enabled(!this.busy && this.selectedProjectIds.length > 0).onClick(() => this.onStart())
  }

  @Builder
  private queueCard(queue: BatchExportQueue) {
    Column({ space: 8 }) {
      Row() {
        Column({ space: 2 }) {
          Text(lumenText(`${this.queueStatusLabel(queue.status)} · ${queue.items.length} 项`, this.language))
            .fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium).fontColor(this.tokens().textPrimary)
          Text(lumenText(queue.progress.message, this.language)).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Text(lumenText(`${Math.round(queue.progress.fraction * 100)}%`, this.language)).fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.tokens().iconActive)
      }.width('100%')
      Progress({ value: queue.progress.fraction * 100, total: 100, type: ProgressType.Linear })
        .width('100%').height(4).color(this.tokens().accent).backgroundColor(this.tokens().control)
      if (this.queueFailures(queue).length > 0) {
        Column({ space: 5 }) {
          ForEach(this.queueFailures(queue), (item: BatchExportItem) => {
            Row({ space: 6 }) {
              LumenIcon({ name: 'help', iconSize: 14, color: this.tokens().danger })
              Text(`${item.sourceProjectName}: ${lumenText(item.failure === undefined ? '导出失败' : item.failure.message, this.language)}`)
                .layoutWeight(1).fontSize(10).fontColor(this.tokens().danger).maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }.width('100%')
          }, (item: BatchExportItem) => `${item.itemId}-${item.updatedAt}`)
          Button(lumenText('反馈失败项', this.language)).height(32).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().danger)
            .borderRadius(9).backgroundColor(this.tokens().control)
            .onClick(() => this.onQueueAction('report', queue.queueId))
        }.width('100%').padding(8).borderRadius(9).backgroundColor(this.tokens().dangerBg)
      }
      Row({ space: 7 }) {
        if (queue.status === 'queued') {
          this.ghost('开始', () => this.onQueueAction('run', queue.queueId))
        } else if (queue.status === 'paused') {
          this.ghost('继续', () => this.onQueueAction('resume', queue.queueId))
        } else if (queue.status === 'running' || queue.status === 'pause-requested') {
          this.ghost('暂停', () => this.onQueueAction('pause', queue.queueId))
        } else if (queue.status === 'failed' || queue.status === 'cancelled') {
          this.ghost('重试未完成项', () => this.onQueueAction('retry', queue.queueId))
        }
        if (queue.status !== 'succeeded' && queue.status !== 'cancelled') {
          this.ghost('取消', () => this.onQueueAction('cancel', queue.queueId))
        }
        if (queue.status === 'succeeded' || queue.status === 'failed' || queue.status === 'cancelled') {
          Button(lumenText('删除记录', this.language)).height(34).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().danger)
            .borderRadius(9).backgroundColor(this.tokens().dangerBg)
            .onClick(() => this.onQueueAction('delete', queue.queueId))
        }
      }.width('100%')
    }.width('100%').padding(12).borderRadius(12).backgroundColor(this.tokens().panelStrong)
  }

  @Builder
  private queueList() {
    Column({ space: 10 }) {
      Row() {
        Text(lumenText('导出队列', this.language)).fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
          .fontColor(this.tokens().textPrimary)
        Blank()
        Button(lumenText('刷新', this.language)).height(30).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textSecondary)
          .borderRadius(9).backgroundColor(this.tokens().control).onClick(() => this.onRefresh())
      }.width('100%')
      Scroll() {
        Column({ space: 8 }) {
          if (this.queues.length === 0) {
            Text(lumenText('暂无批量导出记录。', this.language)).width('100%').fontSize(LUMEN_METRICS.fontSm)
              .fontColor(this.tokens().textTertiary).padding({ top: 36, bottom: 36 })
              .textAlign(TextAlign.Center)
          }
          ForEach(this.queues, (queue: BatchExportQueue) => {
            this.queueCard(queue)
          }, (queue: BatchExportQueue) => `${queue.queueId}-${queue.status}-${queue.progress.updatedAt}`)
        }.width('100%').alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).scrollBar(BarState.Off)
      if (this.message !== '') {
        Text(lumenText(this.message, this.language)).width('100%').fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.message.includes('失败') ? this.tokens().danger : this.tokens().textSecondary)
          .maxLines(2)
      }
    }.layoutWeight(1).height('100%').alignItems(HorizontalAlign.Start)
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor(this.tokens().shadow)
      Column() {
        Row() {
          Column({ space: 3 }) {
            Text(lumenText('批量导出', this.language)).fontSize(LUMEN_METRICS.fontXl).fontWeight(FontWeight.Medium)
              .fontColor(this.tokens().textPrimary)
            Text(lumenText('选择已保存项目后一次指定输出文件；队列可在应用重启后继续。', this.language))
              .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
          }.alignItems(HorizontalAlign.Start)
          Blank()
          this.ghost('关闭', () => { if (!this.busy) this.onClose(); })
        }.width('100%').padding({ left: 20, right: 20, top: 16, bottom: 14 })
          .border({ width: { bottom: 1 }, color: this.tokens().divider })
        Row({ space: 18 }) {
          this.projectPicker()
          this.queueList()
        }.width('100%').layoutWeight(1).padding(18).alignItems(VerticalAlign.Top)
      }
      .width(this.modalWidth).height(this.modalHeight).borderRadius(14)
      .backgroundColor(this.tokens().panelElevated).border({ width: 1, color: this.tokens().borderStrong })
      .clip(true)
    }.width('100%').height('100%')
  }
}
