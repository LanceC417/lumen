import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { lumenText } from '../constants/LumenI18n';
import { LandscapeWorkflowKind, WorkflowJob } from '../models/LandscapeWorkflow';
import { LumenGhostButton } from './LumenControls';
import { LumenIcon, LumenOverflowIcon } from './LumenIcon';
import { LumenWorkflowJobRow } from './LumenWorkflowJobRow';
import { LumenBrandMark } from './LumenBrandMark';

interface HomeImportMenuState {
  isVisible: boolean;
}

/** 首页顶栏只负责品牌和页面语境，不持有项目业务状态。 */
@Component
export struct LumenHomeHeader {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @StorageLink('lumenLaunchActive') private launchActive: boolean = false;
  @Prop isDarkMode: boolean = true;
  @Prop subtitle: string = '';
  onOpenProjects: () => void = () => {};
  onOpenSettings: () => void = () => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  build() {
    Row() {
      Row({ space: LUMEN_METRICS.spaceMd }) {
        LumenBrandMark({ markSize: 42 }).opacity(this.launchActive ? 0 : 1)
        Column({ space: 2 }) {
          Text('Lumen')
            .fontSize(19)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.tokens().textPrimary)
            .maxLines(1)
          Text(lumenText(this.subtitle, this.language))
            .fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.tokens().textTertiary)
            .maxLines(1)
        }.alignItems(HorizontalAlign.Start)
      }
      Blank()
      Button({ type: ButtonType.Normal }) {
        Row({ space: 10 }) {
          LumenIcon({ name: 'search', iconSize: 18, color: this.tokens().icon })
          Text(lumenText('搜索项目', this.language)).fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.tokens().textSecondary)
          Blank()
        }.width('100%')
      }
        .width(240).height(48).padding({ left: 16, right: 16 })
        .backgroundColor(this.tokens().control).borderRadius(LUMEN_METRICS.radiusMd)
        .onClick(() => this.onOpenProjects())
      Button({ type: ButtonType.Normal, stateEffect: true }) {
        LumenIcon({ name: 'settings', iconSize: 22, color: this.tokens().icon })
      }
        .width(48).height(48).margin({ left: 10 })
        .borderRadius(LUMEN_METRICS.radiusSm).backgroundColor(Color.Transparent)
        .accessibilityText(lumenText('设置', this.language))
        .onClick(() => this.onOpenSettings())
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
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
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
        Text(lumenText(this.label, this.language))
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
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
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
            Text(lumenText(this.statusLabel, this.language)).fontSize(10)
              .fontColor(this.isEnabled ? this.tokens().accent : this.tokens().textTertiary)
              .padding({ left: 8, right: 8, top: 4, bottom: 4 })
              .borderRadius(8).backgroundColor(this.tokens().panelMuted)
          }
        }.width('100%')
        Text(lumenText(this.title, this.language))
          .width('100%').fontSize(LUMEN_METRICS.fontLg).fontWeight(FontWeight.Medium)
          .fontColor(this.isEnabled ? this.tokens().textPrimary : this.tokens().textSecondary)
          .textAlign(TextAlign.Start)
        Text(lumenText(this.detail, this.language))
          .width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).textAlign(TextAlign.Start)
      }.width('100%').alignItems(HorizontalAlign.Start)
    }
    .layoutWeight(1).height(150).padding({ left: 16, right: 16, top: 14, bottom: 14 })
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
  @Prop isEnabled: boolean = true;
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
      .enabled(this.isEnabled)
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
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  action: () => void = () => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  build() {
    Column({ space: 10 }) {
      LumenIcon({ name: 'copy', iconSize: 30, color: this.tokens().iconActive })
      Text(lumenText('从剪贴板创建', this.language))
        .fontSize(LUMEN_METRICS.fontMd)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.tokens().textPrimary)
      Text(lumenText('仅在点击粘贴时读取', this.language))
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
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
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
      MenuItem({ content: lumenText('重命名', this.language) })
        .onClick(() => { this.nameDraft = this.projectName; this.renaming = true; })
      MenuItem({ content: lumenText('制作副本', this.language) }).onClick(() => this.onDuplicate())
      MenuItem({ content: lumenText('删除项目', this.language) }).onClick(() => this.onRequestDelete())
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
            .onClick(() => { if (!this.renaming) this.action(); })
        } else {
          LumenIcon({ name: 'layers', iconSize: 34, color: this.tokens().iconActive })
            .onClick(() => { if (!this.renaming) this.action(); })
        }
        if (this.raw) {
          Text('RAW')
            .fontSize(10)
            .fontColor('#FFFFFF')
            .padding({ left: 7, right: 7, top: 3, bottom: 3 })
            .borderRadius(8)
            .backgroundColor('#66000000')
            .position({ x: 10, y: 14 })
        }
        Button({ type: ButtonType.Normal, stateEffect: true }) {
          Stack({ alignContent: Alignment.Center }) {
            LumenOverflowIcon({ iconSize: 20, color: '#FFFFFF' })
          }
          .width(28)
          .height(28)
          .borderRadius(14)
          .backgroundColor('#66000000')
        }
          .width(44)
          .height(44)
          .padding(0)
          .borderRadius(22)
          .backgroundColor(Color.Transparent)
          .accessibilityText(lumenText('项目操作', this.language))
          .position({ x: 200, y: 0 })
          .bindMenu(this.projectMenu, { placement: Placement.BottomRight })
      }
      .width('100%')
      .height(128)
      .backgroundColor(this.tokens().panelMuted)

      Column({ space: 4 }) {
        if (this.renaming) {
          TextInput({ text: this.nameDraft, placeholder: lumenText('项目名称', this.language) }).width('100%').height(48)
            .fontSize(LUMEN_METRICS.fontSm).backgroundColor(this.tokens().control)
            .onChange((value: string): void => { this.nameDraft = value; })
          Row({ space: 8 }) {
            Button(lumenText('取消', this.language)).height(48).layoutWeight(1).backgroundColor(this.tokens().control)
              .onClick(() => { this.renaming = false; })
            Button(lumenText('保存', this.language)).height(48).layoutWeight(1).fontColor(this.tokens().accentText)
              .backgroundColor(this.tokens().accent).enabled(this.nameDraft.trim() !== '')
              .onClick(() => { this.onRename(this.nameDraft); this.renaming = false; })
          }.width('100%')
        } else {
          Text(this.projectName)
            .fontSize(LUMEN_METRICS.fontMd).fontWeight(FontWeight.Medium)
            .fontColor(this.tokens().textPrimary).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .onClick(() => this.action())
        }
        Text(lumenText(this.updatedLabel, this.language))
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.tokens().textTertiary)
          .onClick(() => { if (!this.renaming) this.action(); })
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
  }
}

