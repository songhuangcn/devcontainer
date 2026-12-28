#!/usr/bin/env bash
# 在临时 home 和命令替身中验证行为，不安装依赖、不改真实用户数据。
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd -- "${SCRIPT_DIR}/.." && pwd)"
root="$(mktemp -d)"
trap 'rm -rf -- "${root}"' EXIT
export HOME="${root}/home"
mkdir -p "${HOME}"
chmod 700 "${HOME}"

# Compose 在启动容器之前准备 home 卷根；重复 setup 保留配置、数据和权限。
setup_root="${root}/workspace/.devcontainer"
mkdir -p "${setup_root}/scripts"
cp "${ROOT_DIR}/scripts/setup.sh" "${setup_root}/scripts/setup.sh"
cp "${ROOT_DIR}/Makefile" "${setup_root}/Makefile"
make_bin="${root}/make-bin"
mkdir -p "${make_bin}"
export TEST_COMPOSE_LOG="${root}/compose.log"
cat > "${make_bin}/docker" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "${TEST_COMPOSE_LOG}"
if [ "$4" = "${TEST_COMPOSE_FAIL_ON:-}" ]; then exit 23; fi
SH
chmod +x "${make_bin}/docker"

local_make() {
  PATH="${make_bin}:${PATH}" make --no-print-directory -C "${setup_root}" "$@"
}

if local_make setup > "${root}/setup-error.log" 2>&1; then
  printf 'Expected make setup to require a manually configured .env\n' >&2
  exit 1
fi
grep -Fq '.env.sample' "${root}/setup-error.log"
test ! -e "${setup_root}/.env"
test ! -e "${setup_root}/data"
test ! -e "${TEST_COMPOSE_LOG}"

printf 'TEST_SETTING=custom\n' > "${setup_root}/.env"
install_command='compose -f docker-compose.yml run --rm --no-deps --pull never -T opencode bash /workspace/.devcontainer/scripts/install.sh'
expected_setup="$(printf '%s\n' 'compose -f docker-compose.yml build opencode' \
  'compose -f docker-compose.yml pull --policy missing docker' "${install_command} --local-setup")"
local_make setup
test "$(cat "${TEST_COMPOSE_LOG}")" = "${expected_setup}"
test -w "${setup_root}/data"
test "$(stat -c %u "${setup_root}/data")" = "$(id -u)"
printf 'user data\n' > "${setup_root}/data/existing"
chmod 700 "${setup_root}/data"
: > "${TEST_COMPOSE_LOG}"
local_make setup
test "$(cat "${TEST_COMPOSE_LOG}")" = "${expected_setup}"
test "$(cat "${setup_root}/.env")" = 'TEST_SETTING=custom'
test "$(cat "${setup_root}/data/existing")" = 'user data'
test "$(stat -c %a "${setup_root}/data")" = 700

# 各步骤失败时停止后续操作；start 不再构建、拉取或安装。
for step in build pull run; do
  : > "${TEST_COMPOSE_LOG}"
  if TEST_COMPOSE_FAIL_ON="${step}" local_make setup; then
    printf 'Expected %s failure to fail make setup\n' "${step}" >&2
    exit 1
  fi
  test "$(tail -n 1 "${TEST_COMPOSE_LOG}" | cut -d ' ' -f 4)" = "${step}"
done
: > "${TEST_COMPOSE_LOG}"
local_make start
test "$(cat "${TEST_COMPOSE_LOG}")" = \
  'compose -f docker-compose.yml up -d --no-build --pull never --remove-orphans'
: > "${TEST_COMPOSE_LOG}"
local_make install
test "$(cat "${TEST_COMPOSE_LOG}")" = "${install_command}"

# 空 home 从 /etc/skel 补齐；已有用户文件不覆盖；参数和退出码原样传递。
bash "${ROOT_DIR}/scripts/entrypoint.sh"
cmp /etc/skel/.bashrc "${HOME}/.bashrc"
test "$(stat -c %a "${HOME}")" = 700
printf 'custom profile\n' > "${HOME}/.profile"
bash "${ROOT_DIR}/scripts/entrypoint.sh" bash -c 'test "$1" = "two words"' -- 'two words'
test "$(cat "${HOME}/.profile")" = 'custom profile'
rc=0
bash "${ROOT_DIR}/scripts/entrypoint.sh" bash -c 'exit 23' || rc=$?
test "${rc}" = 23

