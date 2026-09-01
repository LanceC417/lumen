import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { execFileSync } from 'node:child_process';
import { mkdtemp, open, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { describe, it } from 'node:test';

describe('large workflow evidence hashing', () => {
  it('hashes a real 64 MiB artifact with bounded streaming memory and the exact digest', async () => {
    const directory = await mkdtemp(join(tmpdir(), 'lumen-hash-test-'));
    const path = join(directory, 'large-artifact.tiff');
    const file = await open(path, 'wx');
    await file.truncate(64 * 1024 * 1024); await file.close();
    try {
      const moduleUrl = new URL('../lib/workflow-regression.mjs', import.meta.url).href;
      const output = execFileSync(process.execPath, ['--input-type=module', '-e', `
        import { buildWorkflowRegressionReport } from ${JSON.stringify(moduleUrl)};
        const before = process.resourceUsage().maxRSS;
        const report = await buildWorkflowRegressionReport({ cases: [{ artifactPath: ${JSON.stringify(path)} }] }, '/');
        console.log(JSON.stringify({ ...report.cases[0], peakDeltaKiB: process.resourceUsage().maxRSS - before }));
      `], { encoding: 'utf8', timeout: 20_000 });
      const result = JSON.parse(output);
      const expected = createHash('sha256');
      const block = Buffer.alloc(1024 * 1024);
      for (let index = 0; index < 64; index += 1) expected.update(block);
      assert.equal(result.sha256, expected.digest('hex'));
      assert.equal(result.artifactByteLength, 64 * 1024 * 1024);
      assert.ok(result.peakDeltaKiB < 48 * 1024, `whole artifact must not be buffered: ${result.peakDeltaKiB} KiB`);
    } finally { await rm(directory, { recursive: true, force: true }); }
  });
});
