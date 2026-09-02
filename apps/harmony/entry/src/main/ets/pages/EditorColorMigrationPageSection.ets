import { LumenColorMigrationDialog } from '../components/LumenColorMigrationDialog';
import { DocumentColorInputReference } from '../models/DocumentColorPipeline';
import { resolveResponsiveModalDimension } from '../services/editor/DesktopInputMath';
import { EditorChromePageState } from './IndexPageState';
import {
  EditorColorMigrationPageBridge,
  EditorColorMigrationPageController
} from './EditorColorMigrationPageController';

/** M4B 页面组装层；状态与 Index 共享，视觉组件仍只接收展示值与语义动作。 */
@Component
export struct EditorColorMigrationPageSection {
  @ObjectLink chrome: EditorChromePageState;
  @Prop isDarkMode: boolean = true;
  @Prop viewportWidth: number = 1280;
  @Prop viewportHeight: number = 800;
  bridgeProvider: () => EditorColorMigrationPageBridge = (): EditorColorMigrationPageBridge => {
    throw new Error('项目色彩迁移桥接尚未连接');
  };
  private controller: EditorColorMigrationPageController = new EditorColorMigrationPageController();

  private reference(): DocumentColorInputReference {
    return this.chrome.colorMigrationReference === 'SCENE_REFERRED' ?
      'SCENE_REFERRED' : 'DISPLAY_REFERRED';
  }

  build() {
    LumenColorMigrationDialog({
      isDarkMode: this.isDarkMode,
      modalWidth: resolveResponsiveModalDimension(660, this.viewportWidth, 32, 280),
      modalHeight: resolveResponsiveModalDimension(700, this.viewportHeight, 40, 360),
      selectedReference: this.reference(),
      displayAvailable: this.controller.assess(this.bridgeProvider(), 'DISPLAY_REFERRED').available,
      displayBlocker: this.controller.assess(this.bridgeProvider(), 'DISPLAY_REFERRED').blocker,
      sceneAvailable: this.controller.assess(this.bridgeProvider(), 'SCENE_REFERRED').available,
      sceneBlocker: this.controller.assess(this.bridgeProvider(), 'SCENE_REFERRED').blocker,
      recipeLayerCount: this.controller.assess(this.bridgeProvider(), this.reference()).recipeLayerCount,
      disclosures: this.controller.assess(this.bridgeProvider(), this.reference()).disclosures,
      message: this.chrome.colorMigrationMessage,
      onClose: (): void => this.controller.close(this.bridgeProvider()),
      onSelectReference: (reference: DocumentColorInputReference): void =>
        this.controller.select(this.bridgeProvider(), reference),
      onConfirm: (): void => this.controller.confirm(this.bridgeProvider())
    })
  }
}