# 使用隔离仓库测试配置迁移、双向写回和源文件的原子替换。
runtime="${root}/runtime"
mkdir -p "${runtime}/agents/skills/example" "${HOME}/.config/mise" \
  "${HOME}/.agents" "${HOME}/.claude/skills/legacy"
cp -a "${ROOT_DIR}/scripts" "${runtime}/scripts"
cp -a "${ROOT_DIR}/tests" "${runtime}/tests"
cp -a "${ROOT_DIR}/config" "${runtime}/config"
cp "${ROOT_DIR}/agents/AGENTS.md" "${runtime}/agents/AGENTS.md"
printf 'skill\n' > "${runtime}/agents/skills/example/SKILL.md"
printf 'legacy mise config\n' > "${HOME}/.config/mise/config.toml"
printf 'legacy agents\n' > "${HOME}/.agents/AGENTS.md"
printf 'legacy instructions\n' > "${HOME}/.claude/CLAUDE.md"
printf 'legacy skill\n' > "${HOME}/.claude/skills/legacy/SKILL.md"

# 配置来源不完整时，不迁移已有配置，也不执行应用命令。
mv "${runtime}/config/opencode-service.json" "${runtime}/config/opencode-service.saved"
if bash "${runtime}/scripts/start.sh" touch "${root}/unexpected-start"; then
  printf 'Expected incomplete configuration to stop startup\n' >&2
  exit 1
fi
test ! -e "${root}/unexpected-start"
test ! -L "${HOME}/.config/mise/config.toml"
test "$(cat "${HOME}/.config/mise/config.toml")" = 'legacy mise config'
mv "${runtime}/config/opencode-service.saved" "${runtime}/config/opencode-service.json"

bash "${runtime}/scripts/start.sh"
test ! -e "${runtime}/config/codex-config.toml"
test ! -e "${HOME}/.codex/config.toml"
test ! -L "${HOME}/.codex/config.toml"
test "$(readlink "${HOME}/.config/mise/config.toml")" = "${runtime}/config/mise.toml"
test "$(cat "${HOME}/.config/mise/config.toml.before-workspace-link")" = 'legacy mise config'
test "$(cat "${HOME}/.agents.before-workspace-link/AGENTS.md")" = 'legacy agents'
instruction_paths=(.claude/CLAUDE.md .codex/AGENTS.md .config/opencode/AGENTS.md)
backup_suffixes=(.before-agents-link .before-workspace-link .before-workspace-link)
for instructions in "${instruction_paths[@]}"; do
  test "$(readlink "${HOME}/${instructions}")" = "${runtime}/agents/AGENTS.md"
done
test "$(cat "${HOME}/.claude/CLAUDE.md.before-agents-link")" = 'legacy instructions'
cmp "${runtime}/agents/AGENTS.md" "${HOME}/.agents/AGENTS.md"
test "$(readlink "${HOME}/.agents")" = "${runtime}/agents"
test "$(readlink "${HOME}/.claude/skills")" = '../.agents/skills'
test -f "${HOME}/.claude/skills/example/SKILL.md"
test -f "${HOME}/.claude/skills.before-agents-link/legacy/SKILL.md"

# 旧版的托管指令链接可升级，备份与 Skills 链接继续可用。
previous_home="${root}/previous-home"
mkdir -p "${previous_home}/.cache" "${previous_home}/.claude" "${previous_home}/.codex" \
  "${previous_home}/.config/opencode" "${previous_home}/.agents.before-workspace-link"
ln -s "${runtime}/agents" "${previous_home}/.agents"
ln -s ../.agents/skills "${previous_home}/.claude/skills"
previous_codex_config="${previous_home}/.codex/config.toml"
ln -s "${runtime}/config/codex-config.toml" "${previous_codex_config}"
previous_instructions="${previous_home}/.cache/workspace-agent-instructions.md"
printf 'cached instructions\n' > "${previous_instructions}"
for index in "${!instruction_paths[@]}"; do
  target="${previous_home}/${instruction_paths[index]}"
  ln -s "${previous_instructions}" "${target}"
  printf 'previous %s\n' "${instruction_paths[index]}" > "${target}${backup_suffixes[index]}"
