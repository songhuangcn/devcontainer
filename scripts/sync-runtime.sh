#!/usr/bin/env bash
# 让持久化运行目录与部署提交一致；清理前备份在线文件改动。
set -euo pipefail

repository="${RUNTIME_REPOSITORY:-https://github.com/songhuangcn/devcontainer.git}"
revision="${RUNTIME_REVISION:?请指定 RUNTIME_REVISION}"
directory="${1:-/workspace/.devcontainer}"

mkdir -p -- "$(dirname -- "${directory}")"
exec 9>"${directory}.sync.lock"
flock 9

if [ -L "${directory}" ]; then
  printf 'Refusing to update a symlinked runtime directory: %s\n' "${directory}" >&2
  exit 1
fi
mkdir -p -- "${directory}"
directory="$(cd -- "${directory}" && pwd -P)"
if [ ! -e "${directory}/.git" ]; then
  if [ -n "$(find "${directory}" -mindepth 1 -maxdepth 1 -print -quit)" ]; then
    printf 'Runtime directory is not empty; existing files were left untouched: %s\n' "${directory}" >&2
    exit 1
  fi
  git init -q "${directory}"
  git -C "${directory}" remote add origin "${repository}"
fi

if [ "$(git -C "${directory}" rev-parse --show-toplevel)" != "${directory}" ] || \
   [ "$(git -C "${directory}" remote get-url origin)" != "${repository}" ]; then
  printf 'Runtime directory belongs to a different repository; refusing to overwrite it: %s\n' "${directory}" >&2
  exit 1
fi

git -C "${directory}" fetch --no-tags origin "${revision}"
target="$(git -C "${directory}" rev-parse --verify 'FETCH_HEAD^{commit}')"
current="$(git -C "${directory}" rev-parse --verify HEAD 2>/dev/null || true)"
changes="$(git -C "${directory}" status --porcelain --untracked-files=all --ignored)"
if [ -n "${changes}" ]; then
  backup="$(mktemp -d -- "${directory}.backup.XXXXXXXX")"
  cp -a -- "${directory}" "${backup}/checkout"
  printf 'Preserved runtime checkout with local changes at %s\n' "${backup}/checkout"
fi

# 保留 detached HEAD 上的本地提交，但不要求部署提交包含它们。
if [ -n "${current}" ] && [ "${current}" != "${target}" ]; then
  git -C "${directory}" update-ref "refs/workspace/saved-heads/${current}" "${current}"
fi
git -C "${directory}" checkout --force --detach "${target}"
git -C "${directory}" clean -ffdx
git -C "${directory}" update-ref refs/workspace/deployed "${target}"
