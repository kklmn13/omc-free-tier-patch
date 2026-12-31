#!/usr/bin/env bash
# 将 patches/ 目录下的 *.patch 按文件名顺序应用到目标上游副本。
# 先在外部临时副本中顺序预检全部补丁（覆盖多补丁依赖），全部通过后才修改目标；
# 目标应用过程中若异常失败，会按逆序回滚已应用补丁，避免部分应用被误报成功。
set -euo pipefail

usage() {
  cat <<'EOF'
用法: scripts/apply-patches.sh <目标上游目录> [补丁目录]

  目标上游目录  必须是已检出的 git 工作区（例如干净的上游源码副本）。
  补丁目录      默认使用本仓库的 patches/，按文件名 C 字典序应用 *.patch。
EOF
}

if [[ $# -lt 1 || $# -gt 2 ]]; then
  usage >&2
  exit 2
fi

target="$1"
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "${script_dir}/.." && pwd)"
patch_dir="${2:-${repo_root}/patches}"

if [[ ! -d "${target}" ]]; then
  echo "错误：目标目录不存在：${target}" >&2
  exit 1
fi
if [[ ! -d "${patch_dir}" ]]; then
  echo "错误：补丁目录不存在：${patch_dir}" >&2
  exit 1
fi

target="$(cd "${target}" && pwd)"
patch_dir="$(cd "${patch_dir}" && pwd)"

if ! git -C "${target}" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  echo "错误：目标必须是 git 工作区：${target}" >&2
  exit 1
fi

mapfile -t patches < <(find "${patch_dir}" -maxdepth 1 -type f -name '*.patch' -print | LC_ALL=C sort)
if [[ ${#patches[@]} -eq 0 ]]; then
  echo "错误：补丁目录中没有 *.patch：${patch_dir}" >&2
  exit 1
fi
for patch in "${patches[@]}"; do
  if [[ ! -s "${patch}" ]]; then
    echo "错误：补丁文件为空：${patch}" >&2
    exit 1
  fi
done

runtime_dir="${repo_root}/.runtime"
mkdir -p "${runtime_dir}"
preflight_root="$(mktemp -d "${runtime_dir}/preflight.XXXXXX")"
preflight_tree="${preflight_root}/tree"
applied=()

cleanup() {
  local status=$?
  trap - EXIT
  if (( status != 0 )) && (( ${#applied[@]} > 0 )); then
    local i
    for ((i = ${#applied[@]} - 1; i >= 0; i--)); do
      if ! git -C "${target}" apply -R "${applied[$i]}"; then
        echo "警告：回滚失败：${applied[$i]}" >&2
      fi
    done
  fi
  rm -rf "${preflight_root}"
  exit "${status}"
}
trap cleanup EXIT

mkdir -p "${preflight_tree}"
# 复制当前工作树（不含 .git）到仓库 .runtime 下的外部临时副本，按真实目标状态预检。
tar -C "${target}" --exclude='./.git' -cf - . | tar -C "${preflight_tree}" -xf -
git -C "${preflight_tree}" init -q

for patch in "${patches[@]}"; do
  echo "预检补丁：$(basename "${patch}")"
  git -C "${preflight_tree}" apply --check "${patch}"
  git -C "${preflight_tree}" apply "${patch}"
done

echo "预检通过，共 ${#patches[@]} 个补丁；开始应用到目标：${target}"
for patch in "${patches[@]}"; do
  git -C "${target}" apply "${patch}"
  applied+=("${patch}")
  echo "已应用：$(basename "${patch}")"
done

echo "全部补丁应用成功。"
