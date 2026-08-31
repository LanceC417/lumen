import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { mkdtemp, readFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test, { describe } from 'node:test';
import { inflateSync } from 'node:zlib';
import { generateWorkflowSmokeFixtures } from '../../../tools/generate-workflow-smoke-fixtures.mjs';
import { estimatePanoramaPair } from '../entry/src/main/ets/services/workflow/PanoramaAlignmentMath.ts';

describe('workflow smoke fixture generation', () => {
test('workflow PNG fixtures are deterministic, valid, labelled non-release, and never overwrite', async () => {
  const root = await mkdtemp(join(tmpdir(), 'lumen-workflow-fixture-test-'));
  const first = join(root, 'first');
  const second = join(root, 'second');
  const manifest = await generateWorkflowSmokeFixtures(first);
  const repeated = await generateWorkflowSmokeFixtures(second);
  assert.deepEqual(manifest, repeated);
  assert.equal(manifest.synthetic, true);
  assert.equal(manifest.releaseEvidence, false);
  assert.equal(manifest.qualityEvidence, false);
  assert.deepEqual(manifest.groups.map((group) => group.files.length), [3, 2, 5, 3, 4, 12]);
  for (const group of manifest.groups) {
    const lumaFrames = [];
    for (const file of group.files) {
      const bytes = await readFile(join(first, file.path));
      assert.equal(createHash('sha256').update(bytes).digest('hex'), file.sha256);
      assert.equal(bytes.length, file.byteLength);
      assert.deepEqual(bytes.subarray(0, 8), Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]));
      assert.equal(bytes.readUInt32BE(16), 320);
      assert.equal(bytes.readUInt32BE(20), 240);
      const chunks = [];
      const compressed = [];
      for (let offset = 8; offset < bytes.length;) {
        const size = bytes.readUInt32BE(offset);
        const type = bytes.toString('ascii', offset + 4, offset + 8);
        chunks.push(type);
        if (type === 'IDAT') compressed.push(bytes.subarray(offset + 8, offset + 8 + size));
        offset += size + 12;
      }
      assert.deepEqual(chunks, ['IHDR', 'sRGB', 'IDAT', 'IEND']);
      const pixels = inflateSync(Buffer.concat(compressed));
      assert.equal(pixels.length, 240 * (320 * 4 + 1));
      for (let row = 0; row < 240; row += 1) assert.equal(pixels[row * (320 * 4 + 1)], 0);
      if (group.workflow === 'panorama') {
        const luma = new Float32Array(320 * 240);
        for (let y = 0; y < 240; y += 1) {
          for (let x = 0; x < 320; x += 1) {
            const offset = y * (320 * 4 + 1) + x * 4 + 1;
            luma[y * 320 + x] = (pixels[offset] * 0.2126 + pixels[offset + 1] * 0.7152 + pixels[offset + 2] * 0.0722) / 255;
          }
        }
        lumaFrames.push({ pixels: luma, width: 320, height: 240 });
      }
    }
    if (group.workflow === 'panorama') {
      for (let index = 1; index < lumaFrames.length; index += 1) {
        const estimate = estimatePanoramaPair(lumaFrames[index - 1], lumaFrames[index]);
        assert.equal(estimate.rejectedReason, '', 'smoke fixture overlap should be usable by the current matcher');
        assert.ok(Math.abs(estimate.transform.tx - 128) < 1);
        assert.ok(Math.abs(estimate.transform.ty) < 1);
      }
    }
  }
  const before = await readFile(join(first, 'manifest.json'), 'utf8');
  await assert.rejects(generateWorkflowSmokeFixtures(first), { code: 'EEXIST' });
  assert.equal(await readFile(join(first, 'manifest.json'), 'utf8'), before);
});
});
