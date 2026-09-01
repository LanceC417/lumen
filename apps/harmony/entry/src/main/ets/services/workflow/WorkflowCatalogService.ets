import {
  LandscapeWorkflowKind,
  WorkflowContract,
  WorkflowDiagnostic,
  WorkflowParameters,
  WorkflowStageContract
} from '../../models/LandscapeWorkflow';
import { util } from '@kit.ArkTS';
import { resolvePanoramaProjection } from './PanoramaProjectionPolicy';
import {
  isWorkflowRawExtension,
  workflowAllowsMixedDimensions,
  workflowInputExtensions
} from './WorkflowAssetPreflightMath';
import {
  defaultTimelapseKeyframes,
  normalizeTimelapseKeyframes
} from './TimelapseKeyframeMath';
import {
  normalizeOutputColorProfile,
  outputColorProfileFailure,
  supportsOutputColorProfile
} from '../render/ColorProfileMath';

/**
 * V1 风光工作流合同目录。
 *
 * 目录声明输入边界与阶段，不宣称对应算法已在 ArkTS 中实现。实际引擎通过
 * engineId 领取 ready job，并且必须用真实 checkpoint、进度和输出回报结果。
 */
export class WorkflowCatalogService {
  static getContract(kind: LandscapeWorkflowKind): WorkflowContract {
    switch (kind) {
      case 'hdr':
        return WorkflowCatalogService.createContract(
          'lumen.hdr', kind, 'HDR 合成', 'lumen.native.hdr.v1', 2, 9, 3,
          workflowAllowsMixedDimensions(kind),
          WorkflowCatalogService.stages([
            'decode:读取素材', 'align:对齐', 'merge:HDR 合成', 'tone-map:色调映射', 'write:写入结果'
          ])
        );
      case 'focus-stack':
        return WorkflowCatalogService.createContract(
          'lumen.focus-stack', kind, '景深合成', 'lumen.native.focus-stack.v1', 2, 200, 8,
          workflowAllowsMixedDimensions(kind),
          WorkflowCatalogService.stages([
            'decode:读取素材', 'align:对齐', 'focus-map:计算清晰区域', 'blend:融合', 'write:写入结果'
          ])
        );
      case 'stack':
        return WorkflowCatalogService.createContract(
          'lumen.stack', kind, '图像堆栈', 'lumen.native.stack.v1', 2, 500, 10,
          workflowAllowsMixedDimensions(kind),
          WorkflowCatalogService.stages([
            'decode:读取素材', 'align:对齐', 'accumulate:堆栈计算', 'normalize:归一化', 'write:写入结果'
          ])
        );
      case 'panorama':
        return WorkflowCatalogService.createContract(
          'lumen.panorama', kind, '全景拼接', 'lumen.native.panorama.v1', 2, 100, 6,
          workflowAllowsMixedDimensions(kind),
          WorkflowCatalogService.stages([
            'decode:读取素材', 'features:特征匹配', 'solve:求解相机位置', 'warp:投影变换',
            'seam:接缝融合', 'write:写入结果'
          ])
        );
      case 'milky-way-star-reduction':
        return WorkflowCatalogService.createContract(
          'lumen.milky-way-star-reduction', kind, '银河堆栈与缩星', 'lumen.native.star-reduction.v1', 1, 100, 10,
          workflowAllowsMixedDimensions(kind),
          WorkflowCatalogService.stages([
            'decode:读取素材', 'align:对齐星空', 'accumulate:堆栈降噪', 'detect-stars:检测恒星',
            'reduce-stars:缩星', 'reconstruct:重建背景', 'write:写入结果'
          ])
        );
      case 'timelapse':
        return WorkflowCatalogService.createContract(
          'lumen.timelapse', kind, '延时摄影', 'lumen.native.timelapse.v1', 2, 500, 120,
          workflowAllowsMixedDimensions(kind),
          WorkflowCatalogService.stages([
            'decode:读取素材', 'analyze:分析序列', 'deflicker:去闪烁', 'render:渲染序列', 'write:写入结果'
          ])
        );
      default:
        throw new Error('不支持的风光工作流');
    }
  }

