#!/usr/bin/env bash
# 由 mise exec 提供 provider 的真实 PATH，不使用 mise shims 启动 agent。
set -euo pipefail

if [[ ! "${MULTICA_DAEMON_ID:-}" =~ ^[[:xdigit:]]{8}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{12}$ ]]; then
  printf 'MULTICA_DAEMON_ID 必须是独立的 UUID。本地运行请生成 UUID（uuidgen）并写入 .env。\n' >&2
  exit 1
fi

if ! multica auth status >/dev/null 2>&1; then
  multica login --token "${MULTICA_TOKEN:?请配置 MULTICA_TOKEN}"
fi
exec multica daemon start --foreground