done
HOME="${previous_home}" bash "${runtime}/scripts/start.sh"
test ! -e "${previous_codex_config}"
test ! -L "${previous_codex_config}"
for instructions in "${instruction_paths[@]}"; do
  test "$(readlink "${previous_home}/${instructions}")" = "${runtime}/agents/AGENTS.md"
done
test "$(cat "${previous_instructions}")" = 'cached instructions'
rm "${previous_instructions}"
ln -sfT "${previous_instructions}" "${previous_home}/.codex/AGENTS.md"
ln -sfT ../.agents/AGENTS.md "${previous_home}/.claude/CLAUDE.md"
HOME="${previous_home}" bash "${runtime}/scripts/start.sh"
test ! -e "${previous_codex_config}"
test ! -L "${previous_codex_config}"
for index in "${!instruction_paths[@]}"; do
  target="${previous_home}/${instruction_paths[index]}"
  test "$(readlink "${target}")" = "${runtime}/agents/AGENTS.md"
  test "$(cat "${target}${backup_suffixes[index]}")" = "previous ${instruction_paths[index]}"
done
test -f "${previous_home}/.claude/skills/example/SKILL.md"
test -d "${previous_home}/.agents.before-workspace-link"

# Codex 配置由用户管理，保留普通文件和指向其他路径的链接。
printf 'model = "custom"\n' > "${previous_codex_config}"
HOME="${previous_home}" bash "${runtime}/scripts/start.sh"
test -f "${previous_codex_config}"
test ! -L "${previous_codex_config}"
test "$(cat "${previous_codex_config}")" = 'model = "custom"'
mv "${previous_codex_config}" "${previous_home}/custom-codex.toml"
ln -s ../custom-codex.toml "${previous_codex_config}"
HOME="${previous_home}" bash "${runtime}/scripts/start.sh"
test "$(readlink "${previous_codex_config}")" = '../custom-codex.toml'
test "$(cat "${previous_codex_config}")" = 'model = "custom"'

bash "${runtime}/scripts/start.sh"
cmp "${runtime}/agents/AGENTS.md" "${HOME}/.claude/CLAUDE.md"
printf '\n# edited in home\n' >> "${HOME}/.config/mise/config.toml"
grep -q '# edited in home' "${runtime}/config/mise.toml"
cp "${runtime}/config/mise.toml" "${runtime}/config/mise.new"
printf '# atomically replaced source\n' >> "${runtime}/config/mise.new"
mv "${runtime}/config/mise.new" "${runtime}/config/mise.toml"
grep -q '# atomically replaced source' "${HOME}/.config/mise/config.toml"
GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="${HOME}/.gitconfig" git config --global workspace.test true
test "$(git config -f "${runtime}/config/.gitconfig" workspace.test)" = true
test -L "${HOME}/.gitconfig"
test "$(git config --file "${HOME}/.gitconfig" --get user.name)" = 'Song Huang'
test "$(git config --file "${HOME}/.gitconfig" --get user.email)" = 'hi@hdgcs.com'
rc=0
bash "${runtime}/scripts/start.sh" bash -eu -c '
  test "$1" = "two words"
  flock -n "${HOME}/.cache/workspace-config.lock" true
  exit 23
' -- 'two words' || rc=$?
test "${rc}" = 23

# 隔离测试所用的旧镜像环境；被测脚本仅使用 mise 默认用户目录。
unset MISE_INSTALL_PATH MISE_DATA_DIR MISE_CACHE_DIR MISE_STATE_DIR
export TEST_BIN="${root}/bin" TEST_LOG="${root}/commands.log" TEST_FIXTURES="${root}/fixtures"
export TMPDIR="${root}/tmp"
mkdir -p "${TEST_BIN}" "${TEST_FIXTURES}" "${TMPDIR}"

cat > "${TEST_BIN}/curl" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
url='' output=''
while [ $# -gt 0 ]; do
  case "$1" in
    -o) output="$2"; shift 2 ;;
    --retry) shift 2 ;;
    https://*) url="$1"; shift ;;
    *) shift ;;
  esac
done
printf 'download %s\n' "${url}" >> "${TEST_LOG}"
case "${url}" in
  https://mise.run)
    cat <<'INSTALLER'