  static listContracts(): WorkflowContract[] {
    return [
      WorkflowCatalogService.getContract('hdr'),
      WorkflowCatalogService.getContract('focus-stack'),
      WorkflowCatalogService.getContract('stack'),
      WorkflowCatalogService.getContract('panorama'),
      WorkflowCatalogService.getContract('milky-way-star-reduction'),
      WorkflowCatalogService.getContract('timelapse')
    ];
  }

  static isAcceptedExtension(kind: LandscapeWorkflowKind, extension: string): boolean {
    return WorkflowCatalogService.getContract(kind).acceptedExtensions.indexOf(extension.toLowerCase()) >= 0;
  }

  static isRawExtension(extension: string): boolean {
    return isWorkflowRawExtension(extension);
  }

  static createDefaultParameters(kind: LandscapeWorkflowKind): WorkflowParameters {
    const parameters: WorkflowParameters = {
      alignImages: true,
      outputColorProfile: 'sRGB'
    };
    switch (kind) {
      case 'hdr':
        parameters.hdrMergeMode = 'natural-fusion';
        parameters.hdrDeghostStrength = 50;
        parameters.hdrToneCompression = 50;
        break;
      case 'focus-stack':
        parameters.focusDepthSmoothing = 35;
        break;
      case 'stack':
        parameters.stackBlendMethod = 'average';
        parameters.stackIntent = 'denoise';
        parameters.stackOutlierRejection = 60;
        parameters.stackMotionSmoothing = 100;
        parameters.stackFrameExposureSeconds = 1;
        parameters.stackObjectSensitivity = 70;
        parameters.stackMotionObjectDecisions = [];
        parameters.stackTrailGapRepairRadius = 1;
        break;
      case 'panorama':
        parameters.panoramaProjection = 'auto';
        parameters.panoramaCropToContent = true;
        parameters.panoramaControlPoints = [];
        parameters.panoramaHorizonDegrees = 0;
        break;
      case 'milky-way-star-reduction':
        parameters.starReductionRadius = 2;
        parameters.starReductionStrength = 45;
        parameters.milkyWayTransientSensitivity = 65;
        parameters.milkyWayTransientDecisions = [];
        break;
      case 'timelapse':
        parameters.timelapseFramesPerSecond = 25;
        parameters.timelapseDeflickerStrength = 80;
        parameters.timelapseEndExposureEv = 0;
        parameters.timelapseKeyframes = defaultTimelapseKeyframes(0);
        parameters.timelapseStabilizationStrength = 100;
        parameters.timelapseLuminanceRoiPercent = 60;
        parameters.timelapseBadFramePolicy = 'exclude';
        parameters.timelapseBadFrameDecisions = [];
        // 默认走已接入的系统 H.264 + MP4 封装；用户仍可明确选择无损 PNG 序列。
        parameters.timelapseOutputFormat = 'mp4';
        break;
      default:
        break;
    }
    return parameters;
  }

