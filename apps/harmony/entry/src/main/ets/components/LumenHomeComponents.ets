import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { LandscapeWorkflowKind, WorkflowJob } from '../models/LandscapeWorkflow';
import { LumenGhostButton } from './LumenControls';
import { LumenIcon } from './LumenIcon';
import { LumenWorkflowJobRow } from './LumenWorkflowJobRow';

/** 首页顶栏只负责品牌和页面语境，不持有项目业务状态。 */
@Component
export struct LumenHomeHeader {
  @Prop isDarkMode: boolean = true;
  @Prop subtitle: string = '';
  @Prop searchQuery: string = '';
  onSearchChange: (value: string) => void = () => {};
  onToggleTheme: () => void = () => {};
  onFeedback: () => void = () => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  build() {
    Row() {
      Row({ space: LUMEN_METRICS.spaceMd }) {
        Stack({ alignContent: Alignment.Center }) {
          LumenIcon({ name: 'slider', iconSize: 24, color: this.tokens().accentText })
        }
        .width(42).height(42).borderRadius(13).backgroundColor(this.tokens().accent)
        .shadow({ radius: 10, color: this.tokens().shadow, offsetX: 0, offsetY: 4 })
        Column({ space: 2 }) {
          Text('Lumen')
            .fontSize(19)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.tokens().textPrimary)
            .maxLines(1)
          Text(this.subtitle)
            .fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.tokens().textTertiary)
            .maxLines(1)
        }.alignItems(HorizontalAlign.Start)
      }
      Blank()
      TextInput({ placeholder: '搜索项目、素材或文件名', text: this.searchQuery })
        .width(286).height(48).fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.tokens().textPrimary).placeholderColor(this.tokens().textTertiary)
        .backgroundColor(this.tokens().control).borderRadius(LUMEN_METRICS.radiusMd)
        .onChange(this.onSearchChange)
      Button(this.isDarkMode ? '浅色' : '深色', { type: ButtonType.Normal, stateEffect: true })
        .height(48).margin({ left: 10 }).padding({ left: 14, right: 14 })
        .fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textSecondary)
        .borderRadius(LUMEN_METRICS.radiusSm).backgroundColor(this.tokens().control)
        .onClick(() => this.onToggleTheme())
      Button({ type: ButtonType.Normal, stateEffect: true }) {
        LumenIcon({ name: 'help', iconSize: LUMEN_METRICS.iconSm, color: this.tokens().icon })
      }
        .width(48)
        .height(48)
        .margin({ left: 4 })
        .borderRadius(LUMEN_METRICS.radiusSm)
        .backgroundColor(Color.Transparent)
        .accessibilityText('帮助与反馈')
        .onClick(() => this.onFeedback())
    }
    .width('100%')
    .height(72)
    .padding({ left: LUMEN_METRICS.spaceXl, right: LUMEN_METRICS.spaceXl })
    .backgroundColor(this.tokens().topBar)
    .border({ width: { bottom: 1 }, color: this.tokens().divider })
  }
}

