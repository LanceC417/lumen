import { LUMEN_HOME_TRANSLATIONS } from './LumenHomeTranslations';
import { LUMEN_SETTINGS_TRANSLATIONS } from './LumenSettingsTranslations';
import { LUMEN_EDITOR_TRANSLATIONS } from './LumenEditorTranslations';
import { LUMEN_DIALOG_TRANSLATIONS } from './LumenDialogTranslations';
import { LUMEN_WORKFLOW_TRANSLATIONS } from './LumenWorkflowTranslations';
import { LUMEN_WORKFLOW_ERROR_TRANSLATIONS } from './LumenWorkflowErrorTranslations';
import { LUMEN_COMPATIBILITY_TRANSLATIONS } from './LumenCompatibilityTranslations';
import { translateLumenDynamic } from './LumenDynamicTranslations';

/**
 * 只翻译显示边界的产品文案。中文源文案仍可作为历史动作/命令标识；用户输入、
 * 项目名、路径不应调用此函数。参数显式传入，使 ArkUI 能追踪语言变化并重新绘制。
 */
export function lumenText(source: string, language: string): string {
  if (!language.toLowerCase().startsWith('en')) return source;
  return translateAtDepth(source, 0);
}

function translateAtDepth(source: string, depth: number): string {
  // 错误可能逐层附带上下文；限制嵌套深度，避免异常文本耗尽渲染线程调用栈。
  if (depth >= 12) return source;
  const fixed = LUMEN_SETTINGS_TRANSLATIONS[source] ?? LUMEN_HOME_TRANSLATIONS[source] ??
    LUMEN_EDITOR_TRANSLATIONS[source] ?? LUMEN_DIALOG_TRANSLATIONS[source] ??
    LUMEN_WORKFLOW_TRANSLATIONS[source] ?? LUMEN_WORKFLOW_ERROR_TRANSLATIONS[source] ??
    LUMEN_COMPATIBILITY_TRANSLATIONS[source];
  // 对象原型上的 constructor/toString 等名称不是词条，也不能作为 Text 的值返回。
  if (typeof fixed === 'string') return fixed;
  return translateLumenDynamic(source, (part: string): string => translateAtDepth(part, depth + 1)) ?? source;
}
