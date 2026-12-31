#!/usr/bin/env bash
# release 脚本回归测试：
# 1. verify-release-assets.sh 正例、损坏包与错 sidecar 拒绝，checksums.txt 不重复不遗漏；
# 2. resolve-upstream.sh 用 mock gh 验证 main#12 的 URL path encoding 与发布决策。
# 证据保存在本仓 .runtime/validation/ 下。
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "${script_dir}/.." && pwd)"
validation_dir="${repo_root}/.runtime/validation"
mkdir -p "${validation_dir}"
work_dir="$(mktemp -d "${validation_dir}/release-scripts-regression.XXXXXX")"

version="0.19.0"
plugin_id="omc-free-tier"
expected_names=(
  "${plugin_id}.omc.json"
  "${plugin_id}_${version}_linux_amd64.zip"
  "${plugin_id}_${version}_linux_arm64.zip"
  "${plugin_id}_${version}_darwin_amd64.zip"
  "${plugin_id}_${version}_darwin_arm64.zip"
  "${plugin_id}_${version}_windows_amd64.zip"
  "${plugin_id}_${version}_windows_arm64.zip"
)

make_dist() {
  local dist="$1"
  mkdir -p "${dist}"
  local name digest
  for name in "${expected_names[@]}"; do
    printf 'payload:%s\n' "${name}" > "${dist}/${name}"
    digest="$(sha256sum "${dist}/${name}")"
    digest="${digest%% *}"
    printf '%s  %s\n' "${digest}" "${name}" > "${dist}/${name}.sha256"
  done
}

# 正例：校验通过并生成完整 checksums.txt（7 行、无重复、无遗漏）
dist_ok="${work_dir}/dist-ok"
make_dist "${dist_ok}"
bash "${script_dir}/verify-release-assets.sh" "${dist_ok}" "${version}" --write-checksums \
  > "${work_dir}/verify-ok.log" 2>&1
echo "verify-ok: exit=0"
[[ "$(wc -l < "${dist_ok}/checksums.txt")" -eq 7 ]]
while IFS= read -r name; do
  cat "${dist_ok}/${name}"
done < <(printf '%s.sha256\n' "${expected_names[@]}" | LC_ALL=C sort) \
  > "${work_dir}/checksums.expected"
cmp -s "${dist_ok}/checksums.txt" "${work_dir}/checksums.expected"

# 反例：arm64 sidecar 覆盖 amd64 sidecar（即使哈希与 arm64 包一致也必须拒绝）
dist_swap="${work_dir}/dist-swap"
make_dist "${dist_swap}"
cp "${dist_swap}/${plugin_id}_${version}_linux_arm64.zip.sha256" \
  "${dist_swap}/${plugin_id}_${version}_linux_amd64.zip.sha256"
swap_rc=0
set +e
bash "${script_dir}/verify-release-assets.sh" "${dist_swap}" "${version}" --write-checksums \
  > "${work_dir}/verify-swap.log" 2>&1
swap_rc=$?
set -e
echo "verify-wrong-sidecar: exit=${swap_rc} expect=nonzero"
[[ ${swap_rc} -ne 0 ]]
grep -q 'sidecar 与预期文件名或真实哈希不一致' "${work_dir}/verify-swap.log"
[[ ! -e "${dist_swap}/checksums.txt" ]]

# 反例：损坏 amd64 包而保留旧 sidecar
dist_tamper="${work_dir}/dist-tamper"
make_dist "${dist_tamper}"
printf 'tampered\n' > "${dist_tamper}/${plugin_id}_${version}_linux_amd64.zip"
tamper_rc=0
set +e
bash "${script_dir}/verify-release-assets.sh" "${dist_tamper}" "${version}" --write-checksums \
  > "${work_dir}/verify-tamper.log" 2>&1
tamper_rc=$?
set -e
echo "verify-tampered-archive: exit=${tamper_rc} expect=nonzero"
[[ ${tamper_rc} -ne 0 ]]
grep -q 'sidecar 与预期文件名或真实哈希不一致' "${work_dir}/verify-tamper.log"
[[ ! -e "${dist_tamper}/checksums.txt" ]]

