import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { lumenText } from '../constants/LumenI18n';
import { LumenHomeProjectPresentation } from './LumenHomeComponents';
import { LumenIcon, LumenOverflowIcon } from './LumenIcon';

/** 项目库保留全部摘要，只按可见区域创建行，避免项目增加后一次加载所有封面。 */
class ProjectLibraryDataSource implements IDataSource {
  private items: LumenHomeProjectPresentation[] = [];
  private listeners: DataChangeListener[] = [];

  replace(items: LumenHomeProjectPresentation[]): void {
    this.items = items.slice();
    this.listeners.forEach((listener: DataChangeListener): void => listener.onDataReloaded());
  }

  totalCount(): number { return this.items.length; }
  getData(index: number): LumenHomeProjectPresentation { return this.items[index]; }
  registerDataChangeListener(listener: DataChangeListener): void {
    if (this.listeners.indexOf(listener) < 0) this.listeners.push(listener);
  }
  unregisterDataChangeListener(listener: DataChangeListener): void {
    const index = this.listeners.indexOf(listener);
    if (index >= 0) this.listeners.splice(index, 1);
  }
}

@Component
struct ProjectLibraryRow {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop coverAssetUri: string = '';
  @Prop projectName: string = '';
  @Prop updatedLabel: string = '';
  @State private renaming: boolean = false;
  @State private nameDraft: string = '';
  onOpen: () => void = () => {};
  onRename: (name: string) => void = () => {};
  onDuplicate: () => void = () => {};
  onRequestDelete: () => void = () => {};

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }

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
    Row({ space: 16 }) {
      Button({ type: ButtonType.Normal }) {
        if (this.coverAssetUri !== '') {
          Image(this.coverAssetUri).width('100%').height('100%').objectFit(ImageFit.Cover)
        } else {
          LumenIcon({ name: 'layers', iconSize: 28, color: this.tokens().icon })
        }
      }.width(112).height(76).padding(0).borderRadius(10).clip(true)
        .backgroundColor(this.tokens().panelMuted).enabled(!this.renaming)
        .accessibilityText(`${lumenText('打开项目', this.language)} ${this.projectName}`)
        .onClick(() => this.onOpen())
      if (this.renaming) {
        TextInput({ text: this.nameDraft, placeholder: lumenText('项目名称', this.language) })
          .layoutWeight(1).height(48).fontSize(LUMEN_METRICS.fontMd)
          .fontColor(this.tokens().textPrimary).backgroundColor(this.tokens().control)
          .onChange((value: string): void => { this.nameDraft = value; })
        Button(lumenText('取消', this.language)).height(48)
          .fontColor(this.tokens().textSecondary).backgroundColor(this.tokens().control)
          .onClick(() => { this.renaming = false; })
        Button(lumenText('保存', this.language)).height(48).enabled(this.nameDraft.trim() !== '')
          .fontColor(this.tokens().accentText).backgroundColor(this.tokens().accent)
          .onClick(() => { this.onRename(this.nameDraft); this.renaming = false; })
      } else {
        Button({ type: ButtonType.Normal }) {
          Column({ space: 8 }) {
            Text(this.projectName).width('100%').fontSize(LUMEN_METRICS.fontMd)
              .fontColor(this.tokens().textPrimary).fontWeight(FontWeight.Medium)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).textAlign(TextAlign.Start)
            Text(lumenText(this.updatedLabel, this.language)).width('100%').fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.tokens().textTertiary).maxLines(1).textAlign(TextAlign.Start)
          }.width('100%').alignItems(HorizontalAlign.Start)
        }.layoutWeight(1).height(76).padding(0).backgroundColor(Color.Transparent)
          .onClick(() => this.onOpen())
        Button({ type: ButtonType.Normal }) {
          LumenOverflowIcon({ iconSize: 20, color: this.tokens().icon })
        }.width(44).height(44).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText(lumenText('项目操作', this.language))
          .bindMenu(this.projectMenu, { placement: Placement.BottomRight })
      }
    }.width('100%').height(108).padding({ left: 16, right: 16 })
      .borderRadius(LUMEN_METRICS.radiusMd).backgroundColor(this.tokens().panelStrong)
      .border({ width: 1, color: this.tokens().divider })
  }
}

