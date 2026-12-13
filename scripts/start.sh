#!/usr/bin/env bash
# 将用户配置链接到可写仓库，然后执行应用命令；无参数时只准备配置。
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd -- "${SCRIPT_DIR}/.." && pwd)"

config_files=(.gitconfig claude-settings.json mise.toml opencode.jsonc opencode-service.json)
config_targets=(.gitconfig .claude/settings.json .config/mise/config.toml .config/opencode/opencode.jsonc .config/opencode/service.json)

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

# 只移除旧版启动脚本创建的 Codex 配置链接，包括源文件已删除的情况。
codex_config="${HOME}/.codex/config.toml"
if [ -L "${codex_config}" ] && [ "$(readlink -- "${codex_config}")" = "${ROOT_DIR}/config/codex-config.toml" ]; then
  rm -- "${codex_config}"
fi

link_resource "${ROOT_DIR}/agents" "${HOME}/.agents"
link_resource ../.agents/skills "${HOME}/.claude/skills" .before-agents-link

link_instructions() {
  local target="$1" source="${ROOT_DIR}/agents/AGENTS.md"
  local previous_source
  # 迁移旧托管链接时保留用户备份，缓存已丢失时也能迁移。
  if [ -L "${target}" ]; then
    previous_source="$(readlink -- "${target}")"
    if [[ "${previous_source}" = "${HOME}/.cache/workspace-agent-instructions.md" ||
      ( "${target}" = "${HOME}/.claude/CLAUDE.md" && "${previous_source}" = '../.agents/AGENTS.md' ) ]]; then
      ln -sfT -- "${source}" "${target}"
      return
    fi
  fi
  link_resource "${source}" "$@"
}

link_instructions "${HOME}/.claude/CLAUDE.md" .before-agents-link
link_instructions "${HOME}/.codex/AGENTS.md"
link_instructions "${HOME}/.config/opencode/AGENTS.md"

# 配置锁只保护迁移，不能让常驻应用继承并一直持有它。
exec 9>&-
if [ $# -gt 0 ]; then
  exec "$@"
fi