/** 风光专项入口卡片；只描述输入、结果和点击事件，不了解工作流执行细节。 */
@Component
export struct LumenWorkflowCard {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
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
      Row({ space: 12 }) {
        Stack({ alignContent: Alignment.Center }) {
          LumenIcon({ name: this.iconName, iconSize: 28,
            color: this.isEnabled ? this.tokens().iconActive : this.tokens().icon })
        }.width(52).height(52).borderRadius(14).backgroundColor(this.tokens().panelMuted)
        Column({ space: 4 }) {
          Row({ space: 6 }) {
            Text(lumenText(this.title, this.language))
              .layoutWeight(1)
              .fontSize(LUMEN_METRICS.fontMd)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.tokens().textPrimary)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (this.statusLabel !== '' && this.statusLabel !== '可用') {
              Text(lumenText(this.statusLabel, this.language)).fontSize(10)
                .fontColor(this.isEnabled ? this.tokens().accent : this.tokens().textTertiary)
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(6).backgroundColor(this.tokens().control)
            } else if (this.routeOnly) {
              Text(lumenText('路线', this.language)).fontSize(10).fontColor(this.tokens().textTertiary)
            }
          }.width('100%')
          Text(lumenText(this.inputLabel, this.language))
            .width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(lumenText(this.resultLabel, this.language))
            .width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textSecondary)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1).alignItems(HorizontalAlign.Start)
      }
      .width('100%').alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .height(92)
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .borderRadius(LUMEN_METRICS.radiusMd)
    .backgroundColor(this.tokens().panel)
    .border({ width: 1, color: this.tokens().divider })
    .enabled(this.isEnabled)
    .onClick(() => this.action())
  }
}

/**
 * 展示层保留历史入口类型供旧工作流恢复使用；首页只展示本版可用工具。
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

export type LumenHomeActionId = 'recent' | 'projects' | 'import' | 'gallery' | 'raw' | 'clipboard' | 'clipboard-authorized' | 'new-canvas' |
  'batch-export' | 'service-status' | 'feedback';
export type LumenHomeJobActionId = 'candidates' | 'save-video' | 'save-sequence' | 'save-image' |
  'open-project' | 'open-workbench' | 'resume' | 'pause' | 'cancel';

/**
 * 首页完整布局。项目仓库、文件选择器与任务执行仍在页面，组件只消费展示快照并
 * 回传语义动作；新人调整首页排版时不需要阅读 RAW、渲染和工作流 Service。
 */