@Component
export struct LumenHomeNavItem {
  @Prop isDarkMode: boolean = true;
  @Prop iconName: string = '';
  @Prop label: string = '';
  @Prop active: boolean = false;
  action: () => void = () => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  build() {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Row({ space: 12 }) {
        LumenIcon({
          name: this.iconName,
          iconSize: LUMEN_METRICS.iconSm,
          color: this.active ? this.tokens().iconActive : this.tokens().icon
        })
        Text(this.label)
          .fontSize(LUMEN_METRICS.fontMd)
          .fontWeight(this.active ? FontWeight.Medium : FontWeight.Regular)
          .fontColor(this.active ? this.tokens().iconActive : this.tokens().textSecondary)
      }
      .width('100%')
      .height('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .height(48)
    .padding({ left: 12, right: 12 })
    .borderRadius(LUMEN_METRICS.radiusSm)
    .backgroundColor(this.active ? this.tokens().layerRowActive : Color.Transparent)
    .onClick(() => this.action())
  }
}

@Component
export struct LumenHomeActionTile {
  @Prop isDarkMode: boolean = true;
  @Prop title: string = '';
  @Prop iconName: string = '';
  @Prop detail: string = '';
  @Prop statusLabel: string = '';
  @Prop isEnabled: boolean = true;
  action: () => void = () => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  build() {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Column({ space: 9 }) {
        Row() {
          Stack({ alignContent: Alignment.Center }) {
            LumenIcon({ name: this.iconName, iconSize: 24,
              color: this.isEnabled ? this.tokens().iconActive : this.tokens().textDisabled })
          }
          .width(42).height(42).borderRadius(12)
          .backgroundColor(this.isEnabled ? this.tokens().layerRowActive : this.tokens().panelMuted)
          Blank()
          if (this.statusLabel !== '') {
            Text(this.statusLabel).fontSize(10)
              .fontColor(this.isEnabled ? this.tokens().accent : this.tokens().textTertiary)
              .padding({ left: 8, right: 8, top: 4, bottom: 4 })
              .borderRadius(8).backgroundColor(this.tokens().panelMuted)
          }
        }.width('100%')
        Text(this.title)
          .width('100%').fontSize(LUMEN_METRICS.fontLg).fontWeight(FontWeight.Medium)
          .fontColor(this.isEnabled ? this.tokens().textPrimary : this.tokens().textSecondary)
          .textAlign(TextAlign.Start)
        Text(this.detail)
          .width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).textAlign(TextAlign.Start)
      }.width('100%').alignItems(HorizontalAlign.Start)
    }
    .width(232).height(150).padding({ left: 16, right: 16, top: 14, bottom: 14 })
    .borderRadius(LUMEN_METRICS.radiusLg).backgroundColor(this.tokens().panelStrong)
    .border({ width: 1, color: this.tokens().border })
    .enabled(this.isEnabled)
    .onClick(() => this.action())
  }
}

/**
 * 系统粘贴安全组件。只有 SUCCESS 回调拥有本次剪贴板内容的临时授权，因此业务导入
 * 必须从该回调开始，不能用普通 Button 覆盖或转发点击。
 */
@Component
export struct LumenPasteImageButton {
  @Prop isDarkMode: boolean = true;
  @Prop compact: boolean = false;
  action: () => void = () => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  build() {
    PasteButton({
      icon: PasteIconStyle.LINES,
      text: PasteDescription.PASTE,
      buttonType: ButtonType.Normal
    })
      .width(this.compact ? '100%' : 150)
      .height(this.compact ? 48 : 44)
      .iconSize(this.compact ? LUMEN_METRICS.iconSm : LUMEN_METRICS.iconMd)
      .fontSize(LUMEN_METRICS.fontMd)
      .fontColor(this.tokens().textSecondary)
      .iconColor(this.tokens().icon)
      .backgroundColor(this.compact ? Color.Transparent : this.tokens().control)
      .borderRadius(LUMEN_METRICS.radiusSm)
      .onClick((_event: ClickEvent, result: PasteButtonOnClickResult): void => {
        if (result === PasteButtonOnClickResult.SUCCESS) {
          this.action();
        }
      })
  }
}

