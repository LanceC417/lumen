import assert from 'node:assert/strict';
import test from 'node:test';
import { readBoundedProviderJson } from '../security/boundedProviderResponse';

test('provider JSON limit rejects and cancels a streaming body before buffering it all', async () => {
  let pulls = 0;
  let cancelled = false;
  const body = new ReadableStream<Uint8Array>({
    pull(controller) { pulls += 1; controller.enqueue(new Uint8Array(32)); },
    cancel() { cancelled = true; }
  });
  await assert.rejects(readBoundedProviderJson(new Response(body), new AbortController().signal, 64),
    /超过安全限制/);
  assert.equal(cancelled, true);
  assert.ok(pulls <= 4, 'reader must stop at the first over-limit chunk');
});

test('provider body can still time out after response headers arrived', async () => {
  const controller = new AbortController();
  let cancelled = false;
  const pending = readBoundedProviderJson(new Response(new ReadableStream<Uint8Array>({
    cancel() { cancelled = true; }
  })), controller.signal, 64);
  controller.abort();
  await assert.rejects(pending, /响应超时/);
  assert.equal(cancelled, true);
});

test('provider JSON preserves UTF-8 split across chunks and rejects invalid UTF-8', async () => {
  const bytes = Buffer.from('{"name":"山河"}', 'utf8');
  const stream = new ReadableStream<Uint8Array>({ start(controller) {
    for (const byte of bytes) controller.enqueue(Uint8Array.of(byte));
    controller.close();
  } });
  assert.deepEqual(await readBoundedProviderJson(new Response(stream), new AbortController().signal, 64),
    { name: '山河' });
  await assert.rejects(readBoundedProviderJson(new Response(Uint8Array.of(0xff)),
    new AbortController().signal, 64), /有效 JSON/);
});