  static validateParameters(kind: LandscapeWorkflowKind, parameters: WorkflowParameters,
    subjectId: string): WorkflowDiagnostic[] {
    const diagnostics: WorkflowDiagnostic[] = [];
    if (parameters === undefined || parameters === null || typeof parameters.alignImages !== 'boolean') {
      diagnostics.push(WorkflowCatalogService.error(
        'PARAMETERS_INVALID', subjectId, '工作流参数不完整', '重新打开工作流并确认参数。'
      ));
      return diagnostics;
    }
    const outputProfile = typeof parameters.outputColorProfile === 'string'
      ? normalizeOutputColorProfile(parameters.outputColorProfile) : undefined;
    if (outputProfile === undefined) {
      diagnostics.push(WorkflowCatalogService.error(
        'OUTPUT_PROFILE_UNSUPPORTED', subjectId, '输出色彩空间缺失或不受支持',
        '请选择 sRGB、Display P3 或 Adobe RGB。'
      ));
    } else if (kind === 'timelapse' && parameters.timelapseOutputFormat === 'mp4' &&
      !supportsOutputColorProfile('MP4', outputProfile)) {
      diagnostics.push(WorkflowCatalogService.error(
        'OUTPUT_PROFILE_UNSUPPORTED', subjectId,
        outputColorProfileFailure('MP4', outputProfile),
        '改用 sRGB，或选择 PNG 图像序列输出。'
      ));
    }

    switch (kind) {
      case 'hdr':
        if (parameters.hdrMergeMode !== undefined && parameters.hdrMergeMode !== 'natural-fusion' &&
          parameters.hdrMergeMode !== 'radiance-32f') {
          diagnostics.push(WorkflowCatalogService.error(
            'HDR_MODE_INVALID', subjectId, 'HDR 合成模式无效', '重新选择加权曝光融合或 32F 浮点合成模式。'
          ));
        }
        WorkflowCatalogService.requireRange(
          diagnostics, parameters.hdrDeghostStrength, 0, 100, 'HDR_DEGHOST_INVALID', subjectId,
          'HDR 去鬼影强度必须在 0 到 100 之间'
        );
        WorkflowCatalogService.requireRange(
          diagnostics, parameters.hdrToneCompression, 0, 100, 'HDR_TONE_INVALID', subjectId,
          'HDR 色调压缩必须在 0 到 100 之间'
        );
        break;
      case 'focus-stack':
        WorkflowCatalogService.requireRange(
          diagnostics, parameters.focusDepthSmoothing, 0, 100, 'FOCUS_SMOOTHING_INVALID', subjectId,
          '景深过渡平滑度必须在 0 到 100 之间'
        );
        break;
      case 'stack':
        if (parameters.stackBlendMethod !== 'average' && parameters.stackBlendMethod !== 'median' &&
          parameters.stackBlendMethod !== 'maximum' && parameters.stackBlendMethod !== 'minimum') {
          diagnostics.push(WorkflowCatalogService.error(
            'STACK_METHOD_INVALID', subjectId, '堆栈混合方式无效', '重新选择平均、中值、最大值或最小值。'
          ));
        }
        if (parameters.stackIntent !== undefined && parameters.stackIntent !== 'denoise' &&
          parameters.stackIntent !== 'long-exposure' && parameters.stackIntent !== 'remove-people' &&
          parameters.stackIntent !== 'light-trails') {
          diagnostics.push(WorkflowCatalogService.error(
            'STACK_INTENT_INVALID', subjectId, '堆栈拍摄目标无效',
            '重新选择降噪、长曝光、去人或星轨/光轨。'
          ));
        }
        if (parameters.stackOutlierRejection !== undefined) {
          WorkflowCatalogService.requireRange(
            diagnostics, parameters.stackOutlierRejection, 0, 100, 'STACK_REJECTION_INVALID', subjectId,
            '降噪离群值剔除强度必须在 0 到 100 之间'
          );
        }
        if (parameters.stackMotionSmoothing !== undefined) {
          WorkflowCatalogService.requireRange(
            diagnostics, parameters.stackMotionSmoothing, 0, 100, 'STACK_SMOOTHING_INVALID', subjectId,
            '长曝光运动平滑度必须在 0 到 100 之间'
          );
        }
        if (parameters.stackFrameExposureSeconds !== undefined) {
          WorkflowCatalogService.requireRange(
            diagnostics, parameters.stackFrameExposureSeconds, 0.01, 3600, 'STACK_EXPOSURE_INVALID', subjectId,
            '单帧曝光时间必须在 0.01 到 3600 秒之间'
          );
        }
        if (parameters.stackObjectSensitivity !== undefined) {
          WorkflowCatalogService.requireRange(
            diagnostics, parameters.stackObjectSensitivity, 0, 100, 'STACK_OBJECT_INVALID', subjectId,
            '移动对象检测灵敏度必须在 0 到 100 之间'
          );
        }
        if (parameters.stackMotionObjectDecisions !== undefined) {
          if (!Array.isArray(parameters.stackMotionObjectDecisions) ||
            parameters.stackMotionObjectDecisions.length > 64) {
            diagnostics.push(WorkflowCatalogService.error(
              'STACK_OBJECT_DECISIONS_INVALID', subjectId,
              '运动区域候选决定数量无效', '重新分析运动区域并逐项确认。'
            ));
          } else {
            const decisionIds: string[] = [];
            for (let index = 0; index < parameters.stackMotionObjectDecisions.length; index += 1) {
              const decision = parameters.stackMotionObjectDecisions[index];
              const validId = decision !== undefined && decision !== null &&
                typeof decision.candidateId === 'string' &&
                /^[A-Za-z0-9_-]{1,80}$/.test(decision.candidateId) &&
                decisionIds.indexOf(decision.candidateId) < 0;
              if (!validId || (decision.action !== 'delete' && decision.action !== 'keep')) {
                diagnostics.push(WorkflowCatalogService.error(
                  'STACK_OBJECT_DECISION_INVALID', subjectId,
                  `第 ${index + 1} 个运动区域候选决定无效`, '重新分析运动区域并逐项确认。'
                ));
              } else {
                decisionIds.push(decision.candidateId);
              }
            }
          }
        }
        if (parameters.stackTrailGapRepairRadius !== undefined) {
          WorkflowCatalogService.requireRange(
            diagnostics, parameters.stackTrailGapRepairRadius, 0, 3, 'STACK_TRAIL_REPAIR_INVALID', subjectId,
            '轨迹断点修补半径必须在 0 到 3 像素之间'
          );
        }
        break;
      case 'panorama':
        if (parameters.panoramaProjection !== 'auto' && parameters.panoramaProjection !== 'perspective' &&
          parameters.panoramaProjection !== 'cylindrical' && parameters.panoramaProjection !== 'spherical') {
          diagnostics.push(WorkflowCatalogService.error(
            'PANORAMA_PROJECTION_INVALID', subjectId, '全景投影方式无效', '重新选择自动或透视平面投影。'
          ));
        } else {
          const projection = resolvePanoramaProjection(parameters.panoramaProjection);
          if (projection.notice !== '') {
            const warning = WorkflowCatalogService.error(
              'PANORAMA_PROJECTION_LEGACY_FALLBACK', subjectId, projection.notice,
              '如需重新计算，请确认透视平面输出；相机标定投影将在验证后开放。'
            );
            warning.severity = 'warning';
            diagnostics.push(warning);
          }
        }
        if (typeof parameters.panoramaCropToContent !== 'boolean') {
          diagnostics.push(WorkflowCatalogService.error(
            'PANORAMA_CROP_INVALID', subjectId, '全景裁切参数无效', '重新设置是否自动裁切。'
          ));
        }
        if (parameters.panoramaHorizonDegrees !== undefined) {
          WorkflowCatalogService.requireRange(
            diagnostics, parameters.panoramaHorizonDegrees, -15, 15,
            'PANORAMA_HORIZON_INVALID', subjectId, '全景地平线校正必须在 -15° 到 15° 之间'
          );
        }
        if (parameters.panoramaControlPoints !== undefined) {
          if (!Array.isArray(parameters.panoramaControlPoints) || parameters.panoramaControlPoints.length > 64) {
            diagnostics.push(WorkflowCatalogService.error(
              'PANORAMA_CONTROL_POINTS_INVALID', subjectId, '全景控制点数量无效', '删除多余控制点后重试。'
            ));
          } else {
            for (let index = 0; index < parameters.panoramaControlPoints.length; index += 1) {
              const point = parameters.panoramaControlPoints[index];
              const coordinatesValid = point !== undefined && point !== null &&
                typeof point.controlPointId === 'string' && point.controlPointId.trim() !== '' &&
                typeof point.referenceAssetId === 'string' && point.referenceAssetId.trim() !== '' &&
                typeof point.currentAssetId === 'string' && point.currentAssetId.trim() !== '' &&
                point.referenceAssetId !== point.currentAssetId &&
                Number.isFinite(point.referenceX) && point.referenceX >= 0 && point.referenceX <= 1 &&
                Number.isFinite(point.referenceY) && point.referenceY >= 0 && point.referenceY <= 1 &&
                Number.isFinite(point.currentX) && point.currentX >= 0 && point.currentX <= 1 &&
                Number.isFinite(point.currentY) && point.currentY >= 0 && point.currentY <= 1;
              if (!coordinatesValid) {
                diagnostics.push(WorkflowCatalogService.error(
                  'PANORAMA_CONTROL_POINT_INVALID', subjectId,
                  `第 ${index + 1} 对全景控制点无效`, '重新选择这对控制点或将其删除。'
                ));
              }
            }
          }
        }
        break;
      case 'milky-way-star-reduction':
        WorkflowCatalogService.requireRange(
          diagnostics, parameters.starReductionRadius, 0.5, 8, 'STAR_RADIUS_INVALID', subjectId,
          '缩星半径必须在 0.5 到 8 之间'
        );
        WorkflowCatalogService.requireRange(
          diagnostics, parameters.starReductionStrength, 0, 100, 'STAR_STRENGTH_INVALID', subjectId,
          '缩星强度必须在 0 到 100 之间'
        );
        if (parameters.milkyWayTransientSensitivity !== undefined) {
          WorkflowCatalogService.requireRange(
            diagnostics, parameters.milkyWayTransientSensitivity, 0, 100,
            'GALAXY_TRANSIENT_SENSITIVITY_INVALID', subjectId,
            '星空轨迹候选检测灵敏度必须在 0 到 100 之间'
          );
        }
        if (parameters.milkyWayTransientDecisions !== undefined) {
          if (!Array.isArray(parameters.milkyWayTransientDecisions) ||
            parameters.milkyWayTransientDecisions.length > 48) {
            diagnostics.push(WorkflowCatalogService.error(
              'GALAXY_TRANSIENT_DECISIONS_INVALID', subjectId,
              '星空轨迹候选决定数量无效', '重新分析轨迹候选并逐项确认。'
            ));
          } else {
            const decisionIds: string[] = [];
            for (let index = 0; index < parameters.milkyWayTransientDecisions.length; index += 1) {
              const decision = parameters.milkyWayTransientDecisions[index];
              const validId = decision !== undefined && decision !== null &&
                typeof decision.candidateId === 'string' &&
                /^[A-Za-z0-9_-]{1,80}$/.test(decision.candidateId) &&
                decisionIds.indexOf(decision.candidateId) < 0;
              if (!validId || (decision.action !== 'delete' && decision.action !== 'keep' &&
                decision.action !== 'separate-output')) {
                diagnostics.push(WorkflowCatalogService.error(
                  'GALAXY_TRANSIENT_DECISION_INVALID', subjectId,
                  `第 ${index + 1} 个星空轨迹候选决定无效`, '重新分析轨迹候选并逐项确认。'
                ));
              } else {
                decisionIds.push(decision.candidateId);
              }
            }
          }
        }
        break;
      case 'timelapse':
        WorkflowCatalogService.requireRange(
          diagnostics, parameters.timelapseFramesPerSecond, 1, 120, 'TIMELAPSE_FPS_INVALID', subjectId,
          '延时帧率必须在 1 到 120 之间'
        );
        if (parameters.timelapseOutputFormat !== 'mp4' && parameters.timelapseOutputFormat !== 'image-sequence') {
          diagnostics.push(WorkflowCatalogService.error(
            'TIMELAPSE_FORMAT_INVALID', subjectId, '延时输出格式无效', '重新选择 MP4 或图像序列。'
          ));
        }
        if (parameters.timelapseDeflickerStrength !== undefined) {
          WorkflowCatalogService.requireRange(
            diagnostics, parameters.timelapseDeflickerStrength, 0, 100,
            'TIMELAPSE_DEFLICKER_INVALID', subjectId, '延时去闪强度必须在 0 到 100 之间'
          );
        }
        if (parameters.timelapseEndExposureEv !== undefined) {
          WorkflowCatalogService.requireRange(
            diagnostics, parameters.timelapseEndExposureEv, -5, 5, 'TIMELAPSE_TREND_INVALID', subjectId,
            '延时结束曝光关键帧必须在 -5 到 5 EV 之间'
          );
        }
        try {
          normalizeTimelapseKeyframes(
            parameters.timelapseKeyframes,
            parameters.timelapseEndExposureEv === undefined ? 0 : parameters.timelapseEndExposureEv
          );
        } catch (_error) {
          diagnostics.push(WorkflowCatalogService.error(
            'TIMELAPSE_KEYFRAMES_INVALID', subjectId,
            '延时关键帧无效或超过 24 个', '检查关键帧位置及参数范围后重试。'
          ));
        }
        if (parameters.timelapseStabilizationStrength !== undefined) {
          WorkflowCatalogService.requireRange(
            diagnostics, parameters.timelapseStabilizationStrength, 0, 100,
            'TIMELAPSE_STABILIZATION_INVALID', subjectId, '延时稳定强度必须在 0 到 100 之间'
          );
        }
        if (parameters.timelapseLuminanceRoiPercent !== undefined) {
          WorkflowCatalogService.requireRange(
            diagnostics, parameters.timelapseLuminanceRoiPercent, 10, 100,
            'TIMELAPSE_ROI_INVALID', subjectId, '延时中央亮度测光范围必须在 10% 到 100% 之间'
          );
        }
        if (parameters.timelapseBadFramePolicy !== undefined &&
          parameters.timelapseBadFramePolicy !== 'keep' && parameters.timelapseBadFramePolicy !== 'exclude') {
          diagnostics.push(WorkflowCatalogService.error(
            'TIMELAPSE_BAD_FRAME_POLICY_INVALID', subjectId,
            '延时坏帧处理策略无效', '重新选择保留或自动剔除坏帧。'
          ));
        }
        if (parameters.timelapseBadFrameDecisions !== undefined) {
          if (!Array.isArray(parameters.timelapseBadFrameDecisions) ||
            parameters.timelapseBadFrameDecisions.length > 500) {
            diagnostics.push(WorkflowCatalogService.error(
              'TIMELAPSE_BAD_FRAME_DECISIONS_INVALID', subjectId,
              '延时逐帧决定数量无效', '重新打开序列检查并逐帧确认。'
            ));
          } else {
            const assetIds: string[] = [];
            for (let index = 0; index < parameters.timelapseBadFrameDecisions.length; index += 1) {
              const decision = parameters.timelapseBadFrameDecisions[index];
              const validId = decision !== undefined && decision !== null &&
                typeof decision.assetId === 'string' && /^[A-Za-z0-9_-]{1,80}$/.test(decision.assetId) &&
                assetIds.indexOf(decision.assetId) < 0;
              if (!validId || typeof decision.included !== 'boolean') {
                diagnostics.push(WorkflowCatalogService.error(
                  'TIMELAPSE_BAD_FRAME_DECISION_INVALID', subjectId,
                  `第 ${index + 1} 个延时逐帧决定无效`, '重新打开序列检查并逐帧确认。'
                ));
              } else {
                assetIds.push(decision.assetId);
              }
            }
          }
        }
        break;
      default:
        break;
    }
    return diagnostics;
  }

