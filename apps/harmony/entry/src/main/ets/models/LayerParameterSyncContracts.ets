/** 调用方可只覆盖需要变化的类别开关。 */
export interface LayerParameterSyncOptions {
  exposure?: boolean;
  whiteBalance?: boolean;
  tone?: boolean;
  color?: boolean;
  toneCurve?: boolean;
  hsl?: boolean;
  landscapeDetail?: boolean;
  lut?: boolean;
  lens?: boolean;
  perspective?: boolean;
  crop?: boolean;
  localAdjustments?: boolean;
}

/** 保存于项目文档的上次同组同步范围；全部为显式布尔值，避免版本升级时默认值漂移。 */
export interface LayerParameterSyncSelection {
  exposure: boolean;
  whiteBalance: boolean;
  tone: boolean;
  color: boolean;
  toneCurve: boolean;
  hsl: boolean;
  landscapeDetail: boolean;
  lut: boolean;
  lens: boolean;
  perspective: boolean;
  crop: boolean;
  localAdjustments: boolean;
}

/** 参数同步弹窗中的明确目标；源图层不会混入此列表。 */
export interface LayerParameterSyncTarget {
  layerId: string;
  name: string;
  selected: boolean;
  locked: boolean;
}
