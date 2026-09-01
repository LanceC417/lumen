import { WorkflowRawRasterStore as RawRasterStore } from './WorkflowExecutionRuntimeService';
import {
  PanoramaChannelStatistics,
  PanoramaSeamPath,
  PanoramaTransformBounds
} from './PanoramaAlignmentMath';
import { ProjectiveTransform } from './ProjectiveAlignmentMath';

/** 全景条带融合阶段需要的单帧磁盘像素、几何姿态和光度补偿。 */
export interface PanoramaWarpStore {
  frameIndex: number;
  store: RawRasterStore;
  pose: ProjectiveTransform;
  inversePose: ProjectiveTransform;
  bounds: PanoramaTransformBounds;
  gains: PanoramaChannelStatistics;
  photometricSampleCount?: number;
  seam?: PanoramaSeamPath;
}
