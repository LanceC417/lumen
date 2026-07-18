/** 字体来源只描述项目数据，不包含字体文件的加载与注册行为。 */
export type FontChoiceSource = 'default' | 'system' | 'imported';

/**
 * 页面与组件之间传递的字体选项。
 *
 * 该契约放在 models 中，避免展示组件为了一个数据类型反向依赖字体仓库服务。
 */
export interface FontChoice {
  id: string;
  label: string;
  family: string;
  uri: string;
  source: FontChoiceSource;
}