# resolve-upstream.sh：mock gh 与干净的模拟补丁仓
mock_bin="${work_dir}/bin"
mkdir -p "${mock_bin}"
cat > "${mock_bin}/gh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "${GH_LOG:?}"
case "$*" in
  *"/releases/latest"*) echo "v0.19.0" ;;
  *"/commits/"*) echo "04cbd65fe5e7c374abce79900c1303553bad0a9c" ;;
  *"/contents/go/assets/omc.json?ref="*) echo '{"plugin_version":"0.19.0"}' ;;
  *"/releases/tags/"*)
    if [[ "${MOCK_RELEASE_HTTP:-404}" == "200" ]]; then
      exit 0
    fi
    echo "gh: Not Found (HTTP 404)" >&2
    exit 1
    ;;
  *) echo "mock gh: unexpected args: $*" >&2; exit 64 ;;
esac
EOF
chmod +x "${mock_bin}/gh"

mock_repo="${work_dir}/mock-patch"
mkdir -p "${mock_repo}/scripts"
cp "${repo_root}/UPSTREAM" "${mock_repo}/UPSTREAM"
cp "${script_dir}/resolve-upstream.sh" "${mock_repo}/scripts/resolve-upstream.sh"
git -C "${mock_repo}" init -q -b main
git -C "${mock_repo}" config user.email "test@example.com"
git -C "${mock_repo}" config user.name "test"
git -C "${mock_repo}" add .
git -C "${mock_repo}" commit -qm "mock patch repo"
patch_commit="$(git -C "${mock_repo}" rev-parse HEAD)"
patch_short="${patch_commit:0:12}"

# 手动 upstream_ref=main#12：必须编码为单一 path segment main%2312，且发布决策不变
gh_log="${work_dir}/gh-main-hash.log"
out="${work_dir}/output-main-hash.env"
PATH="${mock_bin}:${PATH}" GH_LOG="${gh_log}" EVENT_NAME=workflow_dispatch \
  REPOSITORY=review/patch UPSTREAM_REF='main#12' FORCE_BUILD=false \
  PUBLISH_RELEASE=true GITHUB_OUTPUT="${out}" MOCK_RELEASE_HTTP=404 \
  bash "${mock_repo}/scripts/resolve-upstream.sh" > "${work_dir}/resolve-main-hash.log" 2>&1
echo "resolve-main#12: exit=0"
grep -q '^should_build=true$' "${out}"
grep -q '^should_publish=true$' "${out}"
grep -q '^upstream_ref=main#12$' "${out}"
grep -q '^upstream_tag=v0.19.0$' "${out}"
grep -q "^release_tag=v0.19.0-patch.${patch_short}$" "${out}"
grep -qF 'repos/leoTang1019/omc-free-tier/commits/main%2312 --jq .sha' "${gh_log}"
if grep -qF 'commits/main#12' "${gh_log}"; then
  echo "错误：main#12 未经 URL 编码" >&2
  exit 1
fi

# 手动 publish_release=false：无已有 Release 时仍构建但不发布
gh_log2="${work_dir}/gh-no-publish.log"
out2="${work_dir}/output-no-publish.env"
PATH="${mock_bin}:${PATH}" GH_LOG="${gh_log2}" EVENT_NAME=workflow_dispatch \
  REPOSITORY=review/patch UPSTREAM_REF='main#12' FORCE_BUILD=false \
  PUBLISH_RELEASE=false GITHUB_OUTPUT="${out2}" MOCK_RELEASE_HTTP=404 \
  bash "${mock_repo}/scripts/resolve-upstream.sh" > "${work_dir}/resolve-no-publish.log" 2>&1
echo "resolve-publish-false: exit=0"
grep -q '^should_build=true$' "${out2}"
grep -q '^should_publish=false$' "${out2}"

# 定时任务且同 tag Release 已存在：安全跳过构建与发布
gh_log3="${work_dir}/gh-schedule-existing.log"
out3="${work_dir}/output-schedule-existing.env"
PATH="${mock_bin}:${PATH}" GH_LOG="${gh_log3}" EVENT_NAME=schedule \
  REPOSITORY=review/patch UPSTREAM_REF='' FORCE_BUILD=false \
  PUBLISH_RELEASE='' GITHUB_OUTPUT="${out3}" MOCK_RELEASE_HTTP=200 \
  bash "${mock_repo}/scripts/resolve-upstream.sh" > "${work_dir}/resolve-schedule-existing.log" 2>&1
echo "resolve-schedule-existing: exit=0"
grep -q '^should_build=false$' "${out3}"
grep -q '^should_publish=false$' "${out3}"
grep -qF 'repos/leoTang1019/omc-free-tier/commits/v0.19.0 --jq .sha' "${gh_log3}"

echo "release 脚本回归测试通过；证据目录：${work_dir}"
