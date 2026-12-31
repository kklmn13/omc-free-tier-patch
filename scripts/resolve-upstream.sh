#!/usr/bin/env bash
# 解析上游目标版本与补丁仓库发布标识，并判断是否需要构建/发布。
# 定时任务查询上游最新 Release；手动触发可通过 UPSTREAM_REF 指定 ref。
# 已存在同 tag Release 时安全跳过（force_build 仅重建产物，不覆盖已有 Release）。
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "${script_dir}/.." && pwd)"
upstream_file="${repo_root}/UPSTREAM"

event_name="${EVENT_NAME:?缺少 EVENT_NAME}"
repository="${REPOSITORY:?缺少 REPOSITORY}"
upstream_ref_input="${UPSTREAM_REF:-}"
force_build="${FORCE_BUILD:-false}"
publish_input="${PUBLISH_RELEASE:-}"

if [[ ! -f "${upstream_file}" ]]; then
  echo "错误：缺少 UPSTREAM 文件：${upstream_file}" >&2
  exit 1
fi
upstream_repo="$(sed -n 's/^repo=//p' "${upstream_file}")"
if [[ ! "${upstream_repo}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; then
  echo "错误：UPSTREAM repo 非法：${upstream_repo}" >&2
  exit 1
fi
if [[ ! "${repository}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; then
  echo "错误：当前仓库名非法：${repository}" >&2
  exit 1
fi
case "${force_build}" in
  true|false) ;;
  *)
    echo "错误：FORCE_BUILD 必须为 true 或 false：${force_build}" >&2
    exit 1
    ;;
esac

publish_requested=false
case "${event_name}" in
  schedule)
    publish_requested=true
    ;;
  push)
    publish_requested=false
    ;;
  workflow_dispatch)
    case "${publish_input:-true}" in
      true) publish_requested=true ;;
      false) publish_requested=false ;;
      *)
        echo "错误：PUBLISH_RELEASE 必须为 true 或 false：${publish_input}" >&2
        exit 1
        ;;
    esac
    ;;
  *)
    echo "错误：不支持的事件类型：${event_name}" >&2
    exit 1
    ;;
esac

if ! git -C "${repo_root}" rev-parse --verify HEAD >/dev/null 2>&1; then
  echo "错误：补丁仓库缺少 git 提交" >&2
  exit 1
fi
patch_commit="$(git -C "${repo_root}" rev-parse HEAD)"
if [[ -n "$(git -C "${repo_root}" status --porcelain)" ]]; then
  echo "错误：补丁仓库工作区不干净，无法确定 patch commit" >&2
  exit 1
fi

if [[ -n "${upstream_ref_input}" ]]; then
  upstream_ref="${upstream_ref_input}"
else
  upstream_ref="$(gh api "repos/${upstream_repo}/releases/latest" --jq .tag_name)"
  if [[ -z "${upstream_ref}" || "${upstream_ref}" == "null" ]]; then
    echo "错误：未能获取上游最新 Release tag" >&2
    exit 1
  fi
fi
encoded_ref="$(python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "${upstream_ref}")"
upstream_commit="$(gh api "repos/${upstream_repo}/commits/${encoded_ref}" --jq .sha)"
if [[ ! "${upstream_commit}" =~ ^[0-9a-f]{40}$ ]]; then
  echo "错误：未能解析上游 commit：${upstream_ref}" >&2
  exit 1
fi

omc_json="$(gh api -H "Accept: application/vnd.github.raw" \
  "repos/${upstream_repo}/contents/go/assets/omc.json?ref=${upstream_commit}")"
upstream_version="$(printf '%s' "${omc_json}" | python3 -c 'import json, sys; print(json.load(sys.stdin)["plugin_version"])')"
if [[ ! "${upstream_version}" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
  echo "错误：上游 descriptor 版本非法：${upstream_version}" >&2
  exit 1
fi

if [[ "${upstream_ref}" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  if [[ "${upstream_ref}" != "v${upstream_version}" ]]; then
    echo "错误：上游 ref ${upstream_ref} 与 descriptor 版本 ${upstream_version} 不一致" >&2
    exit 1
  fi
  upstream_tag="${upstream_ref}"
else
  upstream_tag="v${upstream_version}"
fi

release_tag="v${upstream_version}-patch.${patch_commit:0:12}"
if [[ ! "${release_tag}" =~ ^[A-Za-z0-9._+-]+$ ]]; then
  echo "错误：生成的 Release tag 非法：${release_tag}" >&2
  exit 1
fi

runtime_dir="${repo_root}/.runtime"
mkdir -p "${runtime_dir}"
err_file="$(mktemp "${runtime_dir}/resolve-release.XXXXXX")"
cleanup() {
  rm -f "${err_file}"
}
trap cleanup EXIT

release_exists=false
if gh api "repos/${repository}/releases/tags/${release_tag}" >/dev/null 2>"${err_file}"; then
  release_exists=true
elif grep -q '(HTTP 404)' "${err_file}"; then
  release_exists=false
else
  echo "错误：查询已有 Release 失败，拒绝推断不存在：" >&2
  cat "${err_file}" >&2
  exit 1
fi

should_build=true
should_publish=false
if [[ "${release_exists}" == "true" ]]; then
  if [[ "${force_build}" == "true" ]]; then
    echo "同 tag Release 已存在（${release_tag}）；force_build=true 仅重建并上传工作流产物，不覆盖已有 Release。"
  else
    should_build=false
    echo "同 tag Release 已存在（${release_tag}），安全跳过构建与发布。"
  fi
else
  should_publish="${publish_requested}"
fi

{
  echo "should_build=${should_build}"
  echo "should_publish=${should_publish}"
  echo "upstream_repo=${upstream_repo}"
  echo "upstream_ref=${upstream_ref}"
  echo "upstream_tag=${upstream_tag}"
  echo "upstream_commit=${upstream_commit}"
  echo "upstream_version=${upstream_version}"
  echo "patch_commit=${patch_commit}"
  echo "release_tag=${release_tag}"
} >> "${GITHUB_OUTPUT:?缺少 GITHUB_OUTPUT}"

echo "上游: ${upstream_repo} ${upstream_ref} (${upstream_commit}) version=${upstream_version}"
echo "补丁提交: ${patch_commit}；目标 Release tag: ${release_tag}"
echo "should_build=${should_build} should_publish=${should_publish}"
