/**
 * Small deterministic RGBA8 fixtures for the developer-only on-device smoke run.
 * These mathematical images verify execution paths, never photographic quality,
 * camera support, large-image performance, or release readiness.
 */
const FIXTURE_SEED: number = 0x4c554d45;
const MAXIMUM_FIXTURE_PIXELS: number = 1_048_576;

function byte(value: number): number {
  return Math.max(0, Math.min(255, Math.round(value)));
}

function hash(x: number, y: number, seed: number): number {
  let value = (Math.imul(x + 1, 374761393) ^ Math.imul(y + 1, 668265263) ^ seed) >>> 0;
  value = Math.imul(value ^ (value >>> 13), 1274126177) >>> 0;
  return (value ^ (value >>> 16)) >>> 0;
}

function setPixel(pixels: Uint8Array, width: number, x: number, y: number,
  red: number, green: number, blue: number): void {
  const offset = (y * width + x) * 4;
  pixels[offset] = byte(red);
  pixels[offset + 1] = byte(green);
  pixels[offset + 2] = byte(blue);
  pixels[offset + 3] = 255;
}

/** World coordinates, not crop-relative coordinates, give panorama exact overlap. */
function texture(width: number, height: number, originX: number = 0): Uint8Array {
  const pixels = new Uint8Array(width * height * 4);
  for (let y = 0; y < height; y += 1) {
    for (let x = 0; x < width; x += 1) {
      const worldX = x + originX;
      const cellX = Math.floor(worldX / 24);
      const cellY = Math.floor(y / 24);
      const cell = hash(cellX, cellY, FIXTURE_SEED);
      const grid = worldX % 24 < 2 || y % 24 < 2 ? 32 : 0;
      const shape = cell % 3 === 0 && worldX % 24 > 6 && worldX % 24 < 16 &&
        y % 24 > 5 && y % 24 < 17 ? 68 : 0;
      const wave = 24 * Math.sin(worldX / 13 + y / 31) + 15 * Math.cos(worldX / 43 - y / 17);
      const value = 75 + (cell % 80) + wave + shape - grid;
      setPixel(pixels, width, x, y, value, value * 0.88 + 10, value * 0.72 + 25);
    }
  }
  return pixels;
}

function expose(pixels: Uint8Array, gain: number): Uint8Array {
  for (let offset = 0; offset < pixels.length; offset += 4) {
    for (let channel = 0; channel < 3; channel += 1) {
      const encoded = pixels[offset + channel] / 255;
      const linear = encoded <= 0.04045 ? encoded / 12.92 : Math.pow((encoded + 0.055) / 1.055, 2.4);
      const adjusted = Math.min(1, linear * gain);
      pixels[offset + channel] = byte(255 * (adjusted <= 0.0031308
        ? adjusted * 12.92 : 1.055 * Math.pow(adjusted, 1 / 2.4) - 0.055));
    }
  }
  return pixels;
}

/** Separable box blur keeps fixture construction cheap on the emulator. */
function blur(source: Uint8Array, width: number, height: number, radius: number): Uint8Array {
  const horizontal = new Uint8Array(source.length);
  const output = new Uint8Array(source.length);
  const count = radius * 2 + 1;
  for (let y = 0; y < height; y += 1) {
    for (let x = 0; x < width; x += 1) {
      const offset = (y * width + x) * 4;
      for (let channel = 0; channel < 3; channel += 1) {
        let sum = 0;
        for (let step = -radius; step <= radius; step += 1) {
          const sampleX = Math.max(0, Math.min(width - 1, x + step));
          sum += source[(y * width + sampleX) * 4 + channel];
        }
        horizontal[offset + channel] = byte(sum / count);
      }
      horizontal[offset + 3] = 255;
    }
  }
  for (let y = 0; y < height; y += 1) {
    for (let x = 0; x < width; x += 1) {
      const offset = (y * width + x) * 4;
      for (let channel = 0; channel < 3; channel += 1) {
        let sum = 0;
        for (let step = -radius; step <= radius; step += 1) {
          const sampleY = Math.max(0, Math.min(height - 1, y + step));
          sum += horizontal[(sampleY * width + x) * 4 + channel];
        }
        output[offset + channel] = byte(sum / count);
      }
      output[offset + 3] = 255;
    }
  }
  return output;
}

function focusFrame(pixels: Uint8Array, width: number, height: number, index: number): Uint8Array {
  const blurred = blur(pixels, width, height, 3);
  const anchorWidth = Math.max(4, Math.floor(width * 0.09));
  const anchorHeight = Math.max(4, Math.floor(height * 0.12));
  for (let y = 0; y < height; y += 1) {
    const sharpBand = Math.min(2, Math.floor(y * 3 / height));
    for (let x = 0; x < width; x += 1) {
      const fixedAnchor = (x < anchorWidth || x >= width - anchorWidth) &&
        (y < anchorHeight || y >= height - anchorHeight);
      if (sharpBand !== index && !fixedAnchor) {
        const offset = (y * width + x) * 4;
        // Moderate defocus retains shared tripod edges. Fully removing texture in
        // two thirds produced unrelated gradient maps after the production 768px
        // proxy resize, testing rejection instead of the focus-merge happy path.
        for (let channel = 0; channel < 3; channel += 1) {
          pixels[offset + channel] = byte(pixels[offset + channel] * 0.3 +
            blurred[offset + channel] * 0.7);
        }
      }
    }
  }
  return pixels;
}

