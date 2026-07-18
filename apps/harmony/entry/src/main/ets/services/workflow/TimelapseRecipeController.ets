import { TimelapseKeyframe } from '../../models/LandscapeWorkflow';
import {
  copyTimelapseKeyframes,
  interpolateTimelapseKeyframe,
  normalizeTimelapseKeyframes
} from './TimelapseKeyframeMath';

export type TimelapseRecipeGradeField =
  'exposure' | 'temperature' | 'tint' | 'contrast' | 'saturation' |
  'highlights' | 'shadows' | 'blueSaturation' | 'skyExposure';

export interface TimelapseRecipeState {
  keyframes: TimelapseKeyframe[];
  selectedIndex: number;
  endExposureEv: number;
}

/**
 * 延时关键帧编辑控制器。
 *
 * 页面只保存响应式结果，本类集中维护取值范围、首尾关键帧保护和选中索引，避免新增
 * 调色字段时分别修改多个页面方法。插值与归一化公式仍由 TimelapseKeyframeMath 负责。
 */
export class TimelapseRecipeController {
  private static clamp(value: number, minimum: number, maximum: number): number {
    return Math.max(minimum, Math.min(maximum, value));
  }

  static update(keyframes: TimelapseKeyframe[], selectedIndex: number, endExposureEv: number,
    field: TimelapseRecipeGradeField, value: number): TimelapseRecipeState {
    if (selectedIndex < 0 || selectedIndex >= keyframes.length) {
      return { keyframes, selectedIndex, endExposureEv };
    }
    const next = copyTimelapseKeyframes(keyframes);
    if (field === 'exposure') next[selectedIndex].exposureEv = TimelapseRecipeController.clamp(value, -5, 5);
    else if (field === 'temperature') next[selectedIndex].temperature = TimelapseRecipeController.clamp(value, -100, 100);
    else if (field === 'tint') next[selectedIndex].tint = TimelapseRecipeController.clamp(value, -100, 100);
    else if (field === 'contrast') next[selectedIndex].contrast = TimelapseRecipeController.clamp(value, -100, 100);
    else if (field === 'saturation') next[selectedIndex].saturation = TimelapseRecipeController.clamp(value, -100, 100);
    else if (field === 'highlights') next[selectedIndex].highlights = TimelapseRecipeController.clamp(value, -100, 100);
    else if (field === 'shadows') next[selectedIndex].shadows = TimelapseRecipeController.clamp(value, -100, 100);
    else if (field === 'blueSaturation') {
      next[selectedIndex].blueSaturation = TimelapseRecipeController.clamp(value, -100, 100);
    } else next[selectedIndex].skyExposureEv = TimelapseRecipeController.clamp(value, -3, 3);
    return {
      keyframes: next,
      selectedIndex,
      endExposureEv: next[selectedIndex].position >= 0.9999 ? next[selectedIndex].exposureEv : endExposureEv
    };
  }

  static add(keyframes: TimelapseKeyframe[], selectedIndex: number, endExposureEv: number,
    positionPercent: number): TimelapseRecipeState {
    const position = TimelapseRecipeController.clamp(positionPercent / 100, 0.01, 0.99);
    const next = copyTimelapseKeyframes(keyframes);
    next.push(interpolateTimelapseKeyframe(next, position));
    const normalized = normalizeTimelapseKeyframes(next, endExposureEv);
    let nextSelectedIndex = selectedIndex;
    for (let index = 0; index < normalized.length; index += 1) {
      if (Math.abs(normalized[index].position - position) < 0.0001) {
        nextSelectedIndex = index;
        break;
      }
    }
    return { keyframes: normalized, selectedIndex: nextSelectedIndex, endExposureEv };
  }

  static remove(keyframes: TimelapseKeyframe[], selectedIndex: number,
    endExposureEv: number): TimelapseRecipeState {
    if (selectedIndex < 0 || selectedIndex >= keyframes.length ||
      keyframes[selectedIndex].position <= 0.0001 || keyframes[selectedIndex].position >= 0.9999) {
      return { keyframes, selectedIndex, endExposureEv };
    }
    const next: TimelapseKeyframe[] = [];
    for (let index = 0; index < keyframes.length; index += 1) {
      if (index !== selectedIndex) next.push(keyframes[index]);
    }
    const copied = copyTimelapseKeyframes(next);
    return {
      keyframes: copied,
      selectedIndex: Math.max(0, Math.min(copied.length - 1, selectedIndex - 1)),
      endExposureEv
    };
  }
}
