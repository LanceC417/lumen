export function parseHdcTargets(output) {
  return output.split(/\r?\n/).map(line => line.trim())
    .filter(line => line !== '' && !/^(Empty|\[Empty\])$/i.test(line)
      && !/\s/.test(line) && !/(failed|error)/i.test(line));
}

export function evaluateHarmonySmokeLog(output, smokeCase) {
  if (/\bFATAL\b/.test(output)) return { status: 'failed', reason: '设备日志包含 FATAL' };
  const lines = output.split(/\r?\n/).filter(line => line.includes('DONE'));
  if (smokeCase === 'adjustment-preview') {
    const done = lines.find(line => line.includes('LumenAdjustmentSmoke'));
    if (done === undefined) return { status: 'pending', reason: '尚未收到调整像素自检 DONE' };
    if (done.includes('"status":"passed"')) return { status: 'passed', reason: '' };
    return { status: 'failed', reason: '调整像素自检 DONE 未标记 passed' };
  }
  if (smokeCase === 'f16-canvas') {
    const done = lines.find(line => line.includes('LumenF16CanvasSmoke'));
    if (done === undefined) return { status: 'pending', reason: '尚未收到 F16 画布自检 DONE' };
    if (done.includes('"status":"passed"')) return { status: 'passed', reason: '' };
    return { status: 'failed', reason: 'F16 画布自检 DONE 未标记 passed' };
  }
  const done = lines.find(line => line.includes('LumenWorkflowSmoke') && /passed=\d+ total=\d+/.test(line));
  if (done === undefined) return { status: 'pending', reason: '尚未收到工作流自检 DONE' };
  const match = done.match(/passed=(\d+) total=(\d+)/);
  const passed = Number(match?.[1] ?? 0);
  const total = Number(match?.[2] ?? 0);
  return passed > 0 && passed === total
    ? { status: 'passed', reason: '' }
    : { status: 'failed', reason: `工作流自检仅通过 ${passed}/${total}` };
}
