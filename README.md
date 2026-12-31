# omc-free-tier-patch

本仓库是 [`leoTang1019/omc-free-tier`](https://github.com/leoTang1019/omc-free-tier) 的标准 `git apply` 补丁仓：以 `UPSTREAM` 记录的上游基线为参照，在 `patches/` 中维护补丁，并通过 GitHub Actions 自动构建、校验和发布六个平台的插件产物。

> 仓库内路径均为相对路径；工作流需在 GitHub Actions（Ubuntu 24.04 runner）上实际运行验证，本仓库不声明工作流已在本机执行。

## 目录结构

| 路径 | 说明 |
| --- | --- |
| `UPSTREAM` | 上游基线元数据：`repo=`、`tag=`、`commit=` |
| `patches/` | 按文件名顺序应用的 `*.patch`（`git apply` 格式） |
| `scripts/apply-patches.sh` | 将补丁应用到指定上游目录 |
| `scripts/check-patches.sh` | 在 `.runtime/` 下的干净上游副本中验证补丁 |
| `scripts/test-check-patches.sh` | `check-patches.sh` 的 ref 解析回归测试 |
| `scripts/test-release-scripts.sh` | `resolve-upstream.sh` 与 `verify-release-assets.sh` 回归测试 |
| `scripts/resolve-upstream.sh` | 解析上游目标、Release tag，判断是否构建/发布 |
| `scripts/verify-release-assets.sh` | 校验 Release 产物文件集合、校验和并生成 `checksums.txt` |
| `.github/workflows/sync-and-build.yml` | 定时/推送/手动构建、测试、打包与发布工作流 |
| `.runtime/` | 本地与 CI 运行期产物目录（已忽略） |
| `dist/` | Release 校验阶段临时目录（已忽略） |

`UPSTREAM` 当前内容：

```text
repo=leoTang1019/omc-free-tier
tag=v0.19.0
commit=04cbd65fe5e7c374abce79900c1303553bad0a9c
```

## 本地使用

### 应用补丁

```bash
scripts/apply-patches.sh <目标上游目录> [补丁目录]
```

- 目标必须是已检出的 git 工作区；补丁目录默认为本仓库 `patches/`，按文件名 C 字典序处理 `*.patch`。
- 脚本会先把目标的当前工作树（不含 `.git`）复制到本仓库 `.runtime/` 下的外部临时副本，按顺序对全部补丁执行 `git apply --check` 与 `git apply`，从而支持多补丁之间的先后依赖；只有全部预检通过后才会修改目标。
- 目标应用过程中若出现异常失败，会按逆序回滚已应用的补丁，避免把部分应用误报为成功。

### 在干净副本中验证补丁

```bash
scripts/check-patches.sh
scripts/check-patches.sh --source ../omc-free-tier
scripts/check-patches.sh --ref v0.19.0
scripts/check-patches.sh --source ../omc-free-tier --ref feature/test --patches patches
scripts/test-check-patches.sh
```

- 默认按 `UPSTREAM` 的 `commit` 从上游克隆干净副本到 `.runtime/` 后调用 `scripts/apply-patches.sh`。
- `--source` 可改用本地上游仓库（离线场景）；`--ref` 可指定上游 tag/branch/commit，脚本会统一解析为明确 commit（本地分支、克隆后的 `origin/*` 远程分支、tag、SHA 均可）；`--patches` 可指定补丁目录；`--keep` 成功后保留临时副本。
- `scripts/test-check-patches.sh` 在 `.runtime/validation/` 下构造模拟上游仓库，实跑 `feature/test`、`main`、tag、SHA 与非法 ref 反例。
- `scripts/test-release-scripts.sh` 在 `.runtime/validation/` 下用 mock `gh` 验证 `main#12` 的 URL path encoding 与发布决策，并验证产物校验正例及错 sidecar/损坏包拒绝。

## 补丁范围与宿主兼容性

本补丁仅覆盖以下运行时行为及其回归测试，不扩大 provider、登录方式或业务接口范围：

- WorkBuddy 的 `checkin`、`tasks`、`growth` 与后台 `renewToken` 请求经 `host.http.do` 转发，携带精确的顶层 `auth_id`/`auth_index`，使宿主绑定正确凭据，不能退化为任意账号或轮询选取。
- 有效 CPA `proxy` 绑定优先于静态 `proxy_url`，两者共存时忽略静态地址并强制走宿主代理池；仅无有效绑定且显式配置合法 `proxy_url` 时保留原静态代理兼容。非法非字符串、非 null 的 `proxy` 返回 `400 invalid_proxy_metadata`，宿主 `503`/`403` 或 RPC 失败均不得回退直连。
- WorkBuddy、MiniMax Code、SenseNova、ModelScope、OpenCode Go 五个 provider 的控制台模型自检走 `host.http.do`/`host.http.do_stream`，携带所选凭据的精确选择器；OpenCode Zen 与 AI Studio 的专用执行路径保留，不用通用自检路径替换。
- OpenCode Go 的 OAuth `auth.refresh` 仅在有效 CPA `proxy` 绑定时使用宿主回调；无绑定、StartLogin 与 PollLogin 均保持上游专用传输。已有前台凭据上下文继续由宿主绑定，不额外填写选择器。
- 管理接口沿用上游 HTTP 200 业务信封：自动化依据 `failed` 和单项错误判断结果，自检依据业务 `status` 与 `failure_kind` 判断。代理池不可用不应被识别为 `model_unavailable`。

宿主必须使用 CPA `01977886c`（包含 `2882a8c9e`）或后续兼容 S5 的版本，并支持 `host.http.do`/`host.http.do_stream` 请求中顶层 `auth_id`/`auth_index` 的精确选择语义；仅满足泛称“CPA v8”不足以保证兼容。

版本标识需区分：`UPSTREAM` 的 `tag=v0.19.0` 是 Git tag；该 tag 的 descriptor `plugin_version` 与构建 `VERSION` 均为 **`0.19.0`**，不得传入 `VERSION=v0.19.0`。补丁仓库 Release tag 则另带 `-patch.<commit>` 后缀，不改变插件内嵌版本。

## 本地生成与验证标准补丁

以下是供维护者执行的步骤，不代表本机或 GitHub Actions 已完成这些验证。所有编辑、工具链缓存与构建产物均放在本仓 `.runtime/` 下的副本中，原始 `../omc-free-tier` 只用于克隆，不在原仓构建或提交。

### 从干净基线生成补丁（包含新测试）

在补丁仓根目录执行，目标目录需尚不存在：

```bash
BASE=04cbd65fe5e7c374abce79900c1303553bad0a9c
mkdir -p .runtime
git clone --no-hardlinks ../omc-free-tier .runtime/upstream-edit
git -C .runtime/upstream-edit checkout --detach "$BASE"
test -z "$(git -C .runtime/upstream-edit status --porcelain)"
```

仅在 `.runtime/upstream-edit/` 中实现上述补丁与新增回归测试；不得修改 `go/go.mod`、`go/go.sum`，不得把 `build/` 产物纳入补丁。然后使用**临时索引**生成标准 `git diff`，不要对真实索引执行 `git add`，也无需 `git commit`：

```bash
(
  set -euo pipefail
  BASE=04cbd65fe5e7c374abce79900c1303553bad0a9c
  test "$(git -C .runtime/upstream-edit rev-parse HEAD)" = "$BASE"
  git -C .runtime/upstream-edit diff --exit-code "$BASE" -- go/go.mod go/go.sum
  index_name="patch-index.$$"
  trap 'rm -f ".runtime/${index_name}"' EXIT
  # GIT_INDEX_FILE 相对于 git -C 指定的工作目录，指向副本外的临时索引。
  GIT_INDEX_FILE="../${index_name}" git -C .runtime/upstream-edit read-tree "$BASE"
  GIT_INDEX_FILE="../${index_name}" git -C .runtime/upstream-edit add -A -- \
    go ':!go/go.mod' ':!go/go.sum'
  GIT_INDEX_FILE="../${index_name}" git -C .runtime/upstream-edit diff --cached --check "$BASE"
  mkdir -p patches
  GIT_INDEX_FILE="../${index_name}" git -C .runtime/upstream-edit diff --cached --binary "$BASE" \
    > patches/0001-proxy-pool-host-routing.patch
  test -s patches/0001-proxy-pool-host-routing.patch
)
```

临时索引显式收集 `go/` 中的业务代码和测试（包括未跟踪的新测试）；依赖清单已排除且事前检查未改动，`build/` 等目录不在收集范围。检查生成的补丁只包含本任务变更后再验证；上述操作不会暂存到副本的真实索引，也不会在任何仓库创建提交。

### 干净应用、离线测试与真实 `.so` smoke

```bash
BASE=04cbd65fe5e7c374abce79900c1303553bad0a9c
scripts/check-patches.sh --source ../omc-free-tier --ref "$BASE"
git clone --no-hardlinks ../omc-free-tier .runtime/upstream-test
git -C .runtime/upstream-test checkout --detach "$BASE"
scripts/apply-patches.sh .runtime/upstream-test
```

以下命令用于 Linux 原生验证；需事先具备上游要求的 Go、Python 3、`make` 与 Zig。工具链下载也可按 CI 测试章节使用上游 `install-zig.sh`，将下载目录和安装目录设在 `.runtime/` 下。依赖获取与离线验证分开，禁止在 `../omc-free-tier` 中执行：

```bash
(
  set -euo pipefail
  cd .runtime/upstream-test
  VERSION=0.19.0
  test "$(python3 .github/scripts/release_metadata.py --version "$VERSION")" = "$VERSION"
  # 获取阶段允许联网；静态依赖与编译器包装器在此副本 build/ 下生成。
  make aistudio-deps aistudio-toolchain
  (cd go && go mod download)
  # 验证阶段禁用 Go 模块网络访问：Go/Python 测试、vet、真实共享库构建与打包。
  GOPROXY=off GOSUMDB=off make test vet package VERSION="$VERSION"
  python3 .github/scripts/smoke-native.py \
    --library build/omc-free-tier.so --version "$VERSION"
  GOPROXY=off GOSUMDB=off bash .github/scripts/test-default-build.sh
)
```

`smoke-native.py` 加载实际构建的 `.so` 检查原生 ABI、版本与被动资源；它不能由单纯静态检查或 mock 测试替代。只有实际运行并保留命令退出码后，才能报告对应本地验证结果；GitHub Actions 是否通过仍以该次工作流运行记录为准。

## CI 工作流

工作流文件为 `.github/workflows/sync-and-build.yml`，权限为 `contents: write`。

### 触发方式

- **定时**：每天 `02:00 UTC`（cron `0 2 * * *`），查询 `leoTang1019/omc-free-tier` 的最新 Release。
- **推送**：`main` 分支上 `patches/**`、`scripts/**`、`.github/workflows/sync-and-build.yml` 变更时触发构建与测试，不发布 Release。
- **手动** `workflow_dispatch`：
  - `upstream_ref`：上游 tag/branch/commit；留空时使用上游最新 Release。
  - `force_build`（默认 `false`）：同 tag Release 已存在时仍强制重建；只重建并上传工作流产物，不覆盖已有 Release。
  - `publish_release`（默认 `true`）：手动触发时，是否在全部通过后发布 Release。

### 解析与安全跳过（resolve-upstream）

`scripts/resolve-upstream.sh` 读取 `UPSTREAM` 的 `repo`，解析上游 commit 与 `go/assets/omc.json` 中的 `plugin_version`，并生成：

- Release tag：`v<上游版本>-patch.<补丁仓库 HEAD 前 12 位>`；
- 若当前仓库已存在该 tag 的 Release：非 `force_build` 时安全跳过构建与发布（定时任务幂等）；`force_build=true` 时仅重建产物、不发布；
- `should_publish` 仅在定时任务或手动 `publish_release=true` 且无同名 Release 时为真；`push` 触发只构建与测试。

### 测试（Ubuntu 24.04）

测试任务依次执行：

1. 按解析出的 commit 拉取上游并调用 `scripts/apply-patches.sh` 应用补丁；
2. 配置 Go（版本取自上游 `go/go.mod`），校验 Release 身份与上游版本一致；
3. 从上游 `Makefile` 动态解析 `AISTUDIO_SM_VERSION` 与 `AISTUDIO_WEBP_VERSION`（不在工作流中硬编码）；
4. 安装 Zig 工具链（上游 `.github/scripts/install-zig.sh`）、下载对应静态依赖并配置 Zig C/C++ 包装器；
5. `go mod download`；
6. 运行 `python3 -m unittest discover -s .github/scripts -p 'test_*.py'`；
7. 离线运行 `go test ./...`、`go test -ldflags "-X main.pluginVersion=${VERSION}" ./...`、`go vet ./...`；
8. 运行上游 `.github/scripts/test-default-build.sh`（默认构建、VERSION/ldflags/原生 ABI 漂移回归）。

### 构建（6 平台）

矩阵完整复刻上游六个目标：`linux/darwin/windows × amd64/arm64`（`linux/arm64` 使用 `ubuntu-24.04-arm`，其余使用 `ubuntu-24.04`）：

- 按平台下载静态依赖：Linux/Darwin 使用 Zig 目标，Windows 使用 LLVM-MinGW，Darwin 生成 TBD 桩；
- 以 `CGO_ENABLED=1 go build -trimpath -buildmode=c-shared` 构建共享库并校验元数据；
- 原生格式/ABI 检查：Linux 运行上游 `smoke-native.py`；Darwin 校验 Mach-O 头、加载库白名单、`_cliproxy_plugin_init` 导出、headerpad 与 arm64 代码签名；Windows 校验 PE32+ DLL 头与目标架构；
- 使用上游 `.github/scripts/package-release.py` 生成每平台 `zip`、`.sha256`、`omc-free-tier.omc.json` 与 `.sha256`，并上传工作流 artifacts（公共声明仅由 `linux/amd64` 上传）。

### 发布（release）

发布任务仅在定时触发，或手动 `publish_release=true`，且 `resolve-upstream`/`test`/`build` 全部成功时运行：

1. 重新拉取上游并应用补丁，以校验产物内嵌元数据；
2. 使用上游 `.github/scripts/release_metadata.py --version ... --distribution dist` 校验六个平台 zip、descriptor 字节一致性与 Go 构建信息；
3. 调用 `scripts/verify-release-assets.sh` 校验文件集合与全部 `.sha256`，并生成 `checksums.txt`；
4. 再次确认同名 Release 不存在后执行 `gh release create`，Release 说明包含上游 tag、上游 commit 与补丁仓库 commit；
5. 校验已发布 Release 非草稿且资产数量完整。

发布资产共 15 个：六个平台 zip（6）、对应 `.sha256`（6）、`omc-free-tier.omc.json` 与 `.sha256`（2）、`checksums.txt`（1）。
当发布 tag 去掉 `v` 前缀后的版本与上游版本不同时，额外附带 CPA `github-release` 标准命名的六平台 zip 与 `.sha256`（合计 27 个资产），同时兼容 CPA `github-release` 与 Oh-My-CPA。

### 归档格式与产物矩阵

| 平台 | 归档 | 校验文件 | descriptor |
| --- | --- | --- | --- |
| `linux/amd64` | `omc-free-tier_<version>_linux_amd64.zip` | `.sha256` | `omc-free-tier.omc.json` + `.sha256` |
| `linux/arm64` | `omc-free-tier_<version>_linux_arm64.zip` | `.sha256` | 同上（公共声明仅由 `linux/amd64` 上传） |
| `darwin/amd64` | `omc-free-tier_<version>_darwin_amd64.zip` | `.sha256` | 同上 |
| `darwin/arm64` | `omc-free-tier_<version>_darwin_arm64.zip` | `.sha256` | 同上 |
| `windows/amd64` | `omc-free-tier_<version>_windows_amd64.zip` | `.sha256` | 同上 |
| `windows/arm64` | `omc-free-tier_<version>_windows_arm64.zip` | `.sha256` | 同上 |

归档格式说明：上游 `v0.19.0` 的 `.github/scripts/package-release.py` 仅实现 `zip` 打包，且 `.github/scripts/release_metadata.py --distribution` 固定按六个 `.zip` 名称与 `.sha256` sidecar 集合校验；为完整复刻上游发布契约，本工作流对六个平台统一发布 `zip` 与 `.sha256`，不额外生成 Linux/Darwin `tar.gz`（`tar.gz` 仅用于下载 Zig 与静态依赖）。若上游后续在 `package-release.py` 中真实支持 `tar.gz`，再同步调整归档矩阵。

## 边界与约束

- 本仓库不新增运行时依赖，不使用 `apt` 安装系统包；依赖 GitHub 托管 runner 自带的 `git`、`gh`、`python3`、`make`、`go`（由 `setup-go` 提供）与 `curl`/`tar`。
- 补丁内容由 `patches/*.patch` 决定；工作流要求补丁仓库工作区干净，`patch_commit` 取当前 `HEAD`。
- 上游发布新版本后，若现有补丁无法应用或测试失败，工作流会失败且不会发布 Release；此时需更新补丁并同步 `UPSTREAM`。
- 已发布的 Release 不会被覆盖；需要新发布时请更新补丁提交（改变 Release tag 后缀）。
