#!/usr/bin/env bash
# 校验 Release 产物目录中的六平台 zip、descriptor 与全部 .sha256 sidecar，
# 可选生成汇总 checksums.txt。上游 package-release.py 负责生成 zip/descriptor。
set -euo pipefail

usage() {
  cat <<'EOF'
用法: scripts/verify-release-assets.sh <产物目录> <版本号> [--write-checksums]

  产物目录          包含六个平台 zip、omc-free-tier.omc.json 及其 .sha256 文件。
  版本号            上游版本号 X.Y.Z（不含前缀 v）。
  --write-checksums 校验通过后在产物目录写入 checksums.txt（按文件名排序拼接各 sidecar）。
EOF
}

if [[ $# -lt 2 || $# -gt 3 ]]; then
  usage >&2
  exit 2
fi

dist="$1"
version="$2"
write_checksums=0
if [[ $# -eq 3 ]]; then
  if [[ "$3" != "--write-checksums" ]]; then
    usage >&2
    exit 2
  fi
  write_checksums=1
fi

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
expected=(
  "${plugin_id}.omc.json"
  "${plugin_id}.omc.json.sha256"
)
for target in linux/amd64 linux/arm64 darwin/amd64 darwin/arm64 windows/amd64 windows/arm64; do
  goos="${target%/*}"
  goarch="${target#*/}"
  name="${plugin_id}_${version}_${goos}_${goarch}.zip"
  expected+=("${name}" "${name}.sha256")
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

if (( write_checksums == 1 )); then
  sidecars=()
  for file in "${expected[@]}"; do
    case "${file}" in
      *.sha256) sidecars+=("${file}") ;;
    esac
  done
  : > "${dist}/checksums.txt"
  while IFS= read -r name; do
    cat "${dist}/${name}" >> "${dist}/checksums.txt"
  done < <(printf '%s\n' "${sidecars[@]}" | LC_ALL=C sort)
  echo "已生成：${dist}/checksums.txt"
fi

echo "Release 产物校验通过：${#expected[@]} 个文件（版本 ${version}）"