/** 首页大入口把说明和系统 PasteButton 分开，保证安全组件没有被装饰层遮挡。 */
@Component
export struct LumenPasteActionTile {
  @Prop isDarkMode: boolean = true;
  action: () => void = () => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  build() {
    Column({ space: 10 }) {
      LumenIcon({ name: 'copy', iconSize: 30, color: this.tokens().iconActive })
      Text('从剪贴板创建')
        .fontSize(LUMEN_METRICS.fontMd)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.tokens().textPrimary)
      Text('仅在点击粘贴时读取')
        .fontSize(LUMEN_METRICS.fontXs)
        .fontColor(this.tokens().textTertiary)
      LumenPasteImageButton({ isDarkMode: this.isDarkMode, action: this.action })
    }
    .width(210)
    .height(186)
    .justifyContent(FlexAlign.Center)
    .borderRadius(LUMEN_METRICS.radiusMd)
    .backgroundColor(this.tokens().panel)
    .border({ width: 1, color: this.tokens().divider, style: BorderStyle.Dashed })
    .margin({ right: LUMEN_METRICS.spaceLg, bottom: LUMEN_METRICS.spaceLg })
  }
}

/**
 * 项目卡片是首页可复用的纯展示组件。打开、删除和复制仍由页面控制器处理，组件
 * 不直接访问仓储，便于以后单独做卡片截图测试或替换首页布局。
 */
@Component
export struct LumenHomeProjectTile {
  @Prop isDarkMode: boolean = true;
  @Prop coverAssetUri: string = '';
  @Prop raw: boolean = false;
  @Prop projectName: string = '';
  @Prop layerCount: number = 0;
  @Prop updatedLabel: string = '';
  @State private renaming: boolean = false;
  @State private nameDraft: string = '';
  action: () => void = () => {};
  onRename: (name: string) => void = (_name: string): void => {};
  onDuplicate: () => void = (): void => {};
  onRequestDelete: () => void = (): void => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  @Builder
  private projectMenu() {
    Menu() {
      MenuItem({ content: '重命名' })
        .onClick(() => { this.nameDraft = this.projectName; this.renaming = true; })
      MenuItem({ content: '制作副本' }).onClick(() => this.onDuplicate())
      MenuItem({ content: '删除项目' }).onClick(() => this.onRequestDelete())
    }
  }

  build() {
    Column() {
      Stack({ alignContent: Alignment.Center }) {
        if (this.coverAssetUri !== '') {
          Image(this.coverAssetUri)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Cover)
            .syncLoad(true)
        } else {
          LumenIcon({ name: 'layers', iconSize: 34, color: this.tokens().iconActive })
        }
        Text(this.raw ? 'RAW' : '项目')
          .fontSize(10)
          .fontColor('#FFFFFF')
          .padding({ left: 7, right: 7, top: 3, bottom: 3 })
          .borderRadius(8)
          .backgroundColor('#66000000')
          .position({ x: 10, y: 10 })
        Button('•••')
          .fontSize(16)
          .fontColor('#FFFFFF')
          .width(48)
          .height(48)
          .padding(0)
          .borderRadius(24)
          .backgroundColor('#66000000')
          .position({ x: 200, y: 8 })
          .bindMenu(this.projectMenu, { placement: Placement.BottomRight })
      }
      .width('100%')
      .height(128)
      .backgroundColor(this.tokens().panelMuted)

      Column({ space: 4 }) {
        if (this.renaming) {
          TextInput({ text: this.nameDraft, placeholder: '项目名称' }).width('100%').height(48)
            .fontSize(LUMEN_METRICS.fontSm).backgroundColor(this.tokens().control)
            .onChange((value: string): void => { this.nameDraft = value; })
          Row({ space: 8 }) {
            Button('取消').height(48).layoutWeight(1).backgroundColor(this.tokens().control)
              .onClick(() => { this.renaming = false; })
            Button('保存').height(48).layoutWeight(1).fontColor(this.tokens().accentText)
              .backgroundColor(this.tokens().accent).enabled(this.nameDraft.trim() !== '')
              .onClick(() => { this.onRename(this.nameDraft); this.renaming = false; })
          }.width('100%')
        } else {
          Text(this.projectName)
            .fontSize(LUMEN_METRICS.fontMd).fontWeight(FontWeight.Medium)
            .fontColor(this.tokens().textPrimary).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        Text(this.updatedLabel)
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.tokens().textTertiary)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding(LUMEN_METRICS.spaceMd)
    }
    .width(250)
    .borderRadius(LUMEN_METRICS.radiusMd)
    .backgroundColor(this.tokens().panelStrong)
    .border({ width: 1, color: this.tokens().divider })
    .clip(true)
    .margin({ right: LUMEN_METRICS.spaceLg, bottom: LUMEN_METRICS.spaceLg })
    .onClick(() => { if (!this.renaming) this.action(); })
  }
}