/** 完整项目管理页与首页共享仓储和操作，搜索只过滤展示，不移动或重命名文件。 */
@Component
export struct LumenProjectLibraryPage {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop searchQuery: string = '';
  @Prop totalProjectCount: number = 0;
  @Prop statusMessage: string = '';
  @Prop canUndoDelete: boolean = false;
  @Prop @Watch('refreshProjects') projects: LumenHomeProjectPresentation[] = [];
  private dataSource: ProjectLibraryDataSource = new ProjectLibraryDataSource();
  onSearchChange: (value: string) => void = () => {};
  onBack: () => void = () => {};
  onOpenProject: (projectId: string) => void = () => {};
  onBatchExport: () => void = () => {};
  onUndoDelete: () => void = () => {};
  onOpenSettings: () => void = () => {};

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }
  private refreshProjects(): void { this.dataSource.replace(this.projects); }
  aboutToAppear(): void { this.refreshProjects(); }

  build() {
    Column({ space: 0 }) {
      Row({ space: 12 }) {
        Button({ type: ButtonType.Normal }) {
          LumenIcon({ name: 'back', iconSize: 24, color: this.tokens().icon })
        }.width(48).height(48).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText(lumenText('返回首页', this.language)).onClick(() => this.onBack())
        Text(lumenText('全部项目', this.language)).fontSize(LUMEN_METRICS.fontLg)
          .fontWeight(FontWeight.Medium).fontColor(this.tokens().textPrimary)
        Text(`${this.totalProjectCount}`).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textTertiary)
        Blank()
        Button(lumenText('批量导出', this.language)).height(48).enabled(this.totalProjectCount > 0)
          .fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().accentText)
          .backgroundColor(this.tokens().accent).onClick(() => this.onBatchExport())
        Button({ type: ButtonType.Normal }) {
          LumenIcon({ name: 'settings', iconSize: 22, color: this.tokens().icon })
        }.width(48).height(48).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText(lumenText('设置', this.language)).onClick(() => this.onOpenSettings())
      }.width('100%').height(72).padding({ left: 20, right: 28 }).backgroundColor(this.tokens().topBar)
        .border({ width: { bottom: 1 }, color: this.tokens().divider })
      Column({ space: 16 }) {
        TextInput({ text: this.searchQuery, placeholder: lumenText('搜索项目名称', this.language) })
          .width('100%').height(48).fontSize(LUMEN_METRICS.fontMd)
          .fontColor(this.tokens().textPrimary).placeholderColor(this.tokens().textTertiary)
          .backgroundColor(this.tokens().control).onChange((value: string): void => this.onSearchChange(value))
        if (this.canUndoDelete) {
          Button(lumenText('撤销删除', this.language)).height(44).fontColor(this.tokens().accent)
            .backgroundColor(this.tokens().panelMuted).onClick(() => this.onUndoDelete())
        }
        if (this.statusMessage !== '' && this.statusMessage !== '尚未导入文件' &&
          !this.statusMessage.endsWith('个本地项目')) {
          Text(lumenText(this.statusMessage, this.language)).width('100%').fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.tokens().textSecondary).maxLines(2)
        }
        if (this.projects.length === 0) {
          Column({ space: 12 }) {
            LumenIcon({ name: 'folder', iconSize: 34, color: this.tokens().icon })
            Text(lumenText(this.searchQuery.trim() === '' ? '还没有项目' : '没有匹配的项目', this.language))
              .fontSize(LUMEN_METRICS.fontMd).fontColor(this.tokens().textPrimary)
            Text(lumenText(this.searchQuery.trim() === '' ? '返回首页打开照片或新建画布' : '试试其他项目名称', this.language))
              .fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textTertiary)
          }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
        } else {
          List({ space: 12 }) {
            LazyForEach(this.dataSource, (project: LumenHomeProjectPresentation) => {
              ListItem() {
                ProjectLibraryRow({ isDarkMode: this.isDarkMode, coverAssetUri: project.coverAssetUri,
                  projectName: project.projectName, updatedLabel: project.updatedLabel,
                  onOpen: (): void => this.onOpenProject(project.projectId), onRename: project.onRename,
                  onDuplicate: project.onDuplicate, onRequestDelete: project.onRequestDelete })
              }
            }, (project: LumenHomeProjectPresentation): string => project.reuseKey)
          }.width('100%').layoutWeight(1).cachedCount(2).scrollBar(BarState.Auto)
        }
      }.width('100%').layoutWeight(1).padding(28).alignItems(HorizontalAlign.Start)
    }.width('100%').height('100%').backgroundColor(this.tokens().background)
  }
}
