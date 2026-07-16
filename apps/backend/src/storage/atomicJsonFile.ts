import { constants } from "node:fs";
import {
  access,
  mkdir,
  open,
  readFile,
  rename,
  stat,
  unlink
} from "node:fs/promises";
import { dirname } from "node:path";

type Validator<T> = (value: unknown) => value is T;

interface FileReadResult<T> {
  exists: boolean;
  value?: T;
  error?: Error;
}

/**
 * A small, dependency-free JSON store for the single-process V1 backend.
 *
 * Mutations are serialized, validated before commit, fsynced and renamed in the
 * same directory. The previous valid file is kept as `.bak`; startup restores it
 * only when the primary file cannot be parsed or validated.
 */
export class AtomicJsonFile<T> {
  private state?: T;
  private operation: Promise<void> = Promise.resolve();

  constructor(
    private readonly filePath: string,
    private readonly createInitialValue: () => T,
    private readonly validator: Validator<T>
  ) {}

  async initialize(): Promise<void> {
    await this.enqueue(async () => {
      await this.ensureLoaded();
    });
  }

  async read(): Promise<T> {
    return this.enqueue(async () => {
      await this.ensureLoaded();
      return structuredClone(this.requireState());
    });
  }

  async mutate<R>(mutator: (draft: T) => R | Promise<R>): Promise<R> {
    return this.enqueue(async () => {
      await this.ensureLoaded();
      const draft = structuredClone(this.requireState());
      const result = await mutator(draft);

      if (!this.validator(draft)) {
        throw new Error(`拒绝写入无效状态文件：${this.filePath}`);
      }

      await this.writeValue(draft, true);
      this.state = draft;
      return result;
    });
  }

  private async enqueue<R>(task: () => Promise<R>): Promise<R> {
    const result = this.operation.then(task, task);
    this.operation = result.then(
      () => undefined,
      () => undefined
    );
    return result;
  }

  private async ensureLoaded(): Promise<void> {
    if (this.state !== undefined) {
      return;
    }

    await mkdir(dirname(this.filePath), { recursive: true, mode: 0o700 });
    const primary = await this.tryReadValidated(this.filePath);
    if (primary.exists && primary.value !== undefined) {
      this.state = primary.value;
      return;
    }

    const backupPath = this.backupPath();
    const backup = await this.tryReadValidated(backupPath);
    if (backup.exists && backup.value !== undefined) {
      await this.writeValue(backup.value, false);
      this.state = backup.value;
      return;
    }

    if (primary.exists || backup.exists) {
      const primaryReason = primary.error?.message ?? "文件不存在";
      const backupReason = backup.error?.message ?? "文件不存在";
      throw new Error(
        `状态文件及备份均无法恢复：${this.filePath}（主文件：${primaryReason}；备份：${backupReason}）`
      );
    }

    const initialValue = this.createInitialValue();
    if (!this.validator(initialValue)) {
      throw new Error(`初始状态未通过校验：${this.filePath}`);
    }
    await this.writeValue(initialValue, false);
    this.state = initialValue;
  }

  private requireState(): T {
    if (this.state === undefined) {
      throw new Error("状态文件尚未初始化");
    }
    return this.state;
  }

  private async tryReadValidated(path: string): Promise<FileReadResult<T>> {
    try {
      const metadata = await stat(path);
      if (metadata.size > 128 * 1024 * 1024) {
        return {
          exists: true,
          error: new Error("状态文件超过 128 MiB 安全上限")
        };
      }
      const text = await readFile(path, "utf8");
      const parsed: unknown = JSON.parse(text);
      if (!this.validator(parsed)) {
        return {
          exists: true,
          error: new Error("JSON 结构或字段不合法")
        };
      }
      return { exists: true, value: parsed };
    } catch (error) {
      const normalized = error instanceof Error ? error : new Error(String(error));
      if (isMissingFileError(error)) {
        return { exists: false };
      }
      return { exists: true, error: normalized };
    }
  }

  private async writeValue(value: T, preservePrimaryAsBackup: boolean): Promise<void> {
    const directory = dirname(this.filePath);
    await mkdir(directory, { recursive: true, mode: 0o700 });
    const serialized = `${JSON.stringify(value, null, 2)}\n`;
    const tempPath = `${this.filePath}.${process.pid}.${Date.now()}.tmp`;

    try {
      await writeAndSync(tempPath, serialized);

      if (preservePrimaryAsBackup && this.state !== undefined && await fileExists(this.filePath)) {
        const backupTempPath = `${this.backupPath()}.${process.pid}.${Date.now()}.tmp`;
        try {
          await writeAndSync(
            backupTempPath,
            `${JSON.stringify(this.state, null, 2)}\n`
          );
          await rename(backupTempPath, this.backupPath());
        } finally {
          await removeIfExists(backupTempPath);
        }
      }

      await rename(tempPath, this.filePath);
      await syncDirectory(directory);

      if (!await fileExists(this.backupPath())) {
        const backupTempPath = `${this.backupPath()}.${process.pid}.${Date.now()}.tmp`;
        try {
          await writeAndSync(backupTempPath, serialized);
          await rename(backupTempPath, this.backupPath());
          await syncDirectory(directory);
        } finally {
          await removeIfExists(backupTempPath);
        }
      }
    } finally {
      await removeIfExists(tempPath);
    }
  }

  private backupPath(): string {
    return `${this.filePath}.bak`;
  }
}

async function writeAndSync(path: string, content: string): Promise<void> {
  const file = await open(path, "wx", 0o600);
  try {
    await file.writeFile(content, "utf8");
    await file.sync();
  } finally {
    await file.close();
  }
}

async function syncDirectory(path: string): Promise<void> {
  const directory = await open(path, "r");
  try {
    await directory.sync();
  } finally {
    await directory.close();
  }
}

async function fileExists(path: string): Promise<boolean> {
  try {
    await access(path, constants.F_OK);
    return true;
  } catch (error) {
    if (isMissingFileError(error)) {
      return false;
    }
    throw error;
  }
}

async function removeIfExists(path: string): Promise<void> {
  try {
    await unlink(path);
  } catch (error) {
    if (!isMissingFileError(error)) {
      throw error;
    }
  }
}

function isMissingFileError(error: unknown): boolean {
  return typeof error === "object"
    && error !== null
    && "code" in error
    && error.code === "ENOENT";
}