/** 风光专项入口卡片；只描述输入、结果和点击事件，不了解工作流执行细节。 */
@Component
export struct LumenWorkflowCard {
  @Prop isDarkMode: boolean = true;
  @Prop iconName: string = '';
  @Prop title: string = '';
  @Prop inputLabel: string = '';
  @Prop resultLabel: string = '';
  @Prop routeOnly: boolean = false;
  @Prop statusLabel: string = '';
  @Prop isEnabled: boolean = true;
  action: () => void = () => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  build() {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Column({ space: 7 }) {
        Row() {
          Stack({ alignContent: Alignment.Center }) {
            LumenIcon({ name: this.iconName, iconSize: 22,
              color: this.isEnabled ? this.tokens().iconActive : this.tokens().icon })
          }.width(40).height(40).borderRadius(12).backgroundColor(this.tokens().panelMuted)
          Blank()
          if (this.statusLabel !== '') {
            Text(this.statusLabel).fontSize(10)
              .fontColor(this.isEnabled ? this.tokens().accent : this.tokens().textTertiary)
              .padding({ left: 7, right: 7, top: 3, bottom: 3 })
              .borderRadius(7).backgroundColor(this.tokens().control)
          } else if (this.routeOnly) {
            Text('路线').fontSize(10).fontColor(this.tokens().textTertiary)
          }
        }
        .width('100%')
        Text(this.title)
          .width('100%')
          .fontSize(LUMEN_METRICS.fontMd)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.tokens().textPrimary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.inputLabel)
          .width('100%')
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.tokens().textTertiary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.resultLabel)
          .width('100%')
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.tokens().textSecondary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height(132)
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .borderRadius(LUMEN_METRICS.radiusMd)
    .backgroundColor(this.tokens().panel)
    .border({ width: 1, color: this.tokens().divider })
    .enabled(this.isEnabled)
    .onClick(() => this.action())
  }
}

/**
 * 首页除可执行的风光工作流外，还包含“单张 RAW”入口和深空路线说明。
 * 单独定义展示层联合类型，避免页面用 string 绕过编译器检查。
 */
export type LumenHomeWorkflowKind = LandscapeWorkflowKind | 'single-raw' | 'deep-space-info';

export interface LumenHomeProjectPresentation {
  projectId: string;
  reuseKey: string;
  coverAssetUri: string;
  raw: boolean;
  projectName: string;
  layerCount: number;
  updatedLabel: string;
  onRename: (name: string) => void;
  onDuplicate: () => void;
  onRequestDelete: () => void;
}

export interface LumenHomeWorkflowPresentation {
  kind: LumenHomeWorkflowKind;
  iconName: string;
  title: string;
  inputLabel: string;
  resultLabel: string;
  routeOnly: boolean;
  statusLabel: string;
  availabilityNotice: string;
}

export interface LumenHomeJobPresentation {
  job: WorkflowJob;
  title: string;
  statusLabel: string;
  deliveryBusy: boolean;
  hasTemporalCandidates: boolean;
  hasVideo: boolean;
  hasImageSequence: boolean;
  hasImage: boolean;
  canResume: boolean;
  canCancel: boolean;
  menuItems: MenuElement[];
}

export type LumenHomeActionId = 'recent' | 'import' | 'gallery' | 'raw' | 'clipboard' | 'clipboard-authorized' | 'new-canvas' |
  'batch-export' | 'service-status' | 'feedback';
