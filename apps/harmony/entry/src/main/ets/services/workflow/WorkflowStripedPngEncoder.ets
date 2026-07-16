import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import {
  createWorkflowStoredDeflateBlock,
  updateWorkflowAdler32,
  updateWorkflowCrc32
} from './WorkflowStripeMath';

const PNG_SIGNATURE: Uint8Array = new Uint8Array([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
const PNG_IDAT_TYPE: Uint8Array = new Uint8Array([0x49, 0x44, 0x41, 0x54]);
const DEFLATE_BLOCK_LIMIT: number = 65_535;

export interface WorkflowStripedPngProgress {
  completedRows: number;
  totalRows: number;
}

export type WorkflowStripedPngProgressHandler = (progress: WorkflowStripedPngProgress) => void;
export type WorkflowStripedPngCheckpoint = () => void;

interface DeflateStreamState {
  block: Uint8Array;
  fill: number;
  adler: number;
}

/**
 * 从磁盘 RGBA8888 行流式生成合法 PNG。使用 stored-deflate，文件较大但编码峰值仅为
 * 一行 + 64 KiB，不创建整图 PixelMap；工作流完成后仍由系统 ImageSource 校验 IHDR。
 */
export class WorkflowStripedPngEncoder {
  static async encode(
    rawPath: string,
    outputPath: string,
    width: number,
    height: number,
    checkpoint?: WorkflowStripedPngCheckpoint,
    progressHandler?: WorkflowStripedPngProgressHandler
  ): Promise<void> {
    const pixelBytes = width * height * 4;
    if (!Number.isSafeInteger(pixelBytes) || width <= 0 || height <= 0 ||
      !fileIo.accessSync(rawPath) || fileIo.statSync(rawPath).size !== pixelBytes) {
      throw new Error('流式 PNG 的 RGBA 原始文件尺寸无效');
    }
    const temporaryPath = `${outputPath}.striped-part`;
    WorkflowStripedPngEncoder.removeIfPresent(temporaryPath);
    let source: fileIo.File | undefined = undefined;
    let target: fileIo.File | undefined = undefined;
    try {
      source = fileIo.openSync(rawPath, fileIo.OpenMode.READ_ONLY);
      target = fileIo.openSync(
        temporaryPath,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      WorkflowStripedPngEncoder.writeAll(target.fd, PNG_SIGNATURE);
      const ihdr = new Uint8Array(13);
      const header = new DataView(ihdr.buffer);
      header.setUint32(0, width, false);
      header.setUint32(4, height, false);
      ihdr[8] = 8;
      ihdr[9] = 6;
      ihdr[10] = 0;
      ihdr[11] = 0;
      ihdr[12] = 0;
      WorkflowStripedPngEncoder.writeChunk(target.fd, 'IHDR', ihdr);
      // 工作缓冲以 sRGB 数值空间计算。sRGB chunk 是标准 PNG 色彩声明，避免输出在
      // 色彩管理应用中落入“未标记 RGB”；宽色域请求会在提交后由 ImageKit 真正转换。
      WorkflowStripedPngEncoder.writeChunk(target.fd, 'sRGB', new Uint8Array([0]));
      WorkflowStripedPngEncoder.writeChunk(target.fd, 'IDAT', new Uint8Array([0x78, 0x01]));

      const state: DeflateStreamState = {
        block: new Uint8Array(DEFLATE_BLOCK_LIMIT),
        fill: 0,
        adler: 1
      };
      const filter = new Uint8Array([0]);
      const row = new Uint8Array(width * 4);
      for (let y = 0; y < height; y += 1) {
        WorkflowStripedPngEncoder.checkpoint(checkpoint);
        WorkflowStripedPngEncoder.readExactAt(source.fd, row, y * row.length);
        WorkflowStripedPngEncoder.appendInput(target.fd, state, filter);
        WorkflowStripedPngEncoder.appendInput(target.fd, state, row);
        if (progressHandler !== undefined) {
          progressHandler({ completedRows: y + 1, totalRows: height });
        }
        if (y % 16 === 0) {
          await WorkflowStripedPngEncoder.yieldToUi();
        }
      }
      if (state.fill <= 0) {
        throw new Error('流式 PNG 没有可编码的扫描线');
      }
      const finalBlock = createWorkflowStoredDeflateBlock(state.block.subarray(0, state.fill), true);
      WorkflowStripedPngEncoder.writeChunk(target.fd, 'IDAT', finalBlock);
      const adler = new Uint8Array(4);
      new DataView(adler.buffer).setUint32(0, state.adler, false);
      WorkflowStripedPngEncoder.writeChunk(target.fd, 'IDAT', adler);
      WorkflowStripedPngEncoder.writeChunk(target.fd, 'IEND', new Uint8Array(0));
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      fileIo.closeSync(source);
      source = undefined;
      await WorkflowStripedPngEncoder.verifyHeader(temporaryPath, width, height);
      WorkflowStripedPngEncoder.removeIfPresent(outputPath);
      fileIo.moveFileSync(temporaryPath, outputPath, 0);
      if (!fileIo.accessSync(outputPath) || fileIo.statSync(outputPath).size <= 0) {
        throw new Error('流式 PNG 原子提交后为空');
      }
    } catch (error) {
      WorkflowStripedPngEncoder.removeIfPresent(temporaryPath);
      throw error as Error;
    } finally {
      if (source !== undefined) {
        try {
          fileIo.closeSync(source);
        } catch (_error) {
        }
      }
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_error) {
        }
      }
    }
  }

  private static appendInput(fd: number, state: DeflateStreamState, bytes: Uint8Array): void {
    state.adler = updateWorkflowAdler32(state.adler, bytes);
    let sourceOffset = 0;
    while (sourceOffset < bytes.length) {
      if (state.fill === DEFLATE_BLOCK_LIMIT) {
        const block = createWorkflowStoredDeflateBlock(state.block, false);
        WorkflowStripedPngEncoder.writeChunk(fd, 'IDAT', block);
        state.fill = 0;
      }
      const copyLength = Math.min(DEFLATE_BLOCK_LIMIT - state.fill, bytes.length - sourceOffset);
      state.block.set(bytes.subarray(sourceOffset, sourceOffset + copyLength), state.fill);
      state.fill += copyLength;
      sourceOffset += copyLength;
    }
  }

  private static writeChunk(fd: number, type: string, data: Uint8Array): void {
    if (type.length !== 4) {
      throw new Error('PNG chunk 类型无效');
    }
    const typeBytes = type === 'IDAT' ? PNG_IDAT_TYPE : new Uint8Array([
      type.charCodeAt(0), type.charCodeAt(1), type.charCodeAt(2), type.charCodeAt(3)
    ]);
    const length = new Uint8Array(4);
    new DataView(length.buffer).setUint32(0, data.length, false);
    WorkflowStripedPngEncoder.writeAll(fd, length);
    WorkflowStripedPngEncoder.writeAll(fd, typeBytes);
    WorkflowStripedPngEncoder.writeAll(fd, data);
    let crc = updateWorkflowCrc32(0, typeBytes);
    crc = updateWorkflowCrc32(crc, data);
    const checksum = new Uint8Array(4);
    new DataView(checksum.buffer).setUint32(0, crc, false);
    WorkflowStripedPngEncoder.writeAll(fd, checksum);
  }

  private static readExactAt(fd: number, target: Uint8Array, position: number): void {
    fileIo.lseek(fd, position, fileIo.WhenceType.SEEK_SET);
    let completed = 0;
    while (completed < target.length) {
      const remaining = target.length - completed;
      const buffer = new ArrayBuffer(remaining);
      const read = fileIo.readSync(fd, buffer, { offset: 0, length: remaining });
      if (read <= 0) {
        throw new Error('RGBA 原始文件提前结束');
      }
      target.set(new Uint8Array(buffer, 0, read), completed);
      completed += read;
    }
  }

  private static writeAll(fd: number, bytes: Uint8Array): void {
    let completed = 0;
    while (completed < bytes.length) {
      const remaining = bytes.subarray(completed);
      const written = fileIo.writeSync(fd, remaining.buffer.slice(
        remaining.byteOffset, remaining.byteOffset + remaining.byteLength
      ));
      if (written <= 0) {
        throw new Error('写入 PNG 时没有写入任何数据');
      }
      completed += written;
    }
  }

  private static async verifyHeader(path: string, width: number, height: number): Promise<void> {
    let opened: fileIo.File | undefined = undefined;
    let source: image.ImageSource | undefined = undefined;
    try {
      opened = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      source = image.createImageSource(opened.fd);
      if (source === undefined) {
        throw new Error('系统无法识别流式 PNG');
      }
      const info = await source.getImageInfo(0);
      if (info.size.width !== width || info.size.height !== height) {
        throw new Error('流式 PNG 复检尺寸不一致');
      }
    } finally {
      if (source !== undefined) {
        try {
          await source.release();
        } catch (_error) {
        }
      }
      if (opened !== undefined) {
        try {
          fileIo.closeSync(opened);
        } catch (_error) {
        }
      }
    }
  }

  private static checkpoint(handler?: WorkflowStripedPngCheckpoint): void {
    if (handler !== undefined) {
      handler();
    }
  }

  private static removeIfPresent(path: string): void {
    try {
      if (fileIo.accessSync(path)) {
        fileIo.unlinkSync(path);
      }
    } catch (_error) {
    }
  }

  private static async yieldToUi(): Promise<void> {
    return new Promise<void>((resolve: () => void) => setTimeout(resolve, 0));
  }
}
