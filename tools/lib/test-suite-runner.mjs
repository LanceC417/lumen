/**
 * 全仓测试不能在客户端第一条失败后停止，否则服务端与工具的状态会被漏报。
 * 这里只调度真实工作区命令，不解读 TAP 文本，也不把进程退出码当作用例覆盖率。
 */
export const repositoryTestSuites = [
  { id: 'harmony', args: ['test:harmony'] },
  { id: 'backend', args: ['--filter', '@lumen/backend', 'test'] },
  { id: 'admin', args: ['--filter', '@lumen/admin', 'test'] },
  { id: 'tools', args: ['test:tools'] }
];

export function runTestSuites(suites, execute, onStart = () => {}) {
  const ids = new Set();
  for (const suite of suites) {
    if (typeof suite.id !== 'string' || !suite.id || ids.has(suite.id) ||
      !Array.isArray(suite.args) || suite.args.length === 0 ||
      suite.args.some(arg => typeof arg !== 'string' || !arg)) {
      throw new Error('测试组必须有唯一名称和非空命令参数');
    }
    ids.add(suite.id);
  }
  if (suites.length === 0) throw new Error('不能把空测试组当作全仓通过');

  const results = [];
  for (const suite of suites) {
    onStart(suite);
    let result;
    try {
      result = execute(suite);
    } catch (error) {
      result = { status: null, error };
    }
    const passed = result?.status === 0 && !result.error && !result.signal;
    results.push({ id: suite.id, passed,
      exitCode: Number.isInteger(result?.status) ? result.status : null,
      signal: result?.signal || null,
      error: result?.error ? String(result.error.message ?? result.error) : null });
    // 用户主动中断不是普通测试失败，不继续启动余下进程。
    if (result?.signal === 'SIGINT' || result?.signal === 'SIGTERM') break;
  }
  return { passed: results.length === suites.length && results.every(result => result.passed),
    results, notRun: suites.slice(results.length).map(suite => suite.id) };
}
