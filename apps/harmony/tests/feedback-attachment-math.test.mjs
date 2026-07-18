import assert from 'node:assert/strict';
import test, { describe } from 'node:test';
import {
  decodedBase64Length,
  isJpegAttachment,
  isPngAttachment,
  sanitizeFeedbackAttachmentFileName,
  validateFeedbackAttachments
} from '../entry/src/main/ets/services/feedback/FeedbackAttachmentMath.ts';

describe('feedback attachment math', () => {
test('feedback attachment policy validates real bytes, kinds and totals', () => {
  const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=', 'base64');
  const jpeg = Buffer.from([0xff, 0xd8, 0xff, 0xdb, 0xff, 0xd9]);
  assert.equal(isPngAttachment(png), true);
  assert.equal(isJpegAttachment(jpeg), true);
  assert.equal(decodedBase64Length(png.toString('base64')), png.byteLength);
  const attachment = {
    clientAttachmentId: 'client_image_1',
    kind: 'image',
    fileName: 'photo.png',
    mediaType: 'image/png',
    byteLength: png.byteLength,
    dataBase64: png.toString('base64')
  };
  assert.doesNotThrow(() => validateFeedbackAttachments([attachment]));
  assert.throws(() => validateFeedbackAttachments([{ ...attachment, byteLength: png.byteLength + 1 }]), /编码长度/);
  assert.throws(() => validateFeedbackAttachments([attachment, attachment]), /重复/);
  assert.equal(sanitizeFeedbackAttachmentFileName('../bad/path.png', 'image.png'), '..-bad-path.png');
});
});
