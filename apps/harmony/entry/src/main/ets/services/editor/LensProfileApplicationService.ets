import { EditorSession } from '../../models/EditorSession';
import { GeometryTransformParameters } from '../../models/GeometryContracts';
import { EditorSessionService } from './EditorSessionService';
import { applyLensProfileToGeometry } from '../render/LensProfileMath';
import type { ResolvedLensProfile } from '../render/LensProfileMath';

/** L3 非破坏镜头档案应用边界；只写图层几何配方，源像素与原文件永不覆盖。 */
export class LensProfileApplicationService {
  static apply(session: EditorSession, layerId: string,
    resolved: ResolvedLensProfile): EditorSession {
    const current = EditorSessionService.getLayerGeometry(session, layerId);
    if (current.lensProfile !== undefined &&
      current.lensProfile.profileId === resolved.provenance.profileId &&
      current.lensProfile.profileVersion === resolved.provenance.profileVersion &&
      current.lensProfile.resolvedCoefficientsFingerprint === resolved.provenance.resolvedCoefficientsFingerprint) {
      return session;
    }
    const next = applyLensProfileToGeometry(current as Record<string, unknown>, resolved) as GeometryTransformParameters;
    return EditorSessionService.setLayerGeometry(session, layerId, next);
  }
}
