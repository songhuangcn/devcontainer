#!/usr/bin/env bash
# 使用本地 Git 仓库验证部署版本和在线改动备份，不访问远端服务。
set -euo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
root="$(mktemp -d)"
trap 'rm -rf -- "${root}"' EXIT
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.invalid
export GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.invalid
export RUNTIME_REPOSITORY="${root}/upstream"

git init -q -b main "${RUNTIME_REPOSITORY}"
mkdir "${RUNTIME_REPOSITORY}/config"
printf 'version = 1\n' > "${RUNTIME_REPOSITORY}/config/mise.toml"
printf 'ignored\n' > "${RUNTIME_REPOSITORY}/.gitignore"
git -C "${RUNTIME_REPOSITORY}" add .
git -C "${RUNTIME_REPOSITORY}" commit -qm initial
export RUNTIME_REVISION
RUNTIME_REVISION="$(git -C "${RUNTIME_REPOSITORY}" rev-parse HEAD)"
directory="${root}/workspace/.devcontainer"

bash "${ROOT_DIR}/scripts/sync-runtime.sh" "${directory}"
test "$(git -C "${directory}" rev-parse HEAD)" = "${RUNTIME_REVISION}"

# 同一 SHA 再部署也恢复干净目录，不影响同一个 PVC 的其他项目。
printf 'online edit\n' > "${directory}/config/mise.toml"
printf 'other project\n' > "${directory}/../other-project"
bash "${ROOT_DIR}/scripts/sync-runtime.sh" "${directory}"
test "$(cat "${directory}/config/mise.toml")" = 'version = 1'
test "$(cat "${directory}/../other-project")" = 'other project'
backups=("${directory}".backup.*/)
test "${#backups[@]}" -eq 1
test "$(cat "${backups[0]}checkout/config/mise.toml")" = 'online edit'

# 同时覆盖冲突改动和未集成的本地提交，清理目录内未跟踪、忽略和嵌套仓库。
printf 'local commit\n' > "${directory}/local-only"
git -C "${directory}" add local-only
git -C "${directory}" commit -qm local-edit
local_commit="$(git -C "${directory}" rev-parse HEAD)"
printf 'staged edit\n' > "${directory}/config/mise.toml"
git -C "${directory}" add config/mise.toml
printf 'unstaged edit\n' > "${directory}/config/mise.toml"
printf 'user file\n' > "${directory}/untracked"
printf 'ignored file\n' > "${directory}/ignored"
printf 'obstruction\n' > "${directory}/new-file"
git init -q "${directory}/nested"

printf 'version = 3\n' > "${RUNTIME_REPOSITORY}/config/mise.toml"
printf 'upstream addition\n' > "${RUNTIME_REPOSITORY}/new-file"
git -C "${RUNTIME_REPOSITORY}" add .
git -C "${RUNTIME_REPOSITORY}" commit -qm conflicting
RUNTIME_REVISION="$(git -C "${RUNTIME_REPOSITORY}" rev-parse HEAD)"
bash "${ROOT_DIR}/scripts/sync-runtime.sh" "${directory}"
test "$(git -C "${directory}" rev-parse HEAD refs/workspace/deployed)" = "$(printf '%s\n%s' "${RUNTIME_REVISION}" "${RUNTIME_REVISION}")"
test -z "$(git -C "${directory}" status --porcelain --untracked-files=all --ignored)"
test "$(cat "${directory}/config/mise.toml")" = 'version = 3'
test "$(cat "${directory}/new-file")" = 'upstream addition'
test ! -e "${directory}/nested"
test "$(git -C "${directory}" rev-parse "refs/workspace/saved-heads/${local_commit}")" = "${local_commit}"
test "$(git -C "${directory}" show "${local_commit}:local-only")" = 'local commit'
backups=("${directory}".backup.*/)
test "${#backups[@]}" -eq 2
for backup in "${backups[@]}"; do
  if [ -f "${backup}checkout/untracked" ]; then
    saved="${backup}checkout"
  fi
done
test "$(cat "${saved}/config/mise.toml")" = 'unstaged edit'
test "$(git -C "${saved}" show :config/mise.toml)" = 'staged edit'
test "$(cat "${saved}/untracked")" = 'user file'
test "$(cat "${saved}/ignored")" = 'ignored file'
test "$(cat "${saved}/new-file")" = 'obstruction'
test -d "${saved}/nested/.git"

# 干净的运行目录重复部署不产生多余备份。
bash "${ROOT_DIR}/scripts/sync-runtime.sh" "${directory}"
backups=("${directory}".backup.*/)
test "${#backups[@]}" -eq 2

# 不接管已有非仓库目录或其他仓库。
mkdir "${root}/occupied"
printf 'existing\n' > "${root}/occupied/file"
if bash "${ROOT_DIR}/scripts/sync-runtime.sh" "${root}/occupied"; then
  printf 'Expected occupied directory to be preserved\n' >&2
  exit 1
fi
test "$(cat "${root}/occupied/file")" = existing
test ! -e "${root}/occupied/.git"
git -C "${directory}" remote set-url origin other-repository
if bash "${ROOT_DIR}/scripts/sync-runtime.sh" "${directory}"; then
  printf 'Expected unrelated repository to be preserved\n' >&2
  exit 1
fi
test "$(git -C "${directory}" remote get-url origin)" = other-repository
printf 'Runtime repository sync tests passed.\n'
