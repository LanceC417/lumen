/** 自定义显影目录只能位于应用 filesDir 的子目录，禁止根目录和父级跳转。 */
export function isManagedRawOutputDirectory(filesDir: string, directory: string): boolean {
  const root = normalizePath(filesDir);
  const candidate = normalizePath(directory);
  if (root === '' || candidate === '' || candidate === root) {
    return false;
  }
  return candidate.startsWith(`${root}/`) && !containsParentTraversal(directory);
}

function normalizePath(path: string): string {
  let normalized = path.trim().replace(/\\/g, '/');
  while (normalized.length > 1 && normalized.endsWith('/')) {
    normalized = normalized.substring(0, normalized.length - 1);
  }
  while (normalized.indexOf('//') >= 0) {
    normalized = normalized.replace(/\/\//g, '/');
  }
  // filesDir/. 与 filesDir 指向同一位置；必须先折叠当前目录，才能拒绝根目录别名。
  return normalized.split('/').filter((segment: string): boolean => segment !== '.').join('/');
}

function containsParentTraversal(path: string): boolean {
  const segments = path.replace(/\\/g, '/').split('/');
  for (let index = 0; index < segments.length; index += 1) {
    if (segments[index] === '..') {
      return true;
    }
  }
  return false;
}