@Component
export struct LumenHomeShell {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop importMessage: string = '';
  @Prop importEnabled: boolean = true;
  @Prop totalProjectCount: number = 0;
  @Prop workflowStatusMessage: string = '';
  @Prop canUndoDelete: boolean = false;
  @Prop recoveryProjectName: string = '';
  @Prop recoveryOccurredAt: string = '';
  @Prop projects: LumenHomeProjectPresentation[] = [];
  @Prop workflows: LumenHomeWorkflowPresentation[] = [];
  @Prop jobs: LumenHomeJobPresentation[] = [];
  @State private showImportMenu: boolean = false;
  onAction: (id: LumenHomeActionId) => void = () => {};
  onOpenProject: (projectId: string) => void = () => {};
  onSelectWorkflow: (kind: LumenHomeWorkflowKind) => void = () => {};
  onJobAction: (id: LumenHomeJobActionId, job: WorkflowJob) => void = () => {};
  onUndoDelete: () => void = () => {};
  onOpenSettings: () => void = () => {};
  onRecover: () => void = () => {};
  onIgnoreRecovery: () => void = () => {};

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }

  @Builder
  private importMenu() {
    Column({ space: 10 }) {
      Text(lumenText('从剪贴板导入照片', this.language)).fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.tokens().textPrimary)
      LumenPasteImageButton({ isDarkMode: this.isDarkMode, isEnabled: this.importEnabled,
        action: (): void => { this.showImportMenu = false; this.onAction('clipboard-authorized'); } })
      Text(lumenText('仅在点击粘贴时读取', this.language)).fontSize(LUMEN_METRICS.fontXs)
        .fontColor(this.tokens().textTertiary)
    }.padding(16).width(240).alignItems(HorizontalAlign.Start)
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
  private workflowRail() {
    Column() {
      Row() {
        Text(lumenText('风光专项', this.language)).fontSize(LUMEN_METRICS.fontLg).fontWeight(FontWeight.Medium)
          .fontColor(this.tokens().textPrimary)
        Blank()
        Text(lumenText('多张照片合成', this.language))
          .fontSize(10).fontColor(this.tokens().textTertiary)
      }.width('100%').height(46).padding({ left: 16, right: 16 })
        .border({ width: { bottom: 1 }, color: this.tokens().divider })
      List({ space: 10 }) {
        ForEach(this.workflows, (workflow: LumenHomeWorkflowPresentation) => {
          ListItem() {
            LumenWorkflowCard({
              isDarkMode: this.isDarkMode, iconName: workflow.iconName, title: workflow.title,
              inputLabel: workflow.inputLabel, resultLabel: workflow.resultLabel,
              routeOnly: workflow.routeOnly, statusLabel: workflow.statusLabel,
              action: (): void => this.onSelectWorkflow(workflow.kind)
            })
          }.width('100%')
        }, (workflow: LumenHomeWorkflowPresentation): string => workflow.kind)
        if (this.workflows.length === 0) {
          ListItem() {
            Text(lumenText('暂无可用的风光工具', this.language))
              .width('100%').fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textTertiary).lineHeight(20)
              .padding({ top: 16, bottom: 16 })
          }.width('100%')
        }
      }
      .width('100%').layoutWeight(1).padding({ left: 12, right: 12, top: 0, bottom: 20 })
      .alignListItem(ListItemAlign.Start).scrollBar(BarState.Auto)
    }
    .width(292).height('100%').backgroundColor(this.tokens().sideBar)
    .border({ width: { left: 1 }, color: this.tokens().divider })
  }

  build() {
    Column() {
      LumenHomeHeader({
        isDarkMode: this.isDarkMode, subtitle: '鸿蒙专业修图工作台',
        onOpenProjects: (): void => this.onAction('projects'), onOpenSettings: this.onOpenSettings
      })
      Row() {
        Scroll() {
          Column({ space: 16 }) {
            if (this.recoveryProjectName !== '') {
              Row({ space: 16 }) {
                Column({ space: 4 }) {
                  Text(lumenText('上次编辑未正常结束', this.language)).fontSize(LUMEN_METRICS.fontMd).fontWeight(FontWeight.Medium)
                    .fontColor(this.tokens().textPrimary)
                  Text(`${this.recoveryProjectName} · ${this.recoveryOccurredAt}`)
                    .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textSecondary).maxLines(1)
                }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                Button(lumenText('忽略', this.language)).height(48).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textSecondary)
                  .backgroundColor(this.tokens().control).borderRadius(10).onClick(() => this.onIgnoreRecovery())
                Button(lumenText('恢复', this.language)).height(48).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().accentText)
                  .backgroundColor(this.tokens().accent).borderRadius(10).onClick(() => this.onRecover())
              }.width('100%').padding(16).borderRadius(14).backgroundColor(this.tokens().panelMuted)
                .border({ width: 1, color: this.tokens().warning })
            }

            Row() {
              Text(lumenText('开始', this.language)).fontSize(LUMEN_METRICS.fontLg).fontWeight(FontWeight.Medium)
                .fontColor(this.tokens().textPrimary)
              Blank()
              Button(lumenText('更多导入方式', this.language)).height(44).fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.tokens().textSecondary).backgroundColor(Color.Transparent)
                .enabled(this.importEnabled).onClick(() => { this.showImportMenu = !this.showImportMenu; })
                .bindPopup(this.showImportMenu, { builder: this.importMenu, placement: Placement.BottomRight,
                  onStateChange: (event: HomeImportMenuState): void => { if (!event.isVisible) this.showImportMenu = false; } })
            }.width('100%').height(44).padding({ bottom: 4 })
              .border({ width: { bottom: 1 }, color: this.tokens().divider })

            Row({ space: 12 }) {
              LumenHomeActionTile({
                isDarkMode: this.isDarkMode, title: '从图库打开', iconName: 'folder',
                detail: '选择图库中的照片', isEnabled: this.importEnabled,
                action: (): void => this.onAction('gallery')
              })
              LumenHomeActionTile({
                isDarkMode: this.isDarkMode, title: '从文件打开', iconName: 'folder',
                detail: '浏览设备与云盘中的照片', isEnabled: this.importEnabled,
                action: (): void => this.onAction('import')
              })
              LumenHomeActionTile({
                isDarkMode: this.isDarkMode, title: '新建画布', iconName: 'layers',
                detail: '空白、纯色或预设尺寸',
                action: (): void => this.onAction('new-canvas')
              })
            }.width('100%')

            if (this.canUndoDelete) {
              LumenGhostButton({ isDarkMode: this.isDarkMode, label: lumenText('撤销删除', this.language), action: this.onUndoDelete })
            }

            if (this.importMessage !== '' && this.importMessage !== '尚未导入文件' &&
              !this.importMessage.endsWith('个本地项目')) {
              Text(lumenText(this.importMessage, this.language)).fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.tokens().textSecondary).maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }

            Row() {
              Column({ space: 3 }) {
                Text(lumenText('最近项目', this.language)).fontSize(LUMEN_METRICS.fontLg).fontWeight(FontWeight.Medium)
                  .fontColor(this.tokens().textPrimary)
                Text(this.projects.length === 0 ? lumenText('打开一张照片后，项目会自动出现在这里。', this.language) :
                  lumenText('接着完成最近的作品', this.language))
                  .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
              }.alignItems(HorizontalAlign.Start)
              Blank()
              Button(`${lumenText('全部', this.language)} ${this.totalProjectCount} →`).height(44)
                .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().accent).backgroundColor(Color.Transparent)
                .accessibilityText(lumenText('查看全部项目', this.language)).onClick(() => this.onAction('projects'))
            }.width('100%').padding({ bottom: 9 }).border({ width: { bottom: 1 }, color: this.tokens().divider })

            if (this.projects.length === 0) {
              Column({ space: 10 }) {
                LumenIcon({ name: 'folder', iconSize: 32, color: this.tokens().icon })
                Text(lumenText('还没有项目', this.language)).fontSize(LUMEN_METRICS.fontMd).fontWeight(FontWeight.Medium)
                  .fontColor(this.tokens().textPrimary)
                Text(lumenText('从上方打开照片或创建画布，项目会自动保存在本机。', this.language))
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
                Text(lumenText('进行中的任务', this.language)).fontSize(LUMEN_METRICS.fontLg).fontWeight(FontWeight.Medium)
                  .fontColor(this.tokens().textPrimary)
                if (this.workflowStatusMessage !== '') {
                  Text(lumenText(this.workflowStatusMessage, this.language)).fontSize(LUMEN_METRICS.fontXs)
                    .fontColor(this.tokens().textTertiary).maxLines(2)
                }
                ForEach(this.jobs, (item: LumenHomeJobPresentation) => {
                  this.jobRow(item)
                }, (item: LumenHomeJobPresentation): string => item.job.jobId)
              }.width('100%').alignItems(HorizontalAlign.Start)
            }
          }.width('100%').alignItems(HorizontalAlign.Start)
            .padding({ left: 28, right: 28, top: 12, bottom: 36 })
        }.layoutWeight(1).height('100%').align(Alignment.TopStart).scrollBar(BarState.Off)
        this.workflowRail()
      }.width('100%').layoutWeight(1).alignItems(VerticalAlign.Top)
    }.width('100%').height('100%').backgroundColor(this.tokens().background)
  }
}
