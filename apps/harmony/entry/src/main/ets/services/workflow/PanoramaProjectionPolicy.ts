export interface PanoramaProjectionDecision {
  requested: string;
  effective: 'perspective';
  notice: string;
}

/**
 * 当前单应图只有平面投影证据，不能用画布宽度猜焦距后称为球面相机模型。
 * 旧配方字段仍可解析/恢复；重新运行时明确报告平面回退，不修改已保存配方或旧成片。
 */
export function resolvePanoramaProjection(requested: string | undefined): PanoramaProjectionDecision {
  const value = requested ?? 'auto';
  if (value !== 'auto' && value !== 'perspective' && value !== 'cylindrical' && value !== 'spherical') {
    throw new RangeError('全景投影方式无效');
  }
  return {
    requested: value,
    effective: 'perspective',
    notice: value === 'cylindrical' || value === 'spherical'
      ? '旧配方的柱面或球面投影尚无相机标定支持；本次将使用透视平面投影，原配方与已有成片不变'
      : ''
  };
}