  private static createContract(contractId: string, workflowKind: LandscapeWorkflowKind, displayName: string,
    engineId: string, minimumAssetCount: number, maximumAssetCount: number, recommendedAssetCount: number,
    allowMixedDimensions: boolean, stages: WorkflowStageContract[]): WorkflowContract {
    return {
      contractId,
      contractVersion: 1,
      workflowKind,
      displayName,
      engineId,
      minimumAssetCount,
      maximumAssetCount,
      recommendedAssetCount,
      acceptedExtensions: workflowInputExtensions(),
      allowMixedDimensions,
      stages
    };
  }

  private static stages(definitions: string[]): WorkflowStageContract[] {
    const stages: WorkflowStageContract[] = [];
    for (let index = 0; index < definitions.length; index++) {
      const definition = definitions[index];
      const separator = definition.indexOf(':');
      stages.push({
        stageId: definition.substring(0, separator),
        displayName: definition.substring(separator + 1),
        checkpointRequired: index > 0
      });
    }
    return stages;
  }

  private static requireRange(diagnostics: WorkflowDiagnostic[], value: number | undefined, minimum: number,
    maximum: number, code: string, subjectId: string, message: string): void {
    if (value === undefined || !Number.isFinite(value) || value < minimum || value > maximum) {
      diagnostics.push(WorkflowCatalogService.error(code, subjectId, message, '调整参数后重新提交任务。'));
    }
  }

  private static error(code: string, subjectId: string, message: string,
    recoverySuggestion: string): WorkflowDiagnostic {
    return {
      id: util.generateRandomUUID(),
      occurredAt: new Date().toISOString(),
      severity: 'error',
      scope: 'task',
      code,
      subjectId,
      message,
      recoverySuggestion
    };
  }
}
