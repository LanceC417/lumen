#!/usr/bin/env bash
set -euo pipefail

profile_file="apps/harmony/build-profile.json5"

# DevEco 会把真机签名写进受版本控制的 build-profile.json5。开发机工作区允许保留这份
# 未暂存配置，否则每次真机调试都会重新配置；发布门禁检查 Git 暂存区中的交付版本，
# 从而保证本机材料不会随 git add/提交进入仓库。CI 的暂存区与检出内容一致，仍会严格失败。
profile_candidate="$(git show ":${profile_file}" 2>/dev/null || true)"
if printf '%s' "$profile_candidate" | rg -q \
  '"signingConfigs"|"signingConfig"|"keyPassword"|"storePassword"|"certpath"|"storeFile"'; then
  echo "安全检查失败：暂存的 build-profile.json5 包含本机签名配置，请取消暂存并移除后再提交。" >&2
  exit 1
fi

matches="$(
  rg -l --hidden \
    -g '!**/.git/**' \
    -g '!**/node_modules/**' \
    -g '!**/build/**' \
    -g '!**/oh_modules/**' \
    -g '!apps/harmony/signing-config.example.json5' \
    -g '!apps/harmony/build-profile.json5' \
    -g '!.gitignore' \
    -g '!apps/harmony/README.md' \
    -g '!apps/backend/src/tests/env.test.ts' \
    -g '!infra/compose.yaml' \
    'BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY|/Users/[^/]+/\.ohos/|0000001[0-9A-F]{32,}|postgres(ql)?://[^[:space:]/:]+:[^[:space:]@]+@' \
    . || true
)"

if [[ -n "$matches" ]]; then
  echo "安全检查失败：以下文件可能包含私钥、签名绝对路径、数据库凭据或加密口令：" >&2
  echo "$matches" >&2
  exit 1
fi

echo "签名与凭据检查通过。"
