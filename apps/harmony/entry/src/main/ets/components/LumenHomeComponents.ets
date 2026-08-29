import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { LandscapeWorkflowKind, WorkflowJob } from '../models/LandscapeWorkflow';
import { LumenGhostButton, LumenPrimaryButton } from './LumenControls';
import { LumenIcon } from './LumenIcon';
import { LumenWorkflowJobRow } from './LumenWorkflowJobRow';

/** 首页顶栏只负责品牌和页面语境，不持有项目业务状态。 */
@Component
export struct LumenHomeHeader {
  @Prop isDarkMode: boolean = true;
  @Prop subtitle: string = '';
  onFeedback: () => void = () => {};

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
      Button('意见反馈', { type: ButtonType.Normal, stateEffect: true })
        .height(48)
        .fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.tokens().textSecondary)
        .padding({ left: 12, right: 12, top: 7, bottom: 7 })
        .borderRadius(LUMEN_METRICS.radiusSm)
        .backgroundColor(this.tokens().control)
        .onClick(() => this.onFeedback())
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
  @Prop canUndoDelete: boolean = false;
  @Prop recoveryProjectName: string = '';
  @Prop recoveryOccurredAt: string = '';
  @Prop projects: LumenHomeProjectPresentation[] = [];
  @Prop workflows: LumenHomeWorkflowPresentation[] = [];
  @Prop jobs: LumenHomeJobPresentation[] = [];
  onSearchChange: (value: string) => void = () => {};
  onAction: (id: LumenHomeActionId) => void = () => {};
  onOpenProject: (projectId: string) => void = () => {};
  onSelectWorkflow: (kind: LumenHomeWorkflowKind) => void = () => {};
  onJobAction: (id: LumenHomeJobActionId, job: WorkflowJob) => void = () => {};
  onUndoDelete: () => void = () => {};
  onRecover: () => void = () => {};
  onIgnoreRecovery: () => void = () => {};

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
      LumenHomeHeader({
        isDarkMode: this.isDarkMode,
        subtitle: '照片编辑 · 本地处理',
        onFeedback: (): void => this.onAction('feedback')
      })
      Scroll() {
        Column({ space: 28 }) {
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
          Column({ space: 12 }) {
            Text('从一张好照片开始')
              .fontSize(30).fontWeight(FontWeight.Medium).fontColor(this.tokens().textPrimary)
            Text('从系统图库、文件或相机 RAW 开始，完成非破坏专业编辑。')
              .fontSize(LUMEN_METRICS.fontMd).fontColor(this.tokens().textSecondary)
              .textAlign(TextAlign.Center)
            Row({ space: 12 }) {
              LumenPrimaryButton({
                isDarkMode: this.isDarkMode,
                label: this.importEnabled ? '从图库导入' : '正在打开…',
                isEnabled: this.importEnabled,
                action: (): void => this.onAction('gallery')
              })
              LumenGhostButton({
                isDarkMode: this.isDarkMode,
                label: '从文件导入',
                isEnabled: this.importEnabled,
                action: (): void => this.onAction('import')
              })
              LumenGhostButton({
                isDarkMode: this.isDarkMode,
                label: '打开 RAW 原片',
                isEnabled: this.importEnabled,
                action: (): void => this.onAction('raw')
              })
            }
            Text('支持 JPEG / PNG 与已验证 RAW · 编辑不修改原图 · 项目仅保存在本机')
              .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
            if (this.importMessage !== '' && this.importMessage !== '尚未导入文件') {
              Text(this.importMessage).fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.tokens().textSecondary).maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            if (this.canUndoDelete) {
              Button('撤销删除', { type: ButtonType.Normal, stateEffect: true })
                .height(48).padding({ left: 18, right: 18 })
                .fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().iconActive)
                .borderRadius(LUMEN_METRICS.radiusSm).backgroundColor(this.tokens().control)
                .onClick(() => this.onUndoDelete())
            }
          }
          .width('100%').padding({ top: 42, bottom: 42, left: 28, right: 28 })
          .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
          .borderRadius(20).backgroundColor(this.tokens().panel)
          .border({ width: 1, color: this.tokens().divider })

          Row() {
            Column({ space: 3 }) {
              Text('最近项目').fontSize(LUMEN_METRICS.fontTitle).fontWeight(FontWeight.Medium)
                .fontColor(this.tokens().textPrimary)
              Text(this.projects.length === 0 ? '打开一张照片后，项目会自动出现在这里。' :
                `${this.projects.length} 个本地项目`)
                .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
            }.alignItems(HorizontalAlign.Start)
            Blank()
            if (this.projects.length > 0) {
              TextInput({ placeholder: '搜索项目', text: this.searchQuery })
                .width(240).height(48).fontSize(LUMEN_METRICS.fontSm)
                .fontColor(this.tokens().textPrimary).backgroundColor(this.tokens().control)
                .borderRadius(LUMEN_METRICS.radiusMd).onChange(this.onSearchChange)
            }
          }.width('100%')

          if (this.projects.length === 0) {
            Column({ space: 10 }) {
              LumenIcon({ name: 'folder', iconSize: 32, color: this.tokens().icon })
              Text('还没有项目').fontSize(LUMEN_METRICS.fontMd).fontWeight(FontWeight.Medium)
                .fontColor(this.tokens().textPrimary)
              Text('点击上方导入入口，Lumen 会从照片或 RAW 自动创建本地项目。')
                .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
                .textAlign(TextAlign.Center)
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
        }.width('100%').alignItems(HorizontalAlign.Start)
          .padding({ left: 36, right: 36, top: 28, bottom: 36 })
      }.width('100%').layoutWeight(1).scrollBar(BarState.Off)
    }.width('100%').height('100%')
  }
}
