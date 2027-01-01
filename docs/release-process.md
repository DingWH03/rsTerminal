# Release Process and Signing

本文说明 RsTerminal 的发布流程、签名与供应链现状。面向用户的安装/升级说明见 [user-guide/install.md](user-guide/install.md)，面向贡献者的流程见 [../CONTRIBUTING.md](../CONTRIBUTING.md)，安全披露见 [../SECURITY.md](../SECURITY.md)。

## 1. 版本与分支

1. 功能合入 `develop`，经 PR 晋升到 `RC`，再经 PR 合入 `master`。
2. 版本唯一来源是根目录 `VERSION`；发版前运行 `./scripts/set-version.sh <version>` 同步 Cargo/Flutter 版本文件，并更新 `CHANGELOG.md` 当前版本章节。
3. 在已验证的 `master` commit 上创建并推送 `vX.Y.Z` tag。
4. `Release` workflow（`.github/workflows/release.yml`）在 tag 推送后运行：
   - 校验 tag 格式为稳定版 `vX.Y.Z` 且 tag commit 位于 `master` 历史；
   - 校验 tag 与 `VERSION`/CHANGELOG/lockfile/FRB 生成物一致；
   - 执行完整质量门禁（含产物内容/动态库/FRB 检查）；
   - 构建 Linux/Windows/Android/Web 产物；仅 Release 为 `reusable-build` 开启 `run_smoke: true`，对 Linux bundle/tarball/AppImage/deb、Windows bundle/portable zip/installer、Web server tarball/AppImage 执行运行时冒烟（`scripts/smoke-linux-desktop.sh`、`scripts/smoke-web.sh`、`scripts/smoke-windows.ps1`）；develop/RC/master 门禁不重复运行这些产物的运行时冒烟；
   - 校验发布资产集合、版本匹配、动态库与 FRB loader、FRB stem 与 SHA256SUMS；
   - 从 `CHANGELOG.md` 提取当前版本发布说明；若配置了 GPG 私钥则用安全传参签名；
   - 先创建 **draft** GitHub Release；维护者核对资产/说明后手动发布（`gh release edit vX.Y.Z --draft=false`），避免坏包直接公开。
5. `scripts/check-release-assets.sh` 默认要求 `app-*-release.apk` 等 release 资产；debug APK 仅允许在显式设置 `RSTERM_ALLOW_DEBUG_APK=1` 的 CI 冒烟场景出现，不能进入正式 Release。
6. 治理备注：当前 Master/Release Tag ruleset 启用 `required_linear_history`，与仓库现有 merge-commit 晋升/发布历史存在冲突且 ruleset 未配置 required status checks；`Release` workflow 已校验稳定 tag 格式与 tag commit 位于 `master` 历史。规则与流程对齐见 [roadmap.md](roadmap.md) 的 `ISSUE-003`。

> 当前 `master`/`develop`/`RC` CI 的 Android 构建是 **debug 签名**的冒烟 APK（文件名 `app-*-debug.apk`），只用于验证构建与类检查；正式 `Release` 才构建签名 release APK。

## 2. Android 发布签名（已强制）

仓库不再包含任何 release keystore 或公开密码。Gradle 配置（`flutter/android/app/build.gradle.kts`）在检测到 release 构建任务时要求以下之一：

- 环境变量（CI 推荐）：
  - `RSTERM_ANDROID_KEYSTORE`：keystore 文件路径
  - `RSTERM_ANDROID_STORE_PASSWORD`
  - `RSTERM_ANDROID_KEY_ALIAS`
  - `RSTERM_ANDROID_KEY_PASSWORD`
- 或未纳入版本控制的 `flutter/android/signing.properties`（键名 `storeFile`、`storePassword`、`keyAlias`、`keyPassword`；`storeFile` 可为绝对路径或相对 `flutter/android/` 的路径）。

缺少签名配置时，`flutter build apk --release` 会直接失败，不会回退到 debug 签名或公开 keystore；`assemble`、`build` 等聚合任务一旦展开出 release 打包任务也会在 task graph 阶段失败。

> `v1.3.0` 起 Android 发布使用新的独立签名密钥；旧版本签名不沿用，也不再为旧版本提供覆盖升级路径。旧版本用户如需安装 `1.3.x`，请先备份应用内数据并卸载重装（卸载会删除应用私有数据）。

### 2.1 本地生成并保存 keystore（一次性）

请将 keystore 与密码保存在仓库之外的安全位置并做好备份；丢失后无法为现有安装提供同签名更新。