#!/usr/bin/env sh
cp "${TEST_BIN}/fake-mise" "${HOME}/.local/bin/mise"
chmod +x "${HOME}/.local/bin/mise"
printf '%s\n' "${MISE_VERSION}" > "${TEST_FIXTURES}/mise-version"
INSTALLER
    ;;
  */multica-cli-*.tar.gz) cp "${TEST_FIXTURES}/multica.tar.gz" "${output}" ;;
  */checksums.txt) printf '%064d  multica-cli-0.18.0-linux-%s.tar.gz\n' 0 "$(dpkg --print-architecture)" > "${output}" ;;
  *) exit 1 ;;
esac
SH
cat > "${TEST_BIN}/fake-mise" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'mise %s (%s)\n' "$*" "${PWD}" >> "${TEST_LOG}"
case "$1" in
  --version) printf '%s linux-test\n' "$(cat "${TEST_FIXTURES}/mise-version")" ;;
  self-update)
    test "$*" = 'self-update --yes --no-plugins 2026.12.17'
    printf '%s\n' "$4" > "${TEST_FIXTURES}/mise-version"
    ;;
  which) printf '%s/%s\n' "${TEST_BIN}" "$2" ;;
  install) test -r "${HOME}/.config/mise/config.toml" ;;
  reshim) ;;
  exec)
    shift 2
    if [ "$1" != python ]; then
      "$@"
      printf 'smoke\n' >> "${TEST_LOG}"
    fi
    ;;
  *) exit 1 ;;
esac
SH
cat > "${TEST_BIN}/sha256sum" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
test "$*" = '--check -'
read -r checksum file
test "${#checksum}" = 64
test -f "${file}"
printf 'checksum %s\n' "${file}" >> "${TEST_LOG}"
case "${file}:${TEST_FAIL_CHECKSUM:-}" in
  multica-*:multica) exit 1 ;;
esac
SH
cat > "${TEST_FIXTURES}/multica" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
case "$1" in
  version) printf 'multica version 0.18.0\n' ;;
  auth) test "${TEST_AUTHENTICATED:-0}" = 1 ;;
  login) printf 'login\n' >> "${TEST_LOG}" ;;
  daemon) printf 'daemon\n' >> "${TEST_LOG}" ;;
  *) exit 1 ;;
esac
SH
tar -czf "${TEST_FIXTURES}/multica.tar.gz" -C "${TEST_FIXTURES}" multica
for tool in codex claude opencode agy docker-compose buildx; do
  printf '#!/bin/sh\nprintf "test-cli 1.0\\n"\n' > "${TEST_BIN}/${tool}"
