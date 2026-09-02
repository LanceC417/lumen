/** 仓库内 OKLab/D65 的单一矩阵事实来源；输入输出均为 scene-linear sRGB。 */
export function linearSrgbToOklabD65(red: number, green: number, blue: number): number[] {
  assertFinite(red, green, blue);
  const l = 0.4122214708 * red + 0.5363325363 * green + 0.0514459929 * blue;
  const m = 0.2119034982 * red + 0.6806995451 * green + 0.1073969566 * blue;
  const s = 0.0883024619 * red + 0.2817188376 * green + 0.6299787005 * blue;
  const lRoot = signedCubeRoot(l);
  const mRoot = signedCubeRoot(m);
  const sRoot = signedCubeRoot(s);
  return [
    0.2104542553 * lRoot + 0.7936177850 * mRoot - 0.0040720468 * sRoot,
    1.9779984951 * lRoot - 2.4285922050 * mRoot + 0.4505937099 * sRoot,
    0.0259040371 * lRoot + 0.7827717662 * mRoot - 0.8086757660 * sRoot
  ];
}

export function oklabD65ToLinearSrgb(lightness: number, a: number, b: number): number[] {
  assertFinite(lightness, a, b);
  const lRoot = lightness + 0.3963377774 * a + 0.2158037573 * b;
  const mRoot = lightness - 0.1055613458 * a - 0.0638541728 * b;
  const sRoot = lightness - 0.0894841775 * a - 1.2914855480 * b;
  const l = lRoot * lRoot * lRoot;
  const m = mRoot * mRoot * mRoot;
  const s = sRoot * sRoot * sRoot;
  return [
    4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
    -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
    -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
  ];
}

function signedCubeRoot(value: number): number {
  return value < 0 ? 0 - Math.pow(0 - value, 1 / 3) : Math.pow(value, 1 / 3);
}

function assertFinite(first: number, second: number, third: number): void {
  if (!Number.isFinite(first) || !Number.isFinite(second) || !Number.isFinite(third)) {
    throw new Error('OKLab D65 转换只接受有限分量');
  }
}