```bash
mkdir -p "$HOME/keystore"
keytool -genkeypair -v \
  -keystore "$HOME/keystore/rsterm-release.jks" \
  -alias rsterm \
  -keyalg RSA -keysize 4096 -validity 10000

# 本地 release 构建：创建未跟踪的 flutter/android/signing.properties
cat > flutter/android/signing.properties <<EOF
storeFile=$HOME/keystore/rsterm-release.jks
storePassword=<你的 store 密码>
keyAlias=rsterm
keyPassword=<你的 key 密码>
EOF
chmod 600 flutter/android/signing.properties
```

### 2.2 配置 GitHub Actions Secrets

在 GitHub 仓库 `Settings → Secrets and variables → Actions` 添加：

| Secret | 内容 |
|--------|------|
| `ANDROID_KEYSTORE_BASE64` | keystore 文件的 Base64（Linux：`base64 -w0 "$HOME/keystore/rsterm-release.jks"`；macOS：`base64 -i ...`；Windows PowerShell：`[Convert]::ToBase64String([IO.File]::ReadAllBytes("..."))`） |
| `ANDROID_KEYSTORE_PASSWORD` | store 密码 |
| `ANDROID_KEY_ALIAS` | 例如 `rsterm` |
| `ANDROID_KEY_PASSWORD` | key 密码 |

`Release` workflow 会把这些值传给 `reusable-build.yml`，将 keystore 解码到 runner 临时目录（权限 600）并以环境变量交给 Gradle；步骤结束随临时目录清理。仓库已有 `Master Protection`/`Release Tag Protection` ruleset，但当前 required status checks、线性历史尚未与流程对齐（见上文治理备注与 `ISSUE-003`）；建议结合规则集调整并考虑为发布配置受保护的 GitHub Environment。

## 3. 其他签名现状

| 项目 | 当前状态 | 说明 |
|------|----------|------|
| Android release APK | 强制签名 | 缺少 Secrets 时 release workflow 失败 |
| Android CI debug APK | debug 签名 | 仅 CI 冒烟/类检查，不发布 |
| GPG (`SHA256SUMS.asc`) | 可选 | 未配置 `GPG_PRIVATE_KEY` 时显式 warning 且写入 step summary，不会生成 `.asc`；待密钥就绪后应改为 release 强制要求 |
| Windows Authenticode | 未签名 | 当前无代码签名证书；安装器与便携版均为 unsigned，后续接入证书/云签名 |
| AppImage 工具链 | 固定版本 + SHA256 | `packaging/linux/build-appimage.sh` 与 `packaging/web/build-linux-server-appimage.sh` 固定 `appimagetool` 1.9.1、`type2-runtime` `20251108` 并校验 SHA256；缓存位于 `${XDG_CACHE_HOME:-$HOME/.cache}/rsterm`，可用 `APPIMAGETOOL`/`APPIMAGE_RUNTIME` 覆盖路径，首次缺失时联网下载，之后可离线复用 |
| Rust 工具链 | 滚动最新 stable | 不固定版本；CI 使用 `dtolnay/rust-toolchain` 的 `stable`，本地 `rustup update stable` |
| 第三方声明 | 已纳入打包 | 根目录 `LICENSE`、`THIRD_PARTY_NOTICES.md` 与许可证文本通过 `scripts/copy-notices.sh` 进入发行包；CI 运行 `scripts/check-third-party-notices.sh` |
| SBOM / artifact attestation | 待办 | 计划在后续批次补充 CycloneDX/SPDX 与 GitHub attestation |

## 4. 发布前检查清单

```bash
./scripts/check-version.sh v1.3.4
python3 scripts/check-docs.py
./scripts/check-third-party-notices.sh
cargo fmt --all -- --check
cargo clippy --workspace --all-targets --all-features -- -D warnings
cargo test --workspace
(cd flutter && flutter --no-version-check analyze && flutter --no-version-check test)
python3 scripts/generate_web_codec.py --check   # 需环境中有 dart 用于格式化比对
./scripts/check-frb-generated.sh
./scripts/extract-changelog.sh "$(cat VERSION)" >/dev/null
```

- 确认 `CHANGELOG.md` 当前版本条目已写入用户可见变更。
- 确认 Android secrets 已配置（否则 release workflow 会失败）。
- 确认发布说明/SHA256SUMS/签名状态与实际情况一致，不把未签名产物描述为已签名。
- 发布后检查 GitHub Release 资产是否齐全，并在需要时更新 [user-guide/install.md](user-guide/install.md) 中的版本说明。
- 若发现坏版本：先在对应 GitHub Release 顶部加入中英文“请勿下载”警告，检查是否需要调整 Latest/README/安装排障入口，修复版本发布后再恢复固定版本链接；不要把坏包继续作为当前推荐版本。
