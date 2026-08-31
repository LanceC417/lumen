export const NATIVE_RAW_MINIMUM_FREE_BYTES: number = 1024 * 1024 * 1024;
export const NATIVE_RAW_MAXIMUM_EXPECTED_OUTPUT_BYTES: number = 768 * 1024 * 1024;
export const NATIVE_RAW_MAXIMUM_CONCURRENT_OUTPUTS: number = 2;

/**
 * Native TIFF 开始写入前保留系统安全空间，并额外预留一次最大预期输出。
 * 真实输出仍由 LibRaw 尺寸与目标设备样片回归校准；这里先避免在未知空间下启动大写入。
 */
export function hasNativeRawWriteBudget(freeBytes: number, totalBytes: number): boolean {
  if (!Number.isSafeInteger(freeBytes) || !Number.isSafeInteger(totalBytes) ||
    freeBytes < 0 || totalBytes <= 0 || freeBytes > totalBytes) return false;
  const systemReserve = Math.max(NATIVE_RAW_MINIMUM_FREE_BYTES, Math.ceil(totalBytes / 10));
  return freeBytes >= systemReserve + NATIVE_RAW_MAXIMUM_EXPECTED_OUTPUT_BYTES;
}

export function isManagedNativeRawCacheName(name: string): boolean {
  const normalized = name.trim().toLowerCase();
  return normalized.endsWith('.tif') || normalized.endsWith('.tiff') || normalized.endsWith('.tmp');
}
