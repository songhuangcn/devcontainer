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

# 先装上一版 mise，再让正常入口执行迁移。
curl -fsSL --retry 3 https://mise.run | MISE_VERSION=2026.12.11 sh
assert_version '2026\.12\.11' mise --version
bash "${ROOT_DIR}/scripts/install.sh"
assert_version '2026\.12\.17' mise --version

assert_version '24\.[0-9]+\.[0-9]+' mise exec -- node --version
assert_version '3\.14\.[0-9]+' mise exec -- python --version
assert_version '2\.6\.7' mise exec -- opencode --version
assert_version '0\.180\.0' mise exec -- codex --version
assert_version '2\.1\.358' mise exec -- claude --version
assert_version '1\.6\.4' mise exec -- agy --version
assert_version '2\.107\.[0-9]+' mise exec -- gh --version
assert_version '29\.9\.[0-9]+' mise exec -- docker --version
assert_version '5\.7\.[0-9]+' mise exec -- docker compose version
assert_version '0\.39\.1' mise exec -- docker buildx version
assert_version '1\.32\.[0-9]+' mise exec -- kubectl version --client
assert_version '0\.14\.0' mise exec -- uv --version
assert_version '16\.0\.[0-9]+' mise exec -- rg --version
assert_version '1\.0\.102' mise exec -- lark-cli --version
assert_version '3\.14(\.[0-9]+)?' mise exec -- pandoc --version
assert_version '0\.17\.0' mise exec -- tectonic --version
assert_version '0\.19\.0' "${HOME}/.local/bin/multica" version

for plugin in docker-compose docker-buildx; do
  test -L "${HOME}/.docker/cli-plugins/${plugin}"
  test -x "${HOME}/.docker/cli-plugins/${plugin}"
done

mise exec -- python -m pip check
mise exec -- python - <<'PY'
import defusedxml, jsonschema, numpy, pypdf, pymupdf, yaml, requests, ruamel.yaml, urllib3
from importlib.metadata import version

for package in ("defusedxml", "jsonschema", "numpy", "pypdf", "pymupdf", "pyyaml", "ruamel.yaml"):
    print(f"{package} {version(package)}")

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

# 在独立项目中验证锁定同步与内联脚本的缺锁错误。
cd "$(mktemp -d)"
mise exec -- uv init --bare --no-workspace --python 3.14 sample
cd sample
mise exec -- uv venv
mise exec -- uv lock
mise exec -- uv sync --locked
.venv/bin/python -c 'import sys; assert sys.version_info[:2] == (3, 14)'
printf '# /// script\n# dependencies = ["requests"]\n# ///\n' > inline.py
if UV_LOCKED=1 mise exec -- uv run inline.py 2>error.log; then
  echo 'Expected missing script lock to fail' >&2
  exit 1
fi
cat error.log
grep -qi 'lock' error.log

# 验证空配置和旧配置，重复应用时保留当前字号。
mise exec -- node - "${ROOT_DIR}/config/opencode-web-settings.js" <<'JS'
const assert = require("node:assert/strict");
const source = require("node:fs").readFileSync(process.argv[2], "utf8");
const apply = new Function("localStorage", "location", source);
const prefix = "opencode.global.dat:";
for (const legacy of [null, "settings.v3", prefix + "settings.v3"]) {
  const data = new Map();
  const storage = { getItem: k => data.get(k) ?? null, setItem: (k,v) => data.set(k,v) };
  const read = k => JSON.parse(data.get(prefix + k));
  if (legacy) data.set(legacy, '{"navigation":{"rowActions":["archive"]},"appearance":{"tabLayout":"inbox","fontSize":17}}');
  let reloads = 0;
  for (let i = 0; i < 2; i++) {
    apply(storage, {reload: () => reloads++});
    const settings = read("settings.v3");
    assert.equal(settings.appearance?.fontSize, i ? 19 : legacy ? 17 : undefined);
    assert.equal(settings.general.showCustomAgents, true);
    assert.equal(settings.navigation.mode, "sessions");
    assert.equal(settings.navigation.groupBy, "status");
    assert.equal(settings.navigation.sidebarSort, "recent");
    assert.deepEqual(settings.navigation.rowActions, ["hideUntilReply"]);
    assert.equal(read("layout").sidebar.opened, true);
    assert.equal(read("language").locale, "en");
    settings.appearance = {fontSize: 19};
    data.set(prefix + "settings.v3", JSON.stringify(settings));
  }
  assert.equal(reloads, 2);
}
JS
