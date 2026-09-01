import { bundleManager } from '@kit.AbilityKit';
import { LumenSettingsPage } from '../components/LumenSettingsPage';
import { LumenFormatCompatibilityPage } from '../components/LumenFormatCompatibilityPage';
import { AppPreferences, LumenColorMode, LumenLanguage } from '../models/AppPreferences';
import { FormatCompatibilityModel } from '../models/FormatCompatibility';
import { AppPreferencesService } from '../services/settings/AppPreferencesService';
import { FormatCompatibilityService } from '../services/settings/FormatCompatibilityService';

/** I/O 留在页面编排层；共享设置组件只渲染值与发出语义动作。 */
@Component
export struct SettingsPageSection {
  @StorageLink('lumenIsDarkMode') private isDarkMode: boolean = true;
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @StorageLink('lumenColorMode') private colorMode: string = 'system';
  @StorageLink('lumenReduceMotion') private reduceMotion: boolean = false;
  @StorageLink('lumenSettingsSaving') private busy: boolean = false;
  @State private message: string = '';
  @State private version: string = '';
  @Prop showCompatibility: boolean = false;
  private compatibility: FormatCompatibilityModel = FormatCompatibilityService.snapshot();
  onClose: () => void = () => {};
  onOpenCompatibility: () => void = () => {};
  onCloseCompatibility: () => void = () => {};
  onFeedback: () => void = () => {};
  onGuide: () => void = () => {};

  aboutToAppear(): void {
    try {
      this.version = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT).versionName;
    } catch (_error) { this.version = '—'; }
  }

  private async update(language: LumenLanguage, colorMode: LumenColorMode, reduceMotion: boolean): Promise<void> {
    if (this.busy) return;
    const context = this.getUIContext().getHostContext();
    if (context === undefined) { this.message = '设置保存失败，请重试。'; return; }
    this.message = '';
    const next: AppPreferences = { language: language, colorMode: colorMode, reduceMotion: reduceMotion };
    try { await AppPreferencesService.save(context, next); }
    catch (_error) { this.message = '设置保存失败，请重试。'; }
  }

  build() {
    if (this.showCompatibility) {
      LumenFormatCompatibilityPage({ isDarkMode: this.isDarkMode, language: this.language,
        sections: this.compatibility.sections, cameras: this.compatibility.verifiedCameras,
        onClose: this.onCloseCompatibility })
    } else {
      LumenSettingsPage({ isDarkMode: this.isDarkMode, language: this.language, colorMode: this.colorMode,
      reduceMotion: this.reduceMotion, busy: this.busy, message: this.message, version: this.version,
      onClose: this.onClose, onFeedback: this.onFeedback, onGuide: this.onGuide,
      onCompatibility: this.onOpenCompatibility,
      onLanguage: (value: LumenLanguage): void => { void this.update(value, this.colorMode as LumenColorMode, this.reduceMotion); },
      onColorMode: (value: LumenColorMode): void => { void this.update(this.language as LumenLanguage, value, this.reduceMotion); },
      onReduceMotion: (value: boolean): void => { void this.update(this.language as LumenLanguage, this.colorMode as LumenColorMode, value); }
      })
    }
  }
}
