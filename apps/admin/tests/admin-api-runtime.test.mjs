import assert from 'node:assert/strict';
import { describe, it } from 'node:test';
import { ApiError, requestJson, requestBlob } from '../src/api.ts';

describe('administrator transport privacy and deadlines', () => {
  it('production fetch refuses cross-origin redirects and propagates external session cancellation', async (context) => {
    const caller = new AbortController();
    let signal;
    context.mock.method(globalThis, 'fetch', (_input, init) => {
      assert.equal(init.redirect, 'error');
      assert.equal(init.mode, 'same-origin');
      signal = init.signal;
      return new Promise((_resolve, reject) => signal.addEventListener('abort', () => reject(new DOMException('aborted', 'AbortError'))));
    });
    const pending = requestJson('/admin/feedback', { signal: caller.signal });
    caller.abort();
    await assert.rejects(pending, { name: 'AbortError' });
    assert.equal(signal.aborted, true);
  });

  it('deadline remains active while a successful response body is still loading', async (context) => {
    context.mock.timers.enable({ apis: ['setTimeout'] });
    context.mock.method(globalThis, 'fetch', async (_input, init) => ({ ok: true,
      blob: () => new Promise((_resolve, reject) => init.signal.addEventListener('abort', () =>
        reject(new DOMException('aborted', 'AbortError')))) }));
    const pending = requestBlob('/admin/feedback/one/attachments/two');
    await Promise.resolve();
    context.mock.timers.tick(30_000);
    await assert.rejects(pending, (error) => error instanceof ApiError && error.status === 0 && error.message.includes('超时'));
  });

  it('non-JSON success cannot be mistaken for an empty successful operation', async (context) => {
    context.mock.method(globalThis, 'fetch', async () => new Response('<html>proxy</html>'));
    await assert.rejects(requestJson('/admin/config'), /无法解析/);
  });
});
