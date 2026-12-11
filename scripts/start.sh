#!/usr/bin/env bash
# 将用户配置链接到可写仓库，然后执行应用命令；无参数时只准备配置。
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd -- "${SCRIPT_DIR}/.." && pwd)"

config_files=(.gitconfig claude-settings.json codex-config.toml mise.toml opencode.jsonc opencode-service.json)
config_targets=(.gitconfig .claude/settings.json .codex/config.toml .config/mise/config.toml .config/opencode/opencode.jsonc .config/opencode/service.json)

# 先检查完整来源，缺文件时不迁移任何已有配置。
for file in "${config_files[@]}"; do
  test -f "${ROOT_DIR}/config/${file}"
done
test -f "${ROOT_DIR}/agents/AGENTS.md"

mkdir -p "${HOME}/.cache" "${HOME}/.claude" "${HOME}/.codex" \
  "${HOME}/.config/mise" "${HOME}/.config/opencode"
# OpenCode、Multica 会同时启动，共享 home 的链接迁移必须串行。
exec 9>"${HOME}/.cache/workspace-config.lock"
flock 9

link_resource() {
  local source="$1" target="$2" suffix="${3:-.before-workspace-link}"
  local backup="${target}${suffix}"
  if [ -L "${target}" ] && [ "$(readlink -- "${target}")" = "${source}" ]; then
    return
  fi
  if [ -e "${target}" ] || [ -L "${target}" ]; then
    if [ -e "${backup}" ] || [ -L "${backup}" ]; then
      printf 'Cannot replace %s: backup already exists at %s\n' "${target}" "${backup}" >&2
      return 1
    fi
    mv -- "${target}" "${backup}"
    printf 'Preserved existing %s at %s\n' "${target}" "${backup}"
  fi
  ln -sT -- "${source}" "${target}"
}

for index in "${!config_files[@]}"; do
  link_resource "${ROOT_DIR}/config/${config_files[index]}" "${HOME}/${config_targets[index]}"
done

# 只移除旧版创建的软链。保留以前的备份和用户自行安装的 Skills。
if [ -L "${HOME}/.agents" ]; then
  if [ "$(readlink -- "${HOME}/.agents")" != "${ROOT_DIR}/agents" ]; then
    printf 'Expected a home directory at %s; move the custom symlink before starting.\n' "${HOME}/.agents" >&2
    exit 1
  fi
  unlink -- "${HOME}/.agents"
fi
if [ -L "${HOME}/.claude/skills" ] && [ "$(readlink -- "${HOME}/.claude/skills")" = '../.agents/skills' ]; then
  unlink -- "${HOME}/.claude/skills"
fi
mkdir -p "${HOME}/.agents/skills" "${HOME}/.claude/skills"

instructions="${HOME}/.cache/workspace-agent-instructions.md"
personal_instructions="${HOME}/.agents/AGENTS.local.md"
temporary_instructions="$(mktemp -- "${instructions}.XXXXXXXX")"
trap 'rm -f -- "${temporary_instructions}"' EXIT
cat -- "${ROOT_DIR}/agents/AGENTS.md" > "${temporary_instructions}"
if [ -e "${personal_instructions}" ] || [ -L "${personal_instructions}" ]; then
  printf '\n\n' >> "${temporary_instructions}"
  cat -- "${personal_instructions}" >> "${temporary_instructions}"
fi
mv -fT -- "${temporary_instructions}" "${instructions}"
trap - EXIT

link_resource "${instructions}" "${HOME}/.agents/AGENTS.md"
link_resource ../.agents/AGENTS.md "${HOME}/.claude/CLAUDE.md" .before-agents-link
link_resource ../.agents/AGENTS.md "${HOME}/.codex/AGENTS.md"
link_resource ../../.agents/AGENTS.md "${HOME}/.config/opencode/AGENTS.md"

# 配置锁只保护迁移，不能让常驻应用继承并一直持有它。
exec 9>&-
if [ $# -gt 0 ]; then
  exec "$@"
fi
