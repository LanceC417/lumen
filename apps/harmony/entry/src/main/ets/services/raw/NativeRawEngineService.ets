import { RawProbeResult } from '../../models/ImageProbeContracts';

// 原生 RAW 桥接的 ArkTS 占位层。
// 当前版本先保证 ArkTS 编译与 RAW fallback 稳定；真正的 NAPI/C++ 接入放在后续版本。
export class NativeRawEngineService {
  static canUseNativeProbe(): boolean {
    return false;
  }

  static registerBridge(): boolean {
    return false;
  }

  static async probe(_uri: string): Promise<RawProbeResult | undefined> {
    return undefined;
  }
}
