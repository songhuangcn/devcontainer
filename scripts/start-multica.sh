#!/usr/bin/env bash
# 由 mise exec 提供 provider 的真实 PATH，不使用 mise shims 启动 agent。
set -euo pipefail

if [[ -n "${MULTICA_DAEMON_ID:-}" && ! "${MULTICA_DAEMON_ID}" =~ ^[[:xdigit:]]{8}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{12}$ ]]; then
  printf 'MULTICA_DAEMON_ID 须为 UUID。额外本地实例可用 uuidgen 生成 UUID 并写入 .env。\n' >&2
  exit 1
fi

if ! multica auth status >/dev/null 2>&1; then
  multica login --token "${MULTICA_TOKEN:?请配置 MULTICA_TOKEN}"
fi
exec multica daemon start --foreground
