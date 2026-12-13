#!/usr/bin/env bash
# 在一次性容器中验证真实安装，不能在持久化用户 home 中直接执行。
set -euo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export PATH="${HOME}/.local/bin:${PATH}"

bash "${ROOT_DIR}/scripts/entrypoint.sh"
cd /tmp

assert_version() {
  local pattern="$1" version
  shift
  version="$("$@")"
  printf '%s\n' "${version}"
  if ! [[ "${version}" =~ (^|[^[:digit:].])v?${pattern}([^[:alnum:].]|$) ]]; then
    printf 'Unexpected version from %s (expected %s)\n' "$*" "${pattern}" >&2
    return 1
  fi
}

# 先装与持久化 home 相同的旧版，再让正常入口执行迁移。
curl -fsSL --retry 3 https://mise.run | MISE_VERSION=2026.12.3 sh
assert_version '2026\.12\.3' mise --version
bash "${ROOT_DIR}/scripts/install.sh"
assert_version '2026\.12\.4' mise --version

assert_version '24\.[0-9]+\.[0-9]+' mise exec -- node --version
assert_version '3\.14\.[0-9]+' mise exec -- python --version
assert_version '2\.4\.6' mise exec -- opencode --version
assert_version '0\.175\.0' mise exec -- codex --version
assert_version '2\.1\.340' mise exec -- claude --version
assert_version '1\.5\.27' mise exec -- agy --version
assert_version '2\.106\.[0-9]+' mise exec -- gh --version
assert_version '29\.9\.[0-9]+' mise exec -- docker --version
assert_version '5\.7\.[0-9]+' mise exec -- docker compose version
assert_version '0\.39\.1' mise exec -- docker buildx version
assert_version '1\.32\.[0-9]+' mise exec -- kubectl version --client
assert_version '0\.13\.13' mise exec -- uv --version
assert_version '16\.0\.[0-9]+' mise exec -- rg --version
assert_version '1\.0\.100' mise exec -- lark-cli --version
assert_version '3\.14(\.[0-9]+)?' mise exec -- pandoc --version
assert_version '0\.17\.0' mise exec -- tectonic --version
assert_version '0\.15\.0' "${HOME}/.local/bin/multica" version

for plugin in docker-compose docker-buildx; do
  test -L "${HOME}/.docker/cli-plugins/${plugin}"
  test -x "${HOME}/.docker/cli-plugins/${plugin}"
done

mise exec -- python -m pip check
mise exec -- python - <<'PY'
import defusedxml, jsonschema, numpy, pypdf, pymupdf, yaml, requests, ruamel.yaml, urllib3
from importlib.metadata import version

for package, minor, min_patch in (("requests", (2, 33), 1), ("urllib3", (2, 7), 0)):
    installed = version(package)
    parts = tuple(map(int, installed.split(".")[:3]))
    assert parts[:2] == minor and parts[2] >= min_patch, (package, installed)
    print(f"{package} {installed}")
PY

mise settings set jobs 2
grep -q 'jobs = 2' "${ROOT_DIR}/config/mise.toml"
test -r "${HOME}/.claude/CLAUDE.md"
test -d "${HOME}/.claude/skills"
