import { picker } from '@kit.CoreFileKit';
import {
  LumenFontImportResult,
  LumenGeneralLayerDraft
} from '../components/LumenGeneralLayerDialog';
import { FontChoice } from '../models/FontContracts';
import { FontRepositoryService } from '../services/editor/FontRepositoryService';
import { LayerCreationPageState } from './IndexPageState';

/** 文字图层字体枚举、去重、导入和 UI 注册控制器。 */
export class TextFontPageController {
  private appendChoice(choices: FontChoice[], choice: FontChoice): void {
    for (let index = 0; index < choices.length; index += 1) {
      if (choices[index].id === choice.id ||
        (choices[index].family === choice.family && choices[index].uri === choice.uri)) return;
    }
    choices.push(choice);
  }

  collect(uiContext: UIContext, draft: LumenGeneralLayerDraft): FontChoice[] {
    const choices: FontChoice[] = [FontRepositoryService.defaultChoice()];
    if (draft.textFontSource !== 'default') {
      this.appendChoice(choices, {
        id: `${draft.textFontSource}:${draft.textFontUri}`,
        label: draft.textFontFamily,
        family: draft.textFontFamily,
        uri: draft.textFontUri,
        source: draft.textFontSource
      });
    }
    try {
      const fontManager = uiContext.getFont();
      const names = fontManager.getSystemFontList();
      // 同一字体可能返回多个样式；去重后最多展示 96 个，避免 Pad 面板过载。
      for (let index = 0; index < names.length && choices.length < 97; index += 1) {
        try {
          const info = fontManager.getFontByName(names[index]);
          const choice = FontRepositoryService.systemChoice(
            names[index], info.family === '' ? info.fullName : info.family, info.path
          );
          if (choice !== undefined) this.appendChoice(choices, choice);
        } catch (_fontError) {
        }
      }
    } catch (_error) {
      // Pad 可能不开放系统字体枚举；系统默认与文件导入仍然可用。
    }
    return choices;
  }

  async importFont(uiContext: UIContext, state: LayerCreationPageState): Promise<LumenFontImportResult> {
    if (state.generalLayerBusy) return { message: '图层正在生成，请稍后再导入字体' };
    const context = uiContext.getHostContext();
    if (context === undefined) return { message: '无法访问本机字体目录，请重新打开项目' };
    try {
      const options = new picker.DocumentSelectOptions();
      options.fileSuffixFilters = ['字体|ttf,otf'];
      options.maxSelectNumber = 1;
      const uris = await new picker.DocumentViewPicker(context).select(options);
      if (uris.length === 0) return { message: '已取消导入字体' };
      const choice = await FontRepositoryService.importFont(context, uris[0]);
      try {
        uiContext.getFont().registerFont({ familyName: choice.family, familySrc: choice.uri });
      } catch (_registerError) {
        // Drawing 栅格器已验证字体；UI 注册失败不影响文字 PNG 与导出一致性。
      }
      return { choice, message: `已导入字体：${choice.family}` };
    } catch (error) {
      return { message: (error as Error).message };
    }
  }
}
