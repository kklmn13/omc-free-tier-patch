#!/usr/bin/env bash
# check-patches.sh 回归测试：验证 --source 模式下 feature/test、main、tag、SHA 与非法 ref。
# 临时仓库与日志保存在本仓 .runtime/validation/ 下，便于保留证据。
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "${script_dir}/.." && pwd)"
validation_dir="${repo_root}/.runtime/validation"
mkdir -p "${validation_dir}"
work_dir="$(mktemp -d "${validation_dir}/check-patches-regression.XXXXXX")"

source_dir="${work_dir}/source"
patch_dir="${work_dir}/patches"
mkdir -p "${source_dir}" "${patch_dir}"

git -C "${source_dir}" init -q -b main
git -C "${source_dir}" config user.email "test@example.com"
git -C "${source_dir}" config user.name "test"
printf 'base\n' > "${source_dir}/README.md"
git -C "${source_dir}" add README.md
git -C "${source_dir}" commit -qm "base"
main_sha="$(git -C "${source_dir}" rev-parse HEAD)"
git -C "${source_dir}" tag -a v0.19.0 -m "test tag"

git -C "${source_dir}" checkout -q -b feature/test
printf 'feature\n' > "${source_dir}/feature.txt"
git -C "${source_dir}" add feature.txt
git -C "${source_dir}" commit -qm "feature"
feature_sha="$(git -C "${source_dir}" rev-parse HEAD)"
git -C "${source_dir}" checkout -q main

cat > "${patch_dir}/0001-test.patch" <<'EOF'
diff --git a/hello.txt b/hello.txt
new file mode 100644
--- /dev/null
+++ b/hello.txt
@@ -0,0 +1,2 @@
+hello
+world
EOF

run_case() {
  local name="$1"
  local ref="$2"
  local expect="$3"
  local want_sha="${4:-}"
  local log="${work_dir}/${name}.log"
  local rc=0
  set +e
  bash "${script_dir}/check-patches.sh" \
    --source "${source_dir}" \
    --patches "${patch_dir}" \
    --ref "${ref}" >"${log}" 2>&1
  rc=$?
  set -e
  echo "${name}: ref=${ref} exit=${rc} expect=${expect}"
  if [[ "${expect}" == "ok" ]]; then
    if [[ ${rc} -ne 0 ]]; then
      cat "${log}" >&2
      exit 1
    fi
    grep -q '全部补丁应用成功' "${log}" || { cat "${log}" >&2; exit 1; }
    if [[ -n "${want_sha}" ]] && ! grep -q "@ ${want_sha}" "${log}"; then
      cat "${log}" >&2
      exit 1
    fi
  else
    if [[ ${rc} -eq 0 ]]; then
      cat "${log}" >&2
      exit 1
    fi
    grep -q '无法在本地上游副本中解析 ref' "${log}" || { cat "${log}" >&2; exit 1; }
  fi
}

run_case feature-test "feature/test" ok "${feature_sha}"
run_case main "main" ok "${main_sha}"
run_case tag "v0.19.0" ok "${main_sha}"
run_case sha "${main_sha}" ok "${main_sha}"
run_case invalid "no-such-ref" fail

echo "check-patches 回归测试通过；证据目录：${work_dir}"
