#!/usr/bin/env bash
set -euo pipefail

profile_file="apps/harmony/build-profile.json5"

if rg -q '"signingConfigs"|"signingConfig"|"keyPassword"|"storePassword"|"certpath"|"storeFile"' "$profile_file"; then
  echo "安全检查失败：build-profile.json5 包含本机签名配置，请在提交前移除。" >&2
  exit 1
fi

matches="$(
  rg -l --hidden \
    -g '!**/.git/**' \
    -g '!**/build/**' \
    -g '!**/oh_modules/**' \
    -g '!apps/harmony/signing-config.example.json5' \
    -g '!.gitignore' \
    -g '!apps/harmony/README.md' \
    'BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY|/Users/[^/]+/\.ohos/|0000001[0-9A-F]{32,}' \
    . || true
)"

if [[ -n "$matches" ]]; then
  echo "安全检查失败：以下文件可能包含私钥、签名绝对路径或加密口令：" >&2
  echo "$matches" >&2
  exit 1
fi

echo "签名与凭据检查通过。"