done
chmod +x "${TEST_BIN}"/*
export PATH="${TEST_BIN}:${PATH}"

if env -u OPENCODE_SERVER_PASSWORD MULTICA_TOKEN=test-token bash "${runtime}/scripts/install.sh" --local-setup; then
  printf 'Expected local setup to require OPENCODE_SERVER_PASSWORD\n' >&2
  exit 1
fi
if env -u MULTICA_TOKEN OPENCODE_SERVER_PASSWORD=test-password bash "${runtime}/scripts/install.sh" --local-setup; then
  printf 'Expected local setup without Multica auth to require MULTICA_TOKEN\n' >&2
  exit 1
fi
test ! -e "${TEST_LOG}"
legacy_launcher="${HOME}/.local/bin/autoteam"
OPENCODE_SERVER_PASSWORD=test-password MULTICA_TOKEN=test-token bash "${runtime}/scripts/install.sh" --local-setup
test -x "${HOME}/.local/bin/mise"
test "$(cat "${TEST_FIXTURES}/mise-version")" = 2026.12.17
test -x "${HOME}/.local/bin/multica"
test ! -e "${legacy_launcher}"
test "$(readlink "${HOME}/.docker/cli-plugins/docker-compose")" = "${TEST_BIN}/docker-compose"
test "$(readlink "${HOME}/.docker/cli-plugins/docker-buildx")" = "${TEST_BIN}/buildx"
test "$(readlink "${HOME}/.claude/CLAUDE.md")" = "${runtime}/agents/AGENTS.md"
test -r "${HOME}/.claude/CLAUDE.md"
test -f "${HOME}/.claude/CLAUDE.md.before-agents-link"
test -f "${HOME}/.claude/skills.before-agents-link/legacy/SKILL.md"

# 从持久化 home 中的旧版 mise 升级，已有更新版本时保留它。
printf '2026.12.11\n' > "${TEST_FIXTURES}/mise-version"
printf '#!/bin/sh\nexit 0\n' > "${legacy_launcher}"
chmod +x "${legacy_launcher}"
env -u MULTICA_TOKEN TEST_AUTHENTICATED=1 OPENCODE_SERVER_PASSWORD=test-password bash "${runtime}/scripts/install.sh" --local-setup
test "$(cat "${TEST_FIXTURES}/mise-version")" = 2026.12.17
test ! -e "${legacy_launcher}"
printf '2026.12.18\n' > "${TEST_FIXTURES}/mise-version"
bash "${runtime}/scripts/install.sh"
test "$(cat "${TEST_FIXTURES}/mise-version")" = 2026.12.18
test ! -e "${legacy_launcher}"
test "$(grep -c '^download https://mise.run$' "${TEST_LOG}")" = 1
test "$(grep -c '^mise self-update ' "${TEST_LOG}")" = 1
test "$(grep -c '^mise install --yes (' "${TEST_LOG}")" = 3
test "$(grep -c '^smoke$' "${TEST_LOG}")" = 3
test -z "$(ls -A "${TMPDIR}")"

# 校验失败不能覆盖 Multica，也不能继续 smoke。
printf 'existing tool\n' > "${HOME}/.local/bin/multica"
if TEST_FAIL_CHECKSUM=multica bash "${runtime}/scripts/install.sh"; then
  printf 'Expected checksum failure for multica\n' >&2
  exit 1
fi
test "$(cat "${HOME}/.local/bin/multica")" = 'existing tool'
test "$(grep -c '^smoke$' "${TEST_LOG}")" = 3

# 已有备份时拒绝覆盖；依赖安装失败时不得继续执行 smoke。
rm "${HOME}/.claude/CLAUDE.md"
printf 'new instructions\n' > "${HOME}/.claude/CLAUDE.md"
if bash "${runtime}/scripts/install.sh"; then
  printf 'Expected backup conflict to fail\n' >&2
  exit 1
fi
test "$(cat "${HOME}/.claude/CLAUDE.md")" = 'new instructions'
rm "${HOME}/.claude/CLAUDE.md"
ln -s "${runtime}/agents/AGENTS.md" "${HOME}/.claude/CLAUDE.md"
cat > "${HOME}/.local/bin/mise" <<'SH'
#!/usr/bin/env bash
exit 42
SH
rc=0
bash "${runtime}/scripts/install.sh" || rc=$?
test "${rc}" = 42
test "$(grep -c '^smoke$' "${TEST_LOG}")" = 3

# 已登录不需要 token；未登录时登录成功后以前台方式启动 daemon。
cp "${TEST_FIXTURES}/multica" "${HOME}/.local/bin/multica"
chmod +x "${HOME}/.local/bin/multica"
export PATH="${HOME}/.local/bin:${PATH}"
if MULTICA_DAEMON_ID=not-a-uuid MULTICA_TOKEN=test-token bash "${ROOT_DIR}/scripts/start-multica.sh" > "${root}/daemon-error.log" 2>&1; then
  printf 'Expected an invalid daemon ID to fail\n' >&2
  exit 1
fi
grep -Fq 'uuidgen' "${root}/daemon-error.log"
TEST_AUTHENTICATED=1 env -u MULTICA_DAEMON_ID bash "${ROOT_DIR}/scripts/start-multica.sh"
TEST_AUTHENTICATED=1 MULTICA_DAEMON_ID='' bash "${ROOT_DIR}/scripts/start-multica.sh"
export MULTICA_DAEMON_ID=00000000-0000-4000-8000-000000000001
TEST_AUTHENTICATED=1 bash "${ROOT_DIR}/scripts/start-multica.sh"
MULTICA_TOKEN=test-token bash "${ROOT_DIR}/scripts/start-multica.sh"
test "$(grep -c '^login$' "${TEST_LOG}")" = 1
test "$(grep -c '^daemon$' "${TEST_LOG}")" = 4
if env -u MULTICA_TOKEN bash "${ROOT_DIR}/scripts/start-multica.sh"; then
  printf 'Expected missing token to fail\n' >&2
  exit 1
fi
bash "${SCRIPT_DIR}/test-sync-runtime.sh"
bash "${SCRIPT_DIR}/test-deploy-setup.sh"
printf 'Runtime script tests passed.\n'