function noisyFrame(pixels: Uint8Array, width: number, height: number, index: number): Uint8Array {
  for (let y = 0; y < height; y += 1) {
    for (let x = 0; x < width; x += 1) {
      const offset = (y * width + x) * 4;
      const noise = hash(x, y, FIXTURE_SEED + index * 101) % 9 - 4;
      for (let channel = 0; channel < 3; channel += 1) {
        pixels[offset + channel] = byte(pixels[offset + channel] + noise);
      }
    }
  }
  return pixels;
}

function galaxyFrame(pixels: Uint8Array, width: number, height: number, index: number): Uint8Array {
  const horizon = Math.floor(height * 2 / 3);
  for (let y = 0; y < horizon; y += 1) {
    for (let x = 0; x < width; x += 1) {
      const cloudDistance = (x - width * 0.45 - y * 0.28) / (width * 0.18);
      const cloud = 8 * Math.exp(-cloudDistance * cloudDistance);
      // A cool upper field provides real support to the existing sky-mask heuristic.
      setPixel(pixels, width, x, y, 20 + cloud, 36 + cloud, 64 + cloud);
    }
  }
  const margin = Math.max(4, Math.floor(Math.min(width, height) * 0.05));
  // The real 768px registration proxy uses sky-mask × star-mask, not the cloud
  // background. A dense, nonrepeating field keeps that masked feature nonempty.
  // This short-interval smoke fixture intentionally has no celestial motion;
  // only ±1 code-value variation, so it does not validate moving-sky registration.
  const starCount = Math.max(8, Math.min(420, Math.floor(width * horizon / 120)));
  for (let star = 0; star < starCount; star += 1) {
    const starX = margin + hash(star, 7, FIXTURE_SEED) % Math.max(1, width - margin * 2 - 2);
    const starY = margin + hash(star, 9, FIXTURE_SEED) % Math.max(1, horizon - margin * 2);
    const brightness = 180 + hash(star, 11, FIXTURE_SEED) % 70 + index - 1;
    const radius = star % 5 === 0 ? 2 : 1;
    for (let dy = -radius; dy <= radius; dy += 1) {
      for (let dx = -radius; dx <= radius; dx += 1) {
        const x = starX + dx;
        const y = starY + dy;
        if (x >= 0 && x < width && y >= 0 && y < horizon && dx * dx + dy * dy <= radius * radius) {
          const intensity = 1 - 0.2 * Math.sqrt(dx * dx + dy * dy);
          setPixel(pixels, width, x, y, brightness * intensity,
            brightness * intensity, (brightness + 5) * intensity);
        }
      }
    }
  }
  return pixels;
}

/**
 * Indices 0..2 for HDR/focus/panorama/stack/galaxy, 0..11 for timelapse.
 * Panorama origins are 0, floor(width*0.4), and twice that offset (60% overlap).
 * HDR gains are -1/0/+1 EV in linear sRGB. All returned alpha bytes are 255.
 */
export function createWorkflowSmokePixels(kind: string, index: number,
  width: number = 320, height: number = 240): Uint8Array {
  if (!Number.isInteger(width) || !Number.isInteger(height) || width < 32 || height < 32 ||
    width > 2048 || height > 2048 || width * height > MAXIMUM_FIXTURE_PIXELS) {
    throw new RangeError('Smoke fixture dimensions must be 32..2048 and at most 1,048,576 pixels');
  }
  const supported = kind === 'hdr' || kind === 'focus-stack' || kind === 'panorama' ||
    kind === 'stack' || kind === 'milky-way-star-reduction' || kind === 'timelapse';
  if (!supported) {
    throw new RangeError(`Unsupported smoke workflow kind: ${kind}`);
  }
  const frameCount = kind === 'timelapse' ? 12 : 3;
  if (!Number.isInteger(index) || index < 0 || index >= frameCount) {
    throw new RangeError(`Smoke fixture index must be 0..${frameCount - 1}`);
  }
  if (kind === 'panorama') {
    return texture(width, height, index * Math.floor(width * 0.4));
  }
  const pixels = texture(width, height);
  if (kind === 'hdr') {
    return expose(pixels, Math.pow(2, index - 1));
  }
  if (kind === 'focus-stack') {
    return focusFrame(pixels, width, height, index);
  }
  if (kind === 'stack') {
    return noisyFrame(pixels, width, height, index);
  }
  if (kind === 'milky-way-star-reduction') {
    return galaxyFrame(pixels, width, height, index);
  }
  return expose(pixels, 1 + 0.08 * Math.sin(index * 0.7) + (index % 2 === 0 ? -0.035 : 0.035));
}
