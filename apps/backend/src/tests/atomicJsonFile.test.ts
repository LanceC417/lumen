import assert from "node:assert/strict";
import { mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import { AtomicJsonFile } from "../storage/atomicJsonFile";

interface CounterState {
  schemaVersion: 1;
  count: number;
}

function isCounterState(value: unknown): value is CounterState {
  return typeof value === "object"
    && value !== null
    && !Array.isArray(value)
    && (value as Record<string, unknown>).schemaVersion === 1
    && Number.isInteger((value as Record<string, unknown>).count)
    && ((value as Record<string, unknown>).count as number) >= 0;
}

test("AtomicJsonFile persists mutations and restores the last valid backup", async () => {
  const directory = await mkdtemp(join(tmpdir(), "lumen-store-test-"));
  const filePath = join(directory, "state.json");
  try {
    const first = new AtomicJsonFile<CounterState>(
      filePath,
      () => ({ schemaVersion: 1, count: 0 }),
      isCounterState
    );
    await first.initialize();
    await first.mutate((draft) => {
      draft.count = 1;
    });
    await first.mutate((draft) => {
      draft.count = 2;
    });
    assert.equal((await first.read()).count, 2);

    await writeFile(filePath, "{not-json", "utf8");
    const recovered = new AtomicJsonFile<CounterState>(
      filePath,
      () => ({ schemaVersion: 1, count: 0 }),
      isCounterState
    );
    await recovered.initialize();
    assert.equal((await recovered.read()).count, 1);
    assert.equal(JSON.parse(await readFile(filePath, "utf8")).count, 1);
  } finally {
    await rm(directory, { recursive: true, force: true });
  }
});

test("AtomicJsonFile refuses to replace state when primary and backup are invalid", async () => {
  const directory = await mkdtemp(join(tmpdir(), "lumen-store-test-"));
  const filePath = join(directory, "state.json");
  try {
    await writeFile(filePath, "{}", "utf8");
    await writeFile(`${filePath}.bak`, "[]", "utf8");
    const store = new AtomicJsonFile<CounterState>(
      filePath,
      () => ({ schemaVersion: 1, count: 0 }),
      isCounterState
    );
    await assert.rejects(store.initialize(), /状态文件及备份均无法恢复/);
  } finally {
    await rm(directory, { recursive: true, force: true });
  }
});
