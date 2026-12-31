#!/usr/bin/env bash
# 在 .runtime/ 下的干净上游副本中验证 patches/ 能按顺序应用。
# 默认使用 UPSTREAM 记录的 commit；离线时可指定本地上游仓库目录。
set -euo pipefail

usage() {
  cat <<'EOF'
用法: scripts/check-patches.sh [--ref <上游 ref>] [--source <本地上游仓库目录>] [--patches <补丁目录>] [--keep]

  在 .runtime/ 下创建干净副本并调用 scripts/apply-patches.sh 验证补丁。
  --ref     指定上游 tag/branch/commit；默认使用 UPSTREAM 记录的 commit。
  --source  使用本地上游仓库代替从 GitHub 克隆（离线场景）。
  --patches 指定补丁目录；默认使用本仓库 patches/。
  --keep    成功后保留 .runtime 临时副本便于检查。
EOF
}

# 将 ref 解析为明确 commit：优先本地分支、克隆后的 origin 远程分支、tag，最后按对象/SHA 解析。
resolve_commit() {
  local repo="$1"
  local target_ref="$2"
  local candidate commit
  for candidate in \
    "refs/heads/${target_ref}" \
    "refs/remotes/origin/${target_ref}" \
    "refs/tags/${target_ref}" \
    "${target_ref}"; do
    if commit="$(git -C "${repo}" rev-parse --verify --quiet "${candidate}^{commit}")"; then
      if [[ "${commit}" =~ ^[0-9a-f]{40}$ ]]; then
        printf '%s\n' "${commit}"
        return 0
      fi
    fi
  done
  return 1
}

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "${script_dir}/.." && pwd)"
upstream_file="${repo_root}/UPSTREAM"

if [[ ! -f "${upstream_file}" ]]; then
  echo "错误：缺少 UPSTREAM 文件：${upstream_file}" >&2
  exit 1
fi
upstream_repo="$(sed -n 's/^repo=//p' "${upstream_file}")"
upstream_commit="$(sed -n 's/^commit=//p' "${upstream_file}")"
if [[ -z "${upstream_repo}" || -z "${upstream_commit}" ]]; then
  echo "错误：UPSTREAM 缺少 repo 或 commit" >&2
  exit 1
fi

ref="${upstream_commit}"
source_dir=""
patch_dir=""
keep=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --ref)
      [[ $# -ge 2 ]] || { usage >&2; exit 2; }
      ref="$2"
      shift 2
      ;;
    --source)
      [[ $# -ge 2 ]] || { usage >&2; exit 2; }
      source_dir="$2"
      shift 2
      ;;
    --patches)
      [[ $# -ge 2 ]] || { usage >&2; exit 2; }
      patch_dir="$2"
      shift 2
      ;;
    --keep)
      keep=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "错误：未知参数：$1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [[ -z "${ref}" ]]; then
  echo "错误：--ref 不能为空" >&2
  exit 2
fi

runtime_dir="${repo_root}/.runtime"
mkdir -p "${runtime_dir}"
work_dir="$(mktemp -d "${runtime_dir}/check-patches.XXXXXX")"

cleanup() {
  local status=$?
  trap - EXIT
  if (( status == 0 )) && (( keep == 1 )); then
    echo "已保留临时副本：${work_dir}"
  else
    rm -rf "${work_dir}"
  fi
  exit "${status}"
}
trap cleanup EXIT

copy_dir="${work_dir}/upstream"
if [[ -n "${source_dir}" ]]; then
  if [[ ! -d "${source_dir}" ]]; then
    echo "错误：本地上游目录不存在：${source_dir}" >&2
    exit 1
  fi
  git clone -q --no-hardlinks "${source_dir}" "${copy_dir}"
  if ! resolved_commit="$(resolve_commit "${copy_dir}" "${ref}")"; then
    echo "错误：无法在本地上游副本中解析 ref：${ref}" >&2
    exit 1
  fi
  git -C "${copy_dir}" checkout -q --detach "${resolved_commit}"
else
  git init -q "${copy_dir}"
  git -C "${copy_dir}" remote add origin "https://github.com/${upstream_repo}.git"
  git -C "${copy_dir}" fetch -q --depth 1 origin "${ref}"
  if ! resolved_commit="$(git -C "${copy_dir}" rev-parse --verify --quiet 'FETCH_HEAD^{commit}')"; then
    echo "错误：无法解析上游 FETCH_HEAD 为 commit：${ref}" >&2
    exit 1
  fi
  git -C "${copy_dir}" checkout -q --detach "${resolved_commit}"
fi

if [[ -n "$(git -C "${copy_dir}" status --porcelain)" ]]; then
  echo "错误：临时副本不干净" >&2
  exit 1
fi

echo "干净副本：${copy_dir} @ $(git -C "${copy_dir}" rev-parse HEAD)"
if [[ -n "${patch_dir}" ]]; then
  bash "${script_dir}/apply-patches.sh" "${copy_dir}" "${patch_dir}"
else
  bash "${script_dir}/apply-patches.sh" "${copy_dir}"
fi
