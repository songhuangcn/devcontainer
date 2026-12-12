#!/usr/bin/env bash
# 在容器内安装工具；所有产物留在共享 home 中，可独立重复执行。
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
export PATH="${HOME}/.local/bin:${PATH}"

# Compose 已加载 .env；本地首次 setup 检查启动所需配置，不影响 k3s 的安装。
if [ "${1:-}" = --local-setup ]; then
  : "${OPENCODE_SERVER_PASSWORD:?请在 .env 中配置 OPENCODE_SERVER_PASSWORD}"
  if [ -z "${MULTICA_TOKEN:-}" ] && ! multica auth status >/dev/null 2>&1; then
    printf '[setup] Multica 尚未登录，请在 .env 中配置 MULTICA_TOKEN。\n' >&2
    exit 1
  fi
fi

mkdir -p "${HOME}/.cache" "${HOME}/.local/bin" \
  "${HOME}/.docker/cli-plugins" "${HOME}/.claude"
# 多个容器共享 home，安装和链接迁移必须串行。
exec 9>"${HOME}/.cache/workspace-install.lock"
flock 9

bash "${SCRIPT_DIR}/start.sh"

# 从临时目录读取用户全局配置，避免当前项目的 mise 配置干扰安装。
install_dir="$(mktemp -d)"
trap 'rm -rf -- "${install_dir}"' EXIT
cd "${install_dir}"

# 此版本起，mise 的 opencode 别名从 GitHub Releases 安装 2.2+。
mise_min_version=2026.12.4
if [ ! -x "${HOME}/.local/bin/mise" ]; then
  curl -fsSL --retry 3 https://mise.run | MISE_VERSION="${mise_min_version}" sh
else
  mise_version="$(mise --version)"
  mise_version="${mise_version%% *}"
  if [ "$(printf '%s\n' "${mise_min_version}" "${mise_version}" | sort -V | head -n 1)" != "${mise_min_version}" ]; then
    mise self-update --yes --no-plugins "${mise_min_version}"
  fi
fi

mise install --yes
mise reshim
mise exec -- python -m pip install --no-cache-dir \
  defusedxml \
  'jsonschema[format]>=4.17' \
  numpy \
  pypdf \
  pymupdf \
  pyyaml \
  requests~=2.33.1 \
  'ruamel.yaml>=0.17' \
  urllib3~=2.7.0

compose_bin="$(mise which docker-compose)"
buildx_bin="$(mise which buildx)"
ln -sfnT -- "${compose_bin}" "${HOME}/.docker/cli-plugins/docker-compose"
ln -sfnT -- "${buildx_bin}" "${HOME}/.docker/cli-plugins/docker-buildx"

# 不在 mise registry 中的工具独立安装到用户默认 bin，校验后才替换已有文件。
MULTICA_VERSION=0.15.0
archive="multica-cli-${MULTICA_VERSION}-linux-$(dpkg --print-architecture).tar.gz"
curl -fsSL --retry 3 "https://github.com/multica-ai/multica/releases/download/v${MULTICA_VERSION}/${archive}" -o "${archive}"
curl -fsSL --retry 3 "https://github.com/multica-ai/multica/releases/download/v${MULTICA_VERSION}/checksums.txt" -o checksums.txt
grep -F " ${archive}" checksums.txt | sha256sum --check -
tar -xzf "${archive}" multica
install -m 755 multica "${HOME}/.local/bin/multica"

AUTOTEAM_LAUNCHER_REF=47edf2b69b85d3a229e579f7c8f89607a7d5174b
AUTOTEAM_LAUNCHER_SHA256=c3d0e9fd5546cf189e9e7094b5134e65859f95adefd425521df86efa1eb30321
curl -fsSL --retry 3 "https://raw.githubusercontent.com/autoteam-ai/autoteam/${AUTOTEAM_LAUNCHER_REF}/skills/autoteam/bin/autoteam-launcher" -o autoteam
printf '%s  autoteam\n' "${AUTOTEAM_LAUNCHER_SHA256}" | sha256sum --check -
install -m 755 autoteam "${HOME}/.local/bin/autoteam"

multica version
mise exec -- bash "${SCRIPT_DIR}/../tests/smoke-agent-cli-launchers.sh"
