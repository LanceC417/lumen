import { createHash, randomUUID } from "node:crypto";
import { constants } from "node:fs";
import {
  access,
  mkdir,
  open,
  readFile,
  rename,
  rm,
  stat,
  unlink
} from "node:fs/promises";
import { join } from "node:path";
import type {
  FeedbackAttachmentKind,
  FeedbackAttachmentMediaType,
  FeedbackAttachmentRef,
  FeedbackAttachmentUpload
} from "@lumen/shared";

export const MAX_FEEDBACK_ATTACHMENTS = 3;
export const MAX_FEEDBACK_IMAGE_BYTES = 5 * 1024 * 1024;
export const MAX_FEEDBACK_DIAGNOSTIC_BYTES = 128 * 1024;
export const MAX_FEEDBACK_ATTACHMENT_TOTAL_BYTES = 8 * 1024 * 1024;
export const MAX_FEEDBACK_REQUEST_BODY_BYTES = 12 * 1024 * 1024;

const attachmentKinds = new Set<FeedbackAttachmentKind>(["screenshot", "diagnostic", "image"]);
const attachmentMediaTypes = new Set<FeedbackAttachmentMediaType>(["image/jpeg", "image/png", "text/plain"]);
const safeIdentifierPattern = /^[A-Za-z0-9_-]{3,200}$/;
const base64Pattern = /^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/;

export class FeedbackAttachmentValidationError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "FeedbackAttachmentValidationError";
  }
}

/**
 * V1 使用本机私有目录保存反馈附件。文件名只由服务端 ID 构成，展示名仅作为元数据；
 * 因此客户端传入的路径片段不会参与磁盘寻址。
 */
export class FeedbackAttachmentStore {
  constructor(private readonly rootDirectory: string) {}

  async initialize(): Promise<void> {
    await mkdir(this.rootDirectory, { recursive: true, mode: 0o700 });
  }

  async saveAll(
    feedbackId: string,
    uploads: FeedbackAttachmentUpload[],
    createdAt: string
  ): Promise<FeedbackAttachmentRef[]> {
    assertSafeIdentifier(feedbackId, "反馈 ID");
    validateFeedbackAttachmentUploads(uploads);
    if (uploads.length === 0) {
      return [];
    }

    const directory = this.feedbackDirectory(feedbackId);
    await mkdir(directory, { recursive: true, mode: 0o700 });
    const refs: FeedbackAttachmentRef[] = [];
    try {
      for (const upload of uploads) {
        const bytes = decodeAndValidateUpload(upload);
        const id = `att_${randomUUID()}`;
        const path = this.attachmentPath(feedbackId, id);
        await writeFileAtomically(path, bytes);
        refs.push({
          id,
          kind: upload.kind,
          fileName: upload.fileName.trim(),
          mediaType: upload.mediaType,
          byteLength: bytes.byteLength,
          sha256: createHash("sha256").update(bytes).digest("hex"),
          createdAt
        });
      }
      return refs;
    } catch (error) {
      await rm(directory, { recursive: true, force: true });
      throw error;
    }
  }

  async read(feedbackId: string, attachment: FeedbackAttachmentRef): Promise<Buffer | undefined> {
    assertSafeIdentifier(feedbackId, "反馈 ID");
    assertSafeIdentifier(attachment.id, "附件 ID");
    try {
      const path = this.attachmentPath(feedbackId, attachment.id);
      const metadata = await stat(path);
      if (!metadata.isFile() || metadata.size !== attachment.byteLength
        || metadata.size < 1 || metadata.size > MAX_FEEDBACK_IMAGE_BYTES) {
        return undefined;
      }
      const bytes = await readFile(path);
      const digest = createHash("sha256").update(bytes).digest("hex");
      return digest === attachment.sha256 ? bytes : undefined;
    } catch (error) {
      if (isMissingFileError(error)) {
        return undefined;
      }
      throw error;
    }
  }

