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
test -d "${ROOT_DIR}/agents/skills"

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

link_resource "${ROOT_DIR}/agents" "${HOME}/.agents"
link_resource ../.agents/skills "${HOME}/.claude/skills" .before-agents-link

instructions="${HOME}/.cache/workspace-agent-instructions.md"
# 持久化 home 里的文件优先，本地工作树也可提供覆盖。
personal_instructions="${HOME}/AGENTS.local.md"
if [ ! -e "${personal_instructions}" ] && [ ! -L "${personal_instructions}" ]; then
  personal_instructions="${HOME}/.agents/AGENTS.local.md"
fi
temporary_instructions="$(mktemp -- "${instructions}.XXXXXXXX")"
trap 'rm -f -- "${temporary_instructions}"' EXIT
cat -- "${ROOT_DIR}/agents/AGENTS.md" > "${temporary_instructions}"
if [ -e "${personal_instructions}" ] || [ -L "${personal_instructions}" ]; then
  printf '\n\n' >> "${temporary_instructions}"
  cat -- "${personal_instructions}" >> "${temporary_instructions}"
fi
mv -fT -- "${temporary_instructions}" "${instructions}"
trap - EXIT

# 从旧版的团队基线链接升级时，直接替换托管链接并保留原有备份。
claude_instructions="${HOME}/.claude/CLAUDE.md"
if [ -L "${claude_instructions}" ] && [ "$(readlink -- "${claude_instructions}")" = '../.agents/AGENTS.md' ]; then
  unlink -- "${claude_instructions}"
fi
link_resource "${instructions}" "${claude_instructions}" .before-agents-link
link_resource "${instructions}" "${HOME}/.codex/AGENTS.md"
link_resource "${instructions}" "${HOME}/.config/opencode/AGENTS.md"

# 配置锁只保护迁移，不能让常驻应用继承并一直持有它。
exec 9>&-
if [ $# -gt 0 ]; then
  exec "$@"
fi
