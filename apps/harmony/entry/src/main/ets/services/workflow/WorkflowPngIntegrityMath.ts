import { updateWorkflowCrc32 } from './WorkflowStripeMath.ts';

/**
 * 恢复帧必须有尺寸匹配的完整 IHDR 与 IEND，不能只凭非空文件复用。
 * 这是原子提交前后的轻量封套校验，不宣称代替完整 IDAT 像素解码校验。
 */
export function hasCompleteWorkflowPngEnvelope(header: Uint8Array, trailer: Uint8Array,
  byteLength: number, width: number, height: number): boolean {
  if (header.length !== 33 || trailer.length !== 12 || byteLength < 57 ||
    !Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0) return false;
  const signature = [137, 80, 78, 71, 13, 10, 26, 10];
  for (let index = 0; index < signature.length; index += 1) {
    if (header[index] !== signature[index]) return false;
  }
  const head = new DataView(header.buffer, header.byteOffset, header.byteLength);
  const tail = new DataView(trailer.buffer, trailer.byteOffset, trailer.byteLength);
  return head.getUint32(8, false) === 13 && head.getUint32(12, false) === 0x49484452 &&
    head.getUint32(16, false) === width && head.getUint32(20, false) === height &&
    head.getUint32(29, false) === updateWorkflowCrc32(0, header.subarray(12, 29)) &&
    tail.getUint32(0, false) === 0 && tail.getUint32(4, false) === 0x49454E44 &&
    tail.getUint32(8, false) === updateWorkflowCrc32(0, trailer.subarray(4, 8));
}
