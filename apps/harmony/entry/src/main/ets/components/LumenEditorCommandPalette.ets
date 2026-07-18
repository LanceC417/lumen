import { LUMEN_METRICS, resolveLumenTheme } from '../constants/LumenTheme';
import { LumenIcon } from './LumenIcon';

/** 命令面板只上报语义动作；导入、保存和专项工作流仍由页面控制器执行。 */
export type LumenCommandActionId =
  'import' |
  'save' |
  'export' |
  'fit-canvas' |
  'toggle-inspector' |
  'new-pixel-layer' |
  'workflow-hdr' |
  'workflow-panorama' |
  'workflow-milky-way' |
  'workflow-timelapse';

interface LumenCommandPresentation {
  id: LumenCommandActionId;
  label: string;
  shortcut: string;
  keywords: string;
}

/**
 * 键盘/触控共用的命令面板。
 * 搜索词属于弹层生命周期内的临时 UI 状态，保留在组件内部，关闭后自然重置，
 * 避免为了一个输入框继续增加 Index.ets 的全局响应式字段。
 */
@Component
export struct LumenEditorCommandPalette {
  @Prop isDarkMode: boolean = true;
  @Prop modalWidth: number = 480;
  @Prop inspectorVisible: boolean = true;
  @State private query: string = '';
  onClose: () => void = () => {};
  onAction: (id: LumenCommandActionId) => void = () => {};

  private commands(): LumenCommandPresentation[] {
    return [
      { id: 'import', label: '导入素材', shortcut: 'Ctrl/⌘ O', keywords: '打开 图片 raw 文件' },
      { id: 'save', label: '保存项目', shortcut: 'Ctrl/⌘ S', keywords: '保存 工程' },
      { id: 'export', label: '导出成品', shortcut: 'Ctrl/⌘ E', keywords: '导出 jpeg png tiff' },
      { id: 'fit-canvas', label: '适合画布', shortcut: 'Ctrl/⌘ 0', keywords: '缩放 重置' },
      {
        id: 'toggle-inspector',
        label: this.inspectorVisible ? '隐藏检查器' : '显示检查器',
        shortcut: 'Tab',
        keywords: '侧栏 面板'
      },
      { id: 'new-pixel-layer', label: '新建像素图层', shortcut: '', keywords: '图层 空白' },
      { id: 'workflow-hdr', label: 'HDR / 曝光融合', shortcut: '', keywords: '风光 包围曝光' },
      { id: 'workflow-panorama', label: '全景拼接', shortcut: '', keywords: '风光 panorama' },
      { id: 'workflow-milky-way', label: '银河堆栈与缩星', shortcut: '', keywords: '星空 星野' },
      { id: 'workflow-timelapse', label: '延时摄影', shortcut: '', keywords: '去闪 稳定 视频' }
    ];
  }

  private matches(command: LumenCommandPresentation): boolean {
    const normalized = this.query.trim().toLowerCase();
    return normalized === '' || command.label.toLowerCase().indexOf(normalized) >= 0 ||
      command.keywords.toLowerCase().indexOf(normalized) >= 0;
  }

  private close(): void {
    this.query = '';
    this.onClose();
  }

  private activate(id: LumenCommandActionId): void {
    this.query = '';
    this.onClose();
    this.onAction(id);
  }

  @Builder
  private commandRow(command: LumenCommandPresentation) {
    if (this.matches(command)) {
      Button({ type: ButtonType.Normal, stateEffect: true }) {
        Row() {
          Text(command.label)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(resolveLumenTheme(this.isDarkMode).textPrimary)
          Blank()
          Text(command.shortcut)
            .fontSize(LUMEN_METRICS.fontXs)
            .fontColor(resolveLumenTheme(this.isDarkMode).textTertiary)
        }
        .width('100%')
      }
      .width('100%')
      .height(40)
      .padding({ left: 12, right: 12 })
      .borderRadius(LUMEN_METRICS.radiusSm)
      .backgroundColor(resolveLumenTheme(this.isDarkMode).panelMuted)
      .onClick(() => this.activate(command.id))
    }
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(resolveLumenTheme(this.isDarkMode).shadow)
        .onClick(() => this.close())

      Column({ space: 8 }) {
        Row({ space: 8 }) {
          LumenIcon({ name: 'spot', iconSize: 18, color: resolveLumenTheme(this.isDarkMode).icon })
          TextInput({ placeholder: '搜索操作或风光专项', text: this.query })
            .layoutWeight(1)
            .height(40)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(resolveLumenTheme(this.isDarkMode).textPrimary)
            .backgroundColor(Color.Transparent)
            .defaultFocus(true)
            .onChange((value: string) => { this.query = value; })
        }
        .width('100%')
        .padding({ left: 12, right: 12 })
        .borderRadius(LUMEN_METRICS.radiusSm)
        .backgroundColor(resolveLumenTheme(this.isDarkMode).control)

        Scroll() {
          Column({ space: 6 }) {
            ForEach(this.commands(), (command: LumenCommandPresentation) => {
              this.commandRow(command)
            }, (command: LumenCommandPresentation) => command.id)
          }
          .width('100%')
        }
        .width('100%')
        .height(360)
        .scrollBar(BarState.Auto)

        Text('Ctrl/⌘ K 关闭')
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(resolveLumenTheme(this.isDarkMode).textTertiary)
          .width('100%')
          .textAlign(TextAlign.Center)
      }
      .width(this.modalWidth)
      .padding(12)
      .margin({ top: 72 })
      .borderRadius(14)
      .backgroundColor(resolveLumenTheme(this.isDarkMode).panelElevated)
      .border({ width: 1, color: resolveLumenTheme(this.isDarkMode).border })
      .shadow({
        radius: 12,
        color: resolveLumenTheme(this.isDarkMode).shadow,
        offsetX: 0,
        offsetY: 5
      })
    }
    .width('100%')
    .height('100%')
  }
}
