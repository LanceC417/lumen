import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { LandscapeWorkflowKind, WorkflowJob } from '../models/LandscapeWorkflow';
import { LumenPrimaryButton } from './LumenControls';
import { LumenIcon } from './LumenIcon';
import { LumenWorkflowJobRow } from './LumenWorkflowJobRow';

/** 首页顶栏只负责品牌和页面语境，不持有项目业务状态。 */
@Component
export struct LumenHomeHeader {
  @Prop isDarkMode: boolean = true;
  @Prop subtitle: string = '';

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  build() {
    Row() {
      Row({ space: LUMEN_METRICS.spaceMd }) {
        Text('Lumen')
          .fontSize(24)
          .fontWeight(FontWeight.Bold)
          .fontStyle(FontStyle.Italic)
          .fontColor(this.tokens().textPrimary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.subtitle)
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.tokens().textTertiary)
          .maxLines(1)
      }
      Blank()
      Text('本地项目')
        .fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.tokens().iconActive)
        .padding({ left: 12, right: 12, top: 7, bottom: 7 })
        .borderRadius(LUMEN_METRICS.radiusSm)
        .backgroundColor(this.tokens().panelStrong)
    }
    .width('100%')
    .height(58)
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
  action: () => void = () => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  build() {
    Column({ space: 10 }) {
      LumenIcon({ name: this.iconName, iconSize: 30, color: this.tokens().iconActive })
      Text(this.title)
        .fontSize(LUMEN_METRICS.fontMd)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.tokens().textPrimary)
      Text(this.detail)
        .fontSize(LUMEN_METRICS.fontXs)
        .fontColor(this.tokens().textTertiary)
        .maxLines(1)
    }
    .width(210)
    .height(186)
    .justifyContent(FlexAlign.Center)
    .borderRadius(LUMEN_METRICS.radiusMd)
    .backgroundColor(this.tokens().panel)
    .border({ width: 1, color: this.tokens().divider, style: BorderStyle.Dashed })
    .margin({ right: LUMEN_METRICS.spaceLg, bottom: LUMEN_METRICS.spaceLg })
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
  @Prop menuItems: MenuElement[] = [];
  action: () => void = () => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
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
          .fontColor(this.tokens().iconActive)
          .padding({ left: 7, right: 7, top: 3, bottom: 3 })
          .borderRadius(4)
          .backgroundColor(this.tokens().overlayBg)
          .position({ x: 10, y: 10 })
        Button('•••')
          .fontSize(16)
          .fontColor(this.tokens().textPrimary)
          .width(38)
          .height(34)
          .padding(0)
          .borderRadius(LUMEN_METRICS.radiusSm)
          .backgroundColor(this.tokens().overlayBg)
          .position({ x: 200, y: 8 })
          .bindMenu(this.menuItems, { placement: Placement.BottomRight })
      }
      .width('100%')
      .height(128)
      .backgroundColor(this.tokens().panelMuted)

      Column({ space: 4 }) {
        Text(this.projectName)
          .fontSize(LUMEN_METRICS.fontMd)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.tokens().textPrimary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(`${this.layerCount} 个图层 · ${this.updatedLabel}`)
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
    .onClick(() => this.action())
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
  action: () => void = () => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  build() {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Column({ space: 7 }) {
        Row() {
          LumenIcon({ name: this.iconName, iconSize: 24, color: this.tokens().iconActive })
          Blank()
          if (this.routeOnly) {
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
    .width(218)
    .height(140)
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .borderRadius(LUMEN_METRICS.radiusMd)
    .backgroundColor(this.tokens().panel)
    .border({ width: 1, color: this.tokens().divider })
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
  menuItems: MenuElement[];
}

export interface LumenHomeWorkflowPresentation {
  kind: LumenHomeWorkflowKind;
  iconName: string;
  title: string;
  inputLabel: string;
  resultLabel: string;
  routeOnly: boolean;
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

export type LumenHomeActionId = 'recent' | 'import' | 'gallery' | 'clipboard' | 'clipboard-authorized' | 'new-canvas' |
  'batch-export' | 'service-status' | 'feedback';
export type LumenHomeJobActionId = 'candidates' | 'save-video' | 'save-sequence' | 'save-image' |
  'open-project' | 'resume' | 'pause' | 'cancel';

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
  @Prop workflowStatusMessage: string = '';
  @Prop showServiceStatus: boolean = false;
  @Prop projects: LumenHomeProjectPresentation[] = [];
  @Prop workflows: LumenHomeWorkflowPresentation[] = [];
  @Prop jobs: LumenHomeJobPresentation[] = [];
  onSearchChange: (value: string) => void = () => {};
  onAction: (id: LumenHomeActionId) => void = () => {};
  onOpenProject: (projectId: string) => void = () => {};
  onSelectWorkflow: (kind: LumenHomeWorkflowKind) => void = () => {};
  onJobAction: (id: LumenHomeJobActionId, job: WorkflowJob) => void = () => {};

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }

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
      onResume: (): void => this.onJobAction('resume', item.job),
      onPause: (): void => this.onJobAction('pause', item.job),
      onCancel: (): void => this.onJobAction('cancel', item.job)
    })
  }

  build() {
    Column() {
      LumenHomeHeader({ isDarkMode: this.isDarkMode, subtitle: '风光摄影与专业影像编辑' })
      Row() {
        this.navigationRail()
        Column({ space: LUMEN_METRICS.spaceLg }) {
          Row() {
            Column({ space: 3 }) {
              Text('全部项目').fontSize(LUMEN_METRICS.fontTitle).fontWeight(FontWeight.Medium)
                .fontColor(this.tokens().textPrimary)
              Text(this.importMessage).fontSize(LUMEN_METRICS.fontSm)
                .fontColor(this.tokens().textTertiary).maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            Blank()
            TextInput({ placeholder: '搜索项目', text: this.searchQuery })
              .width(220).height(40).fontSize(LUMEN_METRICS.fontSm)
              .fontColor(this.tokens().textPrimary).backgroundColor(this.tokens().control)
              .borderRadius(LUMEN_METRICS.radiusMd).onChange(this.onSearchChange)
            LumenPrimaryButton({ isDarkMode: this.isDarkMode, label: '打开文件',
              isEnabled: this.importEnabled, action: (): void => this.onAction('import') })
          }.width('100%')

          Scroll() {
            Column({ space: LUMEN_METRICS.spaceLg }) {
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(this.projects, (project: LumenHomeProjectPresentation) => {
                  LumenHomeProjectTile({
                    isDarkMode: this.isDarkMode, coverAssetUri: project.coverAssetUri,
                    raw: project.raw, projectName: project.projectName, layerCount: project.layerCount,
                    updatedLabel: project.updatedLabel, menuItems: project.menuItems,
                    action: (): void => this.onOpenProject(project.projectId)
                  })
                }, (project: LumenHomeProjectPresentation): string => project.reuseKey)
                LumenHomeActionTile({ isDarkMode: this.isDarkMode, title: '导入照片或 RAW',
                  iconName: 'folder', detail: '系统文件选择器', action: (): void => this.onAction('import') })
                LumenHomeActionTile({ isDarkMode: this.isDarkMode, title: '从图库选择',
                  iconName: 'plus', detail: '系统照片选择器', action: (): void => this.onAction('gallery') })
                LumenPasteActionTile({ isDarkMode: this.isDarkMode,
                  action: (): void => this.onAction('clipboard-authorized') })
                LumenHomeActionTile({ isDarkMode: this.isDarkMode, title: '新建空白画布',
                  iconName: 'plus', detail: '6000 × 4000 · sRGB',
                  action: (): void => this.onAction('new-canvas') })
              }.width('100%')

              Column({ space: 3 }) {
                Text('风光专项').fontSize(LUMEN_METRICS.fontLg).fontWeight(FontWeight.Medium)
                  .fontColor(this.tokens().textPrimary)
                Text(this.workflowStatusMessage === '' ? '选择拍摄目标，自动完成可以省略的步骤。' :
                  this.workflowStatusMessage)
                  .fontSize(LUMEN_METRICS.fontXs)
                  .fontColor(this.workflowStatusMessage === '' ? this.tokens().textTertiary :
                    this.tokens().iconActive).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              }.width('100%').alignItems(HorizontalAlign.Start)

              Scroll() {
                Row({ space: 12 }) {
                  ForEach(this.workflows, (item: LumenHomeWorkflowPresentation) => {
                    LumenWorkflowCard({
                      isDarkMode: this.isDarkMode, iconName: item.iconName, title: item.title,
                      inputLabel: item.inputLabel, resultLabel: item.resultLabel, routeOnly: item.routeOnly,
                      action: (): void => this.onSelectWorkflow(item.kind)
                    })
                  }, (item: LumenHomeWorkflowPresentation): string => item.kind)
                }
              }.width('100%').height(154).scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)

              if (this.jobs.length > 0) {
                Text('处理任务').fontSize(LUMEN_METRICS.fontLg).fontWeight(FontWeight.Medium)
                  .fontColor(this.tokens().textPrimary).width('100%')
                Column({ space: 8 }) {
                  ForEach(this.jobs, (item: LumenHomeJobPresentation) => {
                    this.jobRow(item)
                  }, (item: LumenHomeJobPresentation): string =>
                    `${item.job.jobId}-${item.job.status}-${item.job.progress.fraction}`)
                }.width('100%')
              }
            }.width('100%').alignItems(HorizontalAlign.Start)
          }.width('100%').layoutWeight(1).scrollBar(BarState.Off)
        }
        .layoutWeight(1).height('100%').padding(LUMEN_METRICS.spaceXl)
        .alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1)
    }.width('100%').height('100%')
  }
}