  async delete(feedbackId: string, attachmentId: string): Promise<void> {
    assertSafeIdentifier(feedbackId, "反馈 ID");
    assertSafeIdentifier(attachmentId, "附件 ID");
    try {
      await unlink(this.attachmentPath(feedbackId, attachmentId));
    } catch (error) {
      if (!isMissingFileError(error)) {
        throw error;
      }
    }
  }

  async deleteFeedback(feedbackId: string): Promise<void> {
    assertSafeIdentifier(feedbackId, "反馈 ID");
    await rm(this.feedbackDirectory(feedbackId), { recursive: true, force: true });
  }

  private feedbackDirectory(feedbackId: string): string {
    return join(this.rootDirectory, feedbackId);
  }

  private attachmentPath(feedbackId: string, attachmentId: string): string {
    return join(this.feedbackDirectory(feedbackId), `${attachmentId}.bin`);
  }
}

export function validateFeedbackAttachmentUploads(value: unknown): asserts value is FeedbackAttachmentUpload[] {
  if (!Array.isArray(value) || value.length > MAX_FEEDBACK_ATTACHMENTS) {
    throw new FeedbackAttachmentValidationError(`附件数量必须在 0 到 ${MAX_FEEDBACK_ATTACHMENTS} 个之间`);
  }
  let totalBytes = 0;
  for (const item of value) {
    if (!isRecord(item)
      || !isSafeClientIdentifier(item.clientAttachmentId)
      || !attachmentKinds.has(item.kind as FeedbackAttachmentKind)
      || !isSafeDisplayFileName(item.fileName)
      || !attachmentMediaTypes.has(item.mediaType as FeedbackAttachmentMediaType)
      || !Number.isInteger(item.byteLength)
      || (item.byteLength as number) < 1
      || typeof item.dataBase64 !== "string") {
      throw new FeedbackAttachmentValidationError("附件字段缺失或格式错误");
    }
    const upload = item as unknown as FeedbackAttachmentUpload;
    validateKindAndSize(upload);
    const maximumEncodedLength = Math.ceil(upload.byteLength / 3) * 4;
    if (upload.dataBase64.length !== maximumEncodedLength
      || upload.dataBase64.length > Math.ceil(MAX_FEEDBACK_IMAGE_BYTES / 3) * 4
      || !base64Pattern.test(upload.dataBase64)) {
      throw new FeedbackAttachmentValidationError("附件编码长度或格式无效");
    }
    totalBytes += upload.byteLength;
  }
  if (totalBytes > MAX_FEEDBACK_ATTACHMENT_TOTAL_BYTES) {
    throw new FeedbackAttachmentValidationError("附件总大小超过 8 MiB");
  }
}

function decodeAndValidateUpload(upload: FeedbackAttachmentUpload): Buffer {
  const bytes = Buffer.from(upload.dataBase64, "base64");
  if (bytes.byteLength !== upload.byteLength) {
    throw new FeedbackAttachmentValidationError("附件声明大小与实际数据不一致");
  }
  if (upload.mediaType === "image/png" && !hasPngSignature(bytes)) {
    throw new FeedbackAttachmentValidationError("PNG 附件内容与声明格式不一致");
  }
  if (upload.mediaType === "image/jpeg" && !hasJpegSignature(bytes)) {
    throw new FeedbackAttachmentValidationError("JPEG 附件内容与声明格式不一致");
  }
  if (upload.mediaType === "text/plain") {
    try {
      const decoded = new TextDecoder("utf-8", { fatal: true }).decode(bytes);
      if (decoded.includes("\u0000")) {
        throw new Error("NUL");
      }
    } catch (_error) {
      throw new FeedbackAttachmentValidationError("诊断附件必须是 UTF-8 纯文本");
    }
  }
  if (upload.mediaType === "image/png" || upload.mediaType === "image/jpeg") {
    return sanitizeFeedbackImage(bytes, upload.mediaType);
  }
  return bytes;
}

