import assert from 'node:assert/strict';
import { describe, it } from 'node:test';
import { ApiError, requestJson, requestBlob } from '../src/api.ts';

describe('administrator transport response and cancellation contracts', () => {
  it('JSON and attachment errors preserve HTTP status without leaking unstructured proxy bodies', async (context) => {
    let response;
    context.mock.method(globalThis, 'fetch', async () => response);
    for (const request of [requestJson, requestBlob]) {
      for (const [body, status, message] of [
        [JSON.stringify({ error: '管理员口令无效' }), 401, '管理员口令无效'],
        [JSON.stringify({ error: 987, detail: 'not-a-public-error' }), 503, '请求失败（HTTP 503）'],
        ['<html>private reverse proxy diagnostic</html>', 502, '请求失败（HTTP 502）'],
        [JSON.stringify(['private', 'array']), 409, '请求失败（HTTP 409）']
      ]) {
        response = new Response(body, { status });
        await assert.rejects(request('/admin/fixture'), (error) => error instanceof ApiError &&
          error.status === status && error.message === message);
      }
    }
  });

  it('already-cancelled callers cannot silently start a fresh uncancelled request', async (context) => {
    const caller = new AbortController();
    caller.abort();
    context.mock.method(globalThis, 'fetch', async (_input, init) => {
      assert.equal(init.signal.aborted, true);
      throw new DOMException('request already cancelled', 'AbortError');
    });
    for (const request of [requestJson, requestBlob]) {
      await assert.rejects(request('/admin/fixture', { signal: caller.signal }), { name: 'AbortError' });
    }
  });

  it('the JSON body remains deadline-bound after headers, and completion releases the timer and caller listener', async (context) => {
    context.mock.timers.enable({ apis: ['setTimeout'] });
    context.mock.method(globalThis, 'fetch', async (_input, init) => ({ ok: true, status: 200,
      json: () => new Promise((_resolve, reject) => init.signal.addEventListener('abort', () =>
        reject(new DOMException('body aborted', 'AbortError')))) }));
    const stalled = requestJson('/admin/feedback');
    await Promise.resolve();
    context.mock.timers.tick(30_000);
    await assert.rejects(stalled, (error) => error instanceof ApiError && error.status === 0 && error.message.includes('超时'));

    const caller = new AbortController();
    let completedSignal;
    context.mock.method(globalThis, 'fetch', async (_input, init) => {
      completedSignal = init.signal;
      return new Response(JSON.stringify({ items: [] }));
    });
    assert.deepEqual(await requestJson('/admin/audit', { signal: caller.signal }), { items: [] });
    context.mock.timers.tick(60_000);
    assert.equal(completedSignal.aborted, false, 'completed requests must clear the timeout');
    caller.abort();
    assert.equal(completedSignal.aborted, false, 'completed requests must remove their caller abort listener');
  });

  it('attachment bytes are preserved and caller options cannot weaken same-origin credentials or redirect policy', async (context) => {
    const bytes = new Uint8Array([0, 255, 1, 128, 13, 10, 0]);
    context.mock.method(globalThis, 'fetch', async (input, init) => {
      assert.equal(input, '/admin/feedback/one/attachments/two');
      assert.equal(init.method, 'GET');
      assert.equal(init.headers['x-admin-token'], 'test-token');
      assert.equal(init.credentials, 'same-origin');
      assert.equal(init.mode, 'same-origin');
      assert.equal(init.redirect, 'error');
      return new Response(bytes, { headers: { 'content-type': 'application/octet-stream' } });
    });
    const result = await requestBlob('/admin/feedback/one/attachments/two', { method: 'GET',
      headers: { 'x-admin-token': 'test-token' }, credentials: 'include', mode: 'cors', redirect: 'follow' });
    assert.deepEqual(new Uint8Array(await result.arrayBuffer()), bytes);
    assert.equal(result.type, 'application/octet-stream');
  });
});
