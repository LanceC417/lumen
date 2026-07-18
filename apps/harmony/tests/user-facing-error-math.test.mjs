import assert from 'node:assert/strict';
import { toUserFacingErrorMessage } from '../entry/src/main/ets/services/UserFacingErrorMath.ts';
import test, { describe } from 'node:test';

describe('user facing error math', () => {
test('user facing error math 模块行为保持稳定', () => {
  assert.equal(
    toUserFacingErrorMessage('Error Code: 10106102 Permission denied', 'fallback'),
    'Permission denied'
  );
  assert.equal(
    toUserFacingErrorMessage('（系统错误 7700103） RAW 尺寸超过设备解码器上限', 'fallback'),
    'RAW 尺寸超过设备解码器上限'
  );
  assert.equal(
    toUserFacingErrorMessage('201: Permission denied', 'fallback'),
    'Permission denied'
  );
  assert.equal(
    toUserFacingErrorMessage('照片尺寸 6000 × 4000 超过安全上限', 'fallback'),
    '照片尺寸 6000 × 4000 超过安全上限'
  );
  assert.equal(toUserFacingErrorMessage('错误码 201', '请重新授权'), '请重新授权');
  assert.equal(toUserFacingErrorMessage('', ' 请稍后重试 '), '请稍后重试');
});
});