/**
 * 反馈图片只保留成像数据与渲染所需块。JPEG 的 EXIF/IPTC/注释和 PNG 的文本、EXIF、
 * 时间块都可能携带 GPS、设备或编辑历史，因此在写盘前统一剥离。
 */
export function sanitizeFeedbackImage(
  bytes: Buffer,
  mediaType: "image/jpeg" | "image/png"
): Buffer {
  return mediaType === "image/jpeg" ? stripJpegMetadata(bytes) : stripPngMetadata(bytes);
}

function stripJpegMetadata(bytes: Buffer): Buffer {
  if (!hasJpegSignature(bytes)) {
    throw new FeedbackAttachmentValidationError("JPEG 附件内容与声明格式不一致");
  }
  const chunks: Buffer[] = [bytes.subarray(0, 2)];
  let offset = 2;
  while (offset < bytes.length) {
    const markerStart = offset;
    if (bytes[offset] !== 0xff) {
      throw new FeedbackAttachmentValidationError("JPEG 附件结构无效");
    }
    while (offset < bytes.length && bytes[offset] === 0xff) offset += 1;
    if (offset >= bytes.length) break;
    const marker = bytes[offset] as number;
    offset += 1;
    if (marker === 0xd9) {
      chunks.push(bytes.subarray(markerStart, offset));
      return Buffer.concat(chunks);
    }
    if (marker === 0xda) {
      if (offset + 2 > bytes.length) {
        throw new FeedbackAttachmentValidationError("JPEG 扫描段无效");
      }
      const scanLength = bytes.readUInt16BE(offset);
      if (scanLength < 2 || offset + scanLength > bytes.length) {
        throw new FeedbackAttachmentValidationError("JPEG 扫描段无效");
      }
      const scanStart = markerStart;
      offset += scanLength;
      // 渐进 JPEG 可包含多个扫描段；只跨越转义 FF00 和重启标记，随后回到段解析。
      // 不能保留首个 SOS 后的全部字节，否则后续 EXIF/注释会绕过隐私清理。
      while (offset < bytes.length) {
        if (bytes[offset] !== 0xff) { offset += 1; continue; }
        const candidate = offset;
        while (offset < bytes.length && bytes[offset] === 0xff) offset += 1;
        const nextMarker = bytes[offset];
        if (nextMarker === 0x00 || (nextMarker !== undefined && nextMarker >= 0xd0 && nextMarker <= 0xd7)) {
          offset += 1;
          continue;
        }
        offset = candidate;
        break;
      }
      chunks.push(bytes.subarray(scanStart, offset));
      continue;
    }
    if (marker === 0x01 || (marker >= 0xd0 && marker <= 0xd7)) {
      chunks.push(bytes.subarray(markerStart, offset));
      continue;
    }
    if (offset + 2 > bytes.length) {
      throw new FeedbackAttachmentValidationError("JPEG 数据段无效");
    }
    const segmentLength = bytes.readUInt16BE(offset);
    const segmentEnd = offset + segmentLength;
    if (segmentLength < 2 || segmentEnd > bytes.length) {
      throw new FeedbackAttachmentValidationError("JPEG 数据段无效");
    }
    const applicationMarker = marker >= 0xe0 && marker <= 0xef;
    const renderingApplicationMarker = marker === 0xe0 ||
      (marker === 0xe2 && bytes.toString('ascii', offset + 2, offset + 14) === 'ICC_PROFILE\u0000') ||
      (marker === 0xee && bytes.toString('ascii', offset + 2, offset + 7) === 'Adobe');
    const carriesPrivateMetadata = marker === 0xfe || (applicationMarker && !renderingApplicationMarker);
    if (!carriesPrivateMetadata) chunks.push(bytes.subarray(markerStart, segmentEnd));
    offset = segmentEnd;
  }
  throw new FeedbackAttachmentValidationError("JPEG 文件缺少有效结束段");
}

