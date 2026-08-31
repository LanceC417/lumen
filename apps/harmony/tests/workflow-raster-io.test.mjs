import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import { describe, test } from 'node:test';

const root = new URL('../entry/src/main/ets/services/workflow/', import.meta.url);
const source = readFileSync(new URL('WorkflowExecutionRuntimeService.ets', root), 'utf8');
const readMethod = source.slice(source.indexOf('  static readExactBytes('), source.indexOf('  static writeAllBytes('));
const runtime = stripTypeScriptTypes(`class Runtime { ${readMethod} }\nRuntime;`);

function fixture(maximumRead = 999) {
  const bytes = Uint8Array.from({ length: 64 }, (_, index) => index);
  let position = 0;
  let closed = false;
  class WorkflowExecutionError extends Error { constructor(code, message) { super(message); this.code = code; } }
  const fileIo = {
    OpenMode: { READ_ONLY: 0 }, WhenceType: { SEEK_SET: 0 }, openSync: () => ({ fd: 1 }),
    lseek(_fd, offset) { position = offset; }, closeSync() { closed = true; },
    readSync(_fd, target, options) {
      assert.equal(options.offset, undefined, 'seek后不得用read options再次重置文件位置');
      const count = Math.min(bytes.length - position, options.length, maximumRead);
      new Uint8Array(target).set(bytes.subarray(position, position + count));
      position += count;
      return count;
    }
  };
  return { subject: runInNewContext(runtime, { fileIo, WorkflowExecutionError }), closed: () => closed };
}

describe('workflow native raster file positions', () => {
  test('非零起点读取确实得到尾部而非文件头，并关闭FD', () => {
    const state = fixture();
    assert.deepEqual([...state.subject.readExactBytes('/synthetic', 48, 12)],
      [48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59]);
    assert.equal(state.closed(), true);
  });

  test('短读继续推进FD，不能重复同一行首字节', () => {
    const state = fixture(3);
    assert.deepEqual([...state.subject.readExactBytes('/synthetic', 48, 12)],
      [48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59]);
  });

  test('提前EOF仍失败而不填零伪装完成', () => {
    const state = fixture();
    assert.throws(() => state.subject.readExactBytes('/synthetic', 60, 12), /提前结束/);
    assert.equal(state.closed(), true);
  });

  test('PNG条带编码和时序代理均不覆盖lseek定位', () => {
    for (const name of ['WorkflowStripedPngEncoder.ets', 'StackWorkflowExecutor.ets']) {
      const body = readFileSync(new URL(name, root), 'utf8');
      assert.doesNotMatch(body, /readSync\([^\n]+offset:\s*0/);
      assert.match(body, /fileIo\.lseek/);
    }
  });
});
