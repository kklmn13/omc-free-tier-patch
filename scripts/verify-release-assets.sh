#!/usr/bin/env bash
# 校验 Release 产物目录中的六平台 zip、descriptor 与全部 .sha256 sidecar，
# 可选按 CPA 发布版本生成兼容命名包，并生成汇总 checksums.txt。
# 上游 package-release.py 负责生成 zip/descriptor。
set -euo pipefail

usage() {
  cat <<'EOF'
用法: scripts/verify-release-assets.sh <产物目录> <版本号> [--write-checksums] [--release-version <版本号>]

  产物目录                  包含六个平台 zip、omc-free-tier.omc.json 及其 .sha256 文件。
  版本号                    上游版本号 X.Y.Z（不含前缀 v）。
  --release-version <版本>  CPA 发布版本号（不含前缀 v）；与上游版本不同时复制六平台 zip 并生成对应 .sha256。
  --write-checksums         校验通过后在产物目录写入 checksums.txt（按文件名排序拼接各 sidecar），并用 sha256sum -c 验证。
EOF
}

if [[ $# -lt 2 ]]; then
  usage >&2
  exit 2
fi

dist="$1"
version="$2"
shift 2
write_checksums=0
release_version_set=0
release_version=""
# 选项允许任意顺序，未知参数或缺少取值时按用法错误退出
while [[ $# -gt 0 ]]; do
  case "$1" in
    --write-checksums)
      write_checksums=1
      shift
      ;;
    --release-version)
      # 显式空串或以 -- 开头的值视为缺少取值，避免与未传选项混淆
      if [[ $# -lt 2 || -z "$2" || "$2" == --* ]]; then
        usage >&2
        exit 2
      fi
      release_version_set=1
      release_version="$2"
      shift 2
      ;;
    *)
      usage >&2
      exit 2
      ;;
  esac
done

if [[ ! -d "${dist}" ]]; then
  echo "错误：产物目录不存在：${dist}" >&2
  exit 1
fi
dist="$(cd "${dist}" && pwd)"
if [[ ! "${version}" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
  echo "错误：版本号非法：${version}" >&2
  exit 1
fi

plugin_id="omc-free-tier"
platforms=()
expected=(
  "${plugin_id}.omc.json"
  "${plugin_id}.omc.json.sha256"
)
for target in linux/amd64 linux/arm64 darwin/amd64 darwin/arm64 windows/amd64 windows/arm64; do
  goos="${target%/*}"
  goarch="${target#*/}"
  name="${plugin_id}_${version}_${goos}_${goarch}.zip"
  expected+=("${name}" "${name}.sha256")
  platforms+=("${goos}/${goarch}")
done

actual="$(find "${dist}" -mindepth 1 -maxdepth 1 -type f ! -name 'checksums.txt' -printf '%f\n' | LC_ALL=C sort)"
want="$(printf '%s\n' "${expected[@]}" | LC_ALL=C sort)"
if [[ "${actual}" != "${want}" ]]; then
  echo "错误：产物文件集合不符合预期" >&2
  diff <(printf '%s\n' "${want}") <(printf '%s\n' "${actual}") >&2 || true
  exit 1
fi

for file in "${expected[@]}"; do
  if [[ ! -s "${dist}/${file}" ]]; then
    echo "错误：产物缺失或为空：${file}" >&2
    exit 1
  fi
done

for file in "${expected[@]}"; do
  case "${file}" in
    *.sha256) continue ;;
  esac
  sidecar="${file}.sha256"
  digest="$(sha256sum "${dist}/${file}")"
  digest="${digest%% *}"
  if ! cmp -s <(printf '%s  %s\n' "${digest}" "${file}") "${dist}/${sidecar}"; then
    echo "错误：sidecar 与预期文件名或真实哈希不一致：${sidecar}" >&2
    exit 1
  fi
done

# CPA github-release 兼容命名：仅在发布版本与上游版本不同时复制并生成 sidecar
release_names=()
if [[ "${release_version_set}" -eq 1 && "${release_version}" != "${version}" ]]; then
  if [[ ! "${release_version}" =~ ^[0-9][0-9A-Za-z.+-]*$ ]]; then
    echo "错误：release 版本号非法（需以数字开头且不含前缀 v）：${release_version}" >&2
    exit 1
  fi
  for target in "${platforms[@]}"; do
    goos="${target%/*}"
    goarch="${target#*/}"
    src="${plugin_id}_${version}_${goos}_${goarch}.zip"
    dst="${plugin_id}_${release_version}_${goos}_${goarch}.zip"
    cp "${dist}/${src}" "${dist}/${dst}"
    digest="$(sha256sum "${dist}/${dst}")"
    digest="${digest%% *}"
    printf '%s  %s\n' "${digest}" "${dst}" > "${dist}/${dst}.sha256"
    release_names+=("${dst}" "${dst}.sha256")
  done
fi

if (( write_checksums == 1 )); then
  sidecars=()
  for file in "${expected[@]}" "${release_names[@]}"; do
    case "${file}" in
      *.sha256) sidecars+=("${file}") ;;
    esac
  done
  : > "${dist}/checksums.txt"
  while IFS= read -r name; do
    cat "${dist}/${name}" >> "${dist}/checksums.txt"
  done < <(printf '%s\n' "${sidecars[@]}" | LC_ALL=C sort)
  # 汇总后立即用 sha256sum -c 验证全部 sidecar 指向的产物哈希
  if ! (cd "${dist}" && sha256sum -c checksums.txt >/dev/null); then
    echo "错误：checksums.txt 校验失败" >&2
    exit 1
  fi
  echo "已生成：${dist}/checksums.txt"
fi

if [[ "${release_version_set}" -eq 1 && "${release_version}" != "${version}" ]]; then
  echo "Release 产物校验通过：原 ${#expected[@]} 个文件 + CPA 命名 ${#release_names[@]} 个文件（上游版本 ${version}，发布版本 ${release_version}）"
else
  echo "Release 产物校验通过：${#expected[@]} 个文件（版本 ${version}）"
fi