function stripPngMetadata(bytes: Buffer): Buffer {
  if (!hasPngSignature(bytes)) {
    throw new FeedbackAttachmentValidationError("PNG 附件内容与声明格式不一致");
  }
  // 未知私有辅助块同样可能包含位置或设备信息；仅保留图像和色彩解释所需数据。
  const renderingTypes = new Set(["IHDR", "PLTE", "IDAT", "IEND", "tRNS", "cHRM", "gAMA",
    "iCCP", "sBIT", "sRGB", "bKGD", "cICP", "mDCV", "cLLI"]);
  const chunks: Buffer[] = [bytes.subarray(0, 8)];
  let offset = 8;
  let foundEnd = false;
  while (offset + 12 <= bytes.length) {
    const dataLength = bytes.readUInt32BE(offset);
    const chunkEnd = offset + 12 + dataLength;
    if (chunkEnd > bytes.length) {
      throw new FeedbackAttachmentValidationError("PNG 数据块长度无效");
    }
    const type = bytes.toString("ascii", offset + 4, offset + 8);
    if (renderingTypes.has(type)) chunks.push(bytes.subarray(offset, chunkEnd));
    offset = chunkEnd;
    if (type === "IEND") {
      foundEnd = true;
      break;
    }
  }
  if (!foundEnd || offset !== bytes.length) {
    throw new FeedbackAttachmentValidationError("PNG 文件缺少有效 IEND 数据块");
  }
  return Buffer.concat(chunks);
}

function validateKindAndSize(upload: FeedbackAttachmentUpload): void {
  if (upload.kind === "diagnostic") {
    if (upload.mediaType !== "text/plain" || upload.byteLength > MAX_FEEDBACK_DIAGNOSTIC_BYTES) {
      throw new FeedbackAttachmentValidationError("诊断附件必须是 128 KiB 以内的纯文本");
    }
    return;
  }
  if (upload.mediaType !== "image/jpeg" && upload.mediaType !== "image/png") {
    throw new FeedbackAttachmentValidationError("截图或图片附件必须是 JPEG/PNG");
  }
  if (upload.byteLength > MAX_FEEDBACK_IMAGE_BYTES) {
    throw new FeedbackAttachmentValidationError("单张图片附件不能超过 5 MiB");
  }
}

function hasPngSignature(bytes: Buffer): boolean {
  const signature = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];
  return bytes.length >= signature.length
    && signature.every((value, index) => bytes[index] === value);
}

function hasJpegSignature(bytes: Buffer): boolean {
  return bytes.length >= 4
    && bytes[0] === 0xff && bytes[1] === 0xd8
    && bytes[bytes.length - 2] === 0xff && bytes[bytes.length - 1] === 0xd9;
}

async function writeFileAtomically(path: string, bytes: Buffer): Promise<void> {
  const temporaryPath = `${path}.${process.pid}.${Date.now()}.tmp`;
  const handle = await open(temporaryPath, "wx", 0o600);
  try {
    await handle.writeFile(bytes);
    await handle.sync();
  } finally {
    await handle.close();
  }
  try {
    await rename(temporaryPath, path);
  } finally {
    try {
      await unlink(temporaryPath);
    } catch (error) {
      if (!isMissingFileError(error)) {
        throw error;
      }
    }
  }
}

function isSafeClientIdentifier(value: unknown): value is string {
  return typeof value === "string" && /^[A-Za-z0-9_-]{8,100}$/.test(value);
}

function isSafeDisplayFileName(value: unknown): value is string {
  return typeof value === "string"
    && value.trim().length >= 1
    && value.trim().length <= 120
    && !/[\\/\u0000-\u001f\u007f]/.test(value);
}

function assertSafeIdentifier(value: string, label: string): void {
  if (!safeIdentifierPattern.test(value)) {
    throw new Error(`${label} 无效`);
  }
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function isMissingFileError(error: unknown): boolean {
  return typeof error === "object" && error !== null && "code" in error
    && (error as NodeJS.ErrnoException).code === "ENOENT";
}

export async function feedbackAttachmentFileExists(path: string): Promise<boolean> {
  try {
    await access(path, constants.F_OK);
    return true;
  } catch {
    return false;
  }
}