export type LumenHomeJobActionId = 'candidates' | 'save-video' | 'save-sequence' | 'save-image' |
  'open-project' | 'open-workbench' | 'resume' | 'pause' | 'cancel';

/**
 * 首页完整布局。项目仓库、文件选择器与任务执行仍在页面，组件只消费展示快照并
 * 回传语义动作；新人调整首页排版时不需要阅读 RAW、渲染和工作流 Service。
 */
@Component
export struct LumenHomeShell {
  @Prop isDarkMode: boolean = true;
  @Prop importMessage: string = '';
  @Prop searchQuery: string = '';
  @Prop importEnabled: boolean = true;
  @Prop rawReleaseReady: boolean = false;
  @Prop workflowStatusMessage: string = '';
  @Prop showServiceStatus: boolean = false;
  @Prop canUndoDelete: boolean = false;
  @Prop recoveryProjectName: string = '';
  @Prop recoveryOccurredAt: string = '';
  @Prop projects: LumenHomeProjectPresentation[] = [];
  @Prop workflows: LumenHomeWorkflowPresentation[] = [];
  @Prop jobs: LumenHomeJobPresentation[] = [];
  @State private stagedMessage: string = '';
  onSearchChange: (value: string) => void = () => {};
  onAction: (id: LumenHomeActionId) => void = () => {};
  onOpenProject: (projectId: string) => void = () => {};
  onSelectWorkflow: (kind: LumenHomeWorkflowKind) => void = () => {};
  onJobAction: (id: LumenHomeJobActionId, job: WorkflowJob) => void = () => {};
  onUndoDelete: () => void = () => {};
  onToggleTheme: () => void = () => {};
  onRecover: () => void = () => {};
  onIgnoreRecovery: () => void = () => {};

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }

  private hasAvailableWorkflow(kind: LandscapeWorkflowKind): boolean {
    return this.workflows.some((item: LumenHomeWorkflowPresentation): boolean => item.kind === kind);
  }

  private showStagedMessage(title: string): void {
    this.stagedMessage = `${title}正在完成样片、性能与成片质量门禁；当前不执行处理，也不会生成假结果。`;
  }

  @Builder
  private navigationRail() {
    Column({ space: 3 }) {
      LumenHomeNavItem({ isDarkMode: this.isDarkMode, iconName: 'layers', label: '全部项目', active: true })
      LumenHomeNavItem({ isDarkMode: this.isDarkMode, iconName: 'reset', label: '最近编辑',
        action: (): void => this.onAction('recent') })
      Text('项目操作').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textDisabled)
        .width('100%').margin({ top: 18, bottom: 6 })
      LumenHomeNavItem({ isDarkMode: this.isDarkMode, iconName: 'folder', label: '导入素材',
        action: (): void => this.onAction('import') })
      LumenPasteImageButton({ isDarkMode: this.isDarkMode, compact: true,
        action: (): void => this.onAction('clipboard-authorized') })
      LumenHomeNavItem({ isDarkMode: this.isDarkMode, iconName: 'plus', label: '新建画布',
        action: (): void => this.onAction('new-canvas') })
      LumenHomeNavItem({ isDarkMode: this.isDarkMode, iconName: 'export', label: '批量导出',
        action: (): void => this.onAction('batch-export') })
      Blank()
      if (this.showServiceStatus) {
        LumenHomeNavItem({ isDarkMode: this.isDarkMode, iconName: 'slider', label: '服务与权益',
          action: (): void => this.onAction('service-status') })
      }
      LumenHomeNavItem({ isDarkMode: this.isDarkMode, iconName: 'help', label: '产品反馈',
        action: (): void => this.onAction('feedback') })
    }
    .width(184).height('100%').padding({ left: 10, right: 10, top: 16, bottom: 16 })
    .backgroundColor(this.tokens().panel)
    .border({ width: { right: 1 }, color: this.tokens().divider })
  }

  @Builder
  private jobRow(item: LumenHomeJobPresentation) {
    LumenWorkflowJobRow({
      isDarkMode: this.isDarkMode, job: item.job, title: item.title, statusLabel: item.statusLabel,
      deliveryBusy: item.deliveryBusy, hasTemporalCandidates: item.hasTemporalCandidates,
      hasVideo: item.hasVideo, hasImageSequence: item.hasImageSequence, hasImage: item.hasImage,
      canResume: item.canResume, canCancel: item.canCancel, menuItems: item.menuItems,
      onInspectCandidates: (): void => this.onJobAction('candidates', item.job),
      onSaveVideo: (): void => this.onJobAction('save-video', item.job),
      onSaveSequence: (): void => this.onJobAction('save-sequence', item.job),
      onSaveImage: (): void => this.onJobAction('save-image', item.job),
      onOpenProject: (): void => this.onJobAction('open-project', item.job),
      onOpenWorkbench: (): void => this.onJobAction('open-workbench', item.job),
      onResume: (): void => this.onJobAction('resume', item.job),
      onPause: (): void => this.onJobAction('pause', item.job),
      onCancel: (): void => this.onJobAction('cancel', item.job)
    })
  }

  @Builder
  private stagedWorkflowCard(kind: LandscapeWorkflowKind, icon: string, title: string,
    input: string, output: string) {
    if (!this.hasAvailableWorkflow(kind)) {
      LumenWorkflowCard({
        isDarkMode: this.isDarkMode, iconName: icon, title, inputLabel: input, resultLabel: output,
        statusLabel: '筹备中', isEnabled: true,
        action: (): void => this.showStagedMessage(title)
      })
    }
  }

  @Builder
  private workflowRail() {
    Column() {
      Row() {
        Text('风光专项').fontSize(LUMEN_METRICS.fontLg).fontWeight(FontWeight.Medium)
          .fontColor(this.tokens().textPrimary)
        Blank()
        Text(this.workflows.length > 0 ? '开发验证' : '待开放')
          .fontSize(10).fontColor(this.tokens().textTertiary)
      }.width('100%').height(52).padding({ left: 16, right: 16 })
        .border({ width: { bottom: 1 }, color: this.tokens().divider })
      if (this.workflows.length > 0) {
        Text(this.workflows[0].availabilityNotice)
          .width('100%').fontSize(10).fontColor(this.tokens().warning).lineHeight(16)
          .padding({ left: 16, right: 16, top: 10, bottom: 10 })
          .backgroundColor(this.tokens().warningBg)
      }
      Scroll() {
        Column({ space: 10 }) {
          ForEach(this.workflows, (workflow: LumenHomeWorkflowPresentation) => {
            LumenWorkflowCard({
              isDarkMode: this.isDarkMode, iconName: workflow.iconName, title: workflow.title,
              inputLabel: workflow.inputLabel, resultLabel: workflow.resultLabel,
              routeOnly: workflow.routeOnly, statusLabel: workflow.statusLabel,
              action: (): void => this.onSelectWorkflow(workflow.kind)
            })
          }, (workflow: LumenHomeWorkflowPresentation): string => workflow.kind)
          this.stagedWorkflowCard('hdr', 'layers', '曝光融合 HDR', '需要：包围曝光素材', '自然融合成片 + 鬼影诊断')
          this.stagedWorkflowCard('focus-stack', 'spot', '景深合成', '需要：不同焦点素材', '全画面清晰成片 + 来源图')
          this.stagedWorkflowCard('panorama', 'crop', '全景拼接', '需要：重叠照片', '宽幅成片 + 接缝控制')
          this.stagedWorkflowCard('stack', 'layers', '降噪 / 长曝光', '需要：连续帧', '平滑水面云层 + 移动物保护')
          this.stagedWorkflowCard('milky-way-star-reduction', 'magic', '银河与夜景', '需要：天空与地景素材', '分离堆栈 + 缩星控制')
          this.stagedWorkflowCard('timelapse', 'menu', '延时摄影', '需要：连续序列', '去闪短片或 PNG 序列')
          if (this.stagedMessage !== '') {
            Text(this.stagedMessage).width('100%').fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.tokens().textSecondary).lineHeight(18)
              .padding(12).borderRadius(10).backgroundColor(this.tokens().warningBg)
          } else if (this.workflows.length === 0) {
            Text('筹备中的入口只展示真实规划；通过发布门禁前不会执行处理。')
              .width('100%').fontSize(10).fontColor(this.tokens().textTertiary).lineHeight(16)
          }
        }.width('100%').padding({ left: 12, right: 12, top: 12, bottom: 24 })
      }.width('100%').layoutWeight(1).scrollBar(BarState.Auto)
    }
    .width(292).height('100%').backgroundColor(this.tokens().sideBar)
    .border({ width: { left: 1 }, color: this.tokens().divider })
  }

  build() {
    Column() {
      LumenHomeHeader({
        isDarkMode: this.isDarkMode, subtitle: '风光 · RAW 工作台', searchQuery: this.searchQuery,
        onSearchChange: this.onSearchChange, onToggleTheme: this.onToggleTheme,
        onFeedback: (): void => this.onAction('feedback')
      })
      Row() {
        Scroll() {
          Column({ space: 22 }) {
            if (this.recoveryProjectName !== '') {
              Row({ space: 16 }) {
                Column({ space: 4 }) {
                  Text('上次编辑未正常结束').fontSize(LUMEN_METRICS.fontMd).fontWeight(FontWeight.Medium)
                    .fontColor(this.tokens().textPrimary)
                  Text(`${this.recoveryProjectName} · ${this.recoveryOccurredAt}`)
                    .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textSecondary).maxLines(1)
                }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                Button('忽略').height(48).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textSecondary)
                  .backgroundColor(this.tokens().control).borderRadius(10).onClick(() => this.onIgnoreRecovery())
                Button('恢复').height(48).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().accentText)
                  .backgroundColor(this.tokens().accent).borderRadius(10).onClick(() => this.onRecover())
              }.width('100%').padding(16).borderRadius(14).backgroundColor(this.tokens().panelMuted)
                .border({ width: 1, color: this.tokens().warning })
            }

            Row() {
              Text('开始').fontSize(LUMEN_METRICS.fontLg).fontWeight(FontWeight.Medium)
                .fontColor(this.tokens().textPrimary)
              Blank()
              Text('本地、非破坏编辑').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
            }.width('100%').padding({ bottom: 9 }).border({ width: { bottom: 1 }, color: this.tokens().divider })

            Row({ space: 12 }) {
              LumenHomeActionTile({
                isDarkMode: this.isDarkMode, title: '打开照片', iconName: 'folder',
                detail: '系统图库 · JPEG / PNG', statusLabel: '可用', isEnabled: this.importEnabled,
                action: (): void => this.onAction('gallery')
              })
              LumenHomeActionTile({
                isDarkMode: this.isDarkMode, title: '打开 RAW 原片', iconName: 'browse',
                detail: this.rawReleaseReady ? '发布白名单机型与格式' : '等待相机样片与目标设备验证',
                statusLabel: this.rawReleaseReady ? '可用' : '验证中',
                isEnabled: this.importEnabled && this.rawReleaseReady,
                action: (): void => this.onAction('raw')
              })
              LumenHomeActionTile({
                isDarkMode: this.isDarkMode, title: '新建画布', iconName: 'layers',
                detail: '空白、纯色或预设尺寸', statusLabel: '可用',
                action: (): void => this.onAction('new-canvas')
              })
            }.width('100%')

            Row({ space: 10 }) {
              LumenGhostButton({ isDarkMode: this.isDarkMode, label: '从文件打开',
                isEnabled: this.importEnabled, action: (): void => this.onAction('import') })
              LumenPasteImageButton({ isDarkMode: this.isDarkMode,
                action: (): void => this.onAction('clipboard-authorized') })
              LumenGhostButton({ isDarkMode: this.isDarkMode, label: '批量导出',
                action: (): void => this.onAction('batch-export') })
              if (this.canUndoDelete) {
                LumenGhostButton({ isDarkMode: this.isDarkMode, label: '撤销删除', action: this.onUndoDelete })
              }
            }.width('100%')

            if (this.importMessage !== '' && this.importMessage !== '尚未导入文件' &&
              !this.importMessage.endsWith('个本地项目')) {
              Text(this.importMessage).fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.tokens().textSecondary).maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }

            Row() {
              Column({ space: 3 }) {
                Text('最近项目').fontSize(LUMEN_METRICS.fontLg).fontWeight(FontWeight.Medium)
                  .fontColor(this.tokens().textPrimary)
                Text(this.projects.length === 0 ? '打开一张照片后，项目会自动出现在这里。' :
                  `${this.projects.length} 个本地项目`)
                  .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
              }.alignItems(HorizontalAlign.Start)
              Blank()
              Text(`全部 ${this.projects.length} →`).fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.tokens().accent)
            }.width('100%').padding({ bottom: 9 }).border({ width: { bottom: 1 }, color: this.tokens().divider })

            if (this.projects.length === 0) {
              Column({ space: 10 }) {
                LumenIcon({ name: 'folder', iconSize: 32, color: this.tokens().icon })
                Text('还没有项目').fontSize(LUMEN_METRICS.fontMd).fontWeight(FontWeight.Medium)
                  .fontColor(this.tokens().textPrimary)
                Text('从上方打开照片或创建画布，项目会自动保存在本机。')
                  .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
              }.width('100%').height(170).justifyContent(FlexAlign.Center)
                .borderRadius(LUMEN_METRICS.radiusMd).backgroundColor(this.tokens().panelMuted)
            } else {
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(this.projects, (project: LumenHomeProjectPresentation) => {
                  LumenHomeProjectTile({
                    isDarkMode: this.isDarkMode, coverAssetUri: project.coverAssetUri,
                    raw: project.raw, projectName: project.projectName, layerCount: project.layerCount,
                    updatedLabel: project.updatedLabel, onRename: project.onRename,
                    onDuplicate: project.onDuplicate, onRequestDelete: project.onRequestDelete,
                    action: (): void => this.onOpenProject(project.projectId)
                  })
                }, (project: LumenHomeProjectPresentation): string => project.reuseKey)
              }.width('100%')
            }

            if (this.jobs.length > 0) {
              Column({ space: 12 }) {
                Text('进行中的任务').fontSize(LUMEN_METRICS.fontLg).fontWeight(FontWeight.Medium)
                  .fontColor(this.tokens().textPrimary)
                if (this.workflowStatusMessage !== '') {
                  Text(this.workflowStatusMessage).fontSize(LUMEN_METRICS.fontXs)
                    .fontColor(this.tokens().textTertiary).maxLines(2)
                }
                ForEach(this.jobs, (item: LumenHomeJobPresentation) => {
                  this.jobRow(item)
                }, (item: LumenHomeJobPresentation): string => item.job.jobId)
              }.width('100%').alignItems(HorizontalAlign.Start)
            }
          }.width('100%').alignItems(HorizontalAlign.Start)
            .padding({ left: 28, right: 28, top: 22, bottom: 36 })
        }.layoutWeight(1).height('100%').align(Alignment.TopStart).scrollBar(BarState.Off)
        this.workflowRail()
      }.width('100%').layoutWeight(1).alignItems(VerticalAlign.Top)
    }.width('100%').height('100%').backgroundColor(this.tokens().background)
  }
}
