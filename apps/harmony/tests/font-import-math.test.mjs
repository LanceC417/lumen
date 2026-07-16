import assert from 'node:assert/strict';
import {
  decodedFontFileName,
  fontFileExtension,
  isSupportedFontExtension,
  isSupportedFontHeader,
  normalizeFontFamily,
  safeFontFileStem
} from '../entry/src/main/ets/services/editor/FontImportMath.ts';

assert.equal(decodedFontFileName('file:///Download/%E5%B1%B1%E6%B2%B3%20Sans.otf?token=1'), '山河 Sans.otf');
assert.equal(fontFileExtension('file:///Download/Font.TTF'), 'ttf');
assert.equal(isSupportedFontExtension('otf'), true);
assert.equal(isSupportedFontExtension('woff2'), false);
assert.equal(isSupportedFontHeader(new Uint8Array([0, 1, 0, 0])), true);
assert.equal(isSupportedFontHeader(new TextEncoder().encode('OTTO')), true);
assert.equal(isSupportedFontHeader(new TextEncoder().encode('wOFF')), false);
assert.equal(safeFontFileStem('file:///Download/%E5%B1%B1%E6%B2%B3%20Sans.otf'), '山河-Sans');
assert.equal(normalizeFontFamily('  Lumen Sans  '), 'Lumen Sans');
assert.throws(() => normalizeFontFamily('   '), /字体族/);

console.log('Font import math: PASS');
