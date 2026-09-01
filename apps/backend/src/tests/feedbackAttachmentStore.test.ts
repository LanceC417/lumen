import assert from "node:assert/strict";
import test from "node:test";
import { sanitizeFeedbackImage } from "../storage/feedbackAttachmentStore";

const cleanPng = Buffer.from(
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=",
  "base64"
);

test("feedback PNG sanitization removes private metadata chunks before persistence", () => {
  const iendOffset = cleanPng.length - 12;
  const privateText = Buffer.from("GPS=31.2304,121.4737", "utf8");
  const textChunk = Buffer.alloc(12 + privateText.length);
  textChunk.writeUInt32BE(privateText.length, 0);
  textChunk.write("tEXt", 4, "ascii");
  privateText.copy(textChunk, 8);
  const withMetadata = Buffer.concat([
    cleanPng.subarray(0, iendOffset), textChunk, cleanPng.subarray(iendOffset)
  ]);

  const sanitized = sanitizeFeedbackImage(withMetadata, "image/png");
  assert.deepEqual(sanitized, cleanPng);
  assert.equal(sanitized.includes(privateText), false);
});

test("feedback JPEG sanitization removes EXIF, IPTC and comments while retaining scan data", () => {
  const app0 = Buffer.from([0xff, 0xe0, 0x00, 0x04, 0x4a, 0x46]);
  const exif = Buffer.from([0xff, 0xe1, 0x00, 0x08, 0x45, 0x78, 0x69, 0x66, 0x47, 0x50]);
  const iptc = Buffer.from([0xff, 0xed, 0x00, 0x06, 0x47, 0x50, 0x53, 0x21]);
  const comment = Buffer.from([0xff, 0xfe, 0x00, 0x06, 0x6e, 0x6f, 0x74, 0x65]);
  const scan = Buffer.from([0xff, 0xda, 0x00, 0x02, 0x11, 0x22, 0xff, 0xd9]);
  const source = Buffer.concat([Buffer.from([0xff, 0xd8]), app0, exif, iptc, comment, scan]);

  const sanitized = sanitizeFeedbackImage(source, "image/jpeg");
  assert.deepEqual(sanitized, Buffer.concat([Buffer.from([0xff, 0xd8]), app0, scan]));
});

test('progressive JPEG metadata between scans is removed without altering entropy bytes', () => {
  const soi = Buffer.from([0xff, 0xd8]);
  const firstScan = Buffer.from([0xff, 0xda, 0x00, 0x02, 0x11, 0xff, 0x00, 0x22, 0xff, 0xd0, 0x33]);
  const privateData = Buffer.from('GPS=private-location');
  const metadata = Buffer.alloc(privateData.length + 4);
  metadata.set([0xff, 0xe1]);
  metadata.writeUInt16BE(privateData.length + 2, 2);
  privateData.copy(metadata, 4);
  const secondScan = Buffer.from([0xff, 0xda, 0x00, 0x02, 0x44, 0xff, 0xd9]);
  const clean = Buffer.concat([soi, firstScan, secondScan]);
  assert.deepEqual(sanitizeFeedbackImage(Buffer.concat([soi, firstScan, metadata, secondScan]),
    'image/jpeg'), clean);
  assert.throws(() => sanitizeFeedbackImage(Buffer.concat([soi, firstScan]), 'image/jpeg'), /不一致|缺少/);
});

test('unknown PNG private chunks and JPEG application metadata do not survive sanitization', () => {
  const payload = Buffer.from('camera-serial-and-location');
  const privateChunk = Buffer.alloc(payload.length + 12);
  privateChunk.writeUInt32BE(payload.length, 0);
  privateChunk.write('vpAg', 4, 'ascii');
  payload.copy(privateChunk, 8);
  const png = Buffer.concat([cleanPng.subarray(0, -12), privateChunk, cleanPng.subarray(-12)]);
  assert.deepEqual(sanitizeFeedbackImage(png, 'image/png'), cleanPng);
  const app3 = Buffer.alloc(payload.length + 4);
  app3.set([0xff, 0xe3]);
  app3.writeUInt16BE(payload.length + 2, 2);
  payload.copy(app3, 4);
  const scan = Buffer.from([0xff, 0xda, 0, 2, 0x11, 0xff, 0xd9]);
  assert.deepEqual(sanitizeFeedbackImage(Buffer.concat([Buffer.from([0xff, 0xd8]), app3, scan]),
    'image/jpeg'), Buffer.concat([Buffer.from([0xff, 0xd8]), scan]));
});
