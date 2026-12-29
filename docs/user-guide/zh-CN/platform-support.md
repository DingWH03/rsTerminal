# 平台支持

本页汇总官方构建平台、分发形式与验证说明。版本支持政策与支持渠道见 [SUPPORT.md](../../../SUPPORT.md)。

| 平台 | 官方支持 | 分发形式 / 运行方式 | 说明 |
|------|----------|---------------------|------|
| Linux x64 桌面 | 是 | AppImage、便携 `.tar.gz`、`.deb`、Arch `.pkg.tar.zst`、RPM | 主要 Linux x64 目标平台 |
| Windows x64 桌面 | 是 | Inno Setup 安装器、便携 `.zip`、单文件便携 `.exe` | 当前未签名；Release CI 对 Windows runner 做运行时冒烟 |
| Android | 是 | 按 ABI 拆分 APK：`arm64-v8a`、`armeabi-v7a`、`x86_64` | 通过 GitHub Releases 侧载；release APK 在 CI 签名；应用私有存储 |
| Web（Linux x64 服务端） | 是 | `rsterm-server` 目录包（`.tar.gz`）与服务端 AppImage | 提供 Flutter Web UI；建议反向代理 HTTPS 部署 |
| macOS / iOS | 否 | 无官方包 | 欢迎社区实验，但不测试/不支持 |
| Linux arm64 等 | 否 | 无官方包 | 打包脚本面向 x64；源码构建可能可用但不受支持 |

## 验证状态

- **自动 CI**：Rust 工作区测试/clippy/doc、Flutter analyze/test、Web 构建、Linux/Windows/Android 构建、Android debug APK 内容校验与资产检查在 Develop/RC/Master CI 运行。
- **Release workflow**：构建签名的 Android release APK 与发布资产，运行 Linux bundle/tarball/AppImage/deb、Windows bundle/便携 zip/安装器、Web 服务端 tarball/AppImage 的运行时冒烟，再校验发布资产与 `SHA256SUMS`。
- **人工/实机验证**：真实 Windows 桌面/IME、Android 实机、BLE/串口硬件、真实远端 SSH/SFTP/ProxyJump 主机尚未被本地自动化完全覆盖；报告平台问题时请附诊断信息与复现步骤。

## 环境要求

- **Rust**：从源码构建使用滚动最新 stable 工具链。
- **Flutter**：构建界面使用 3.50.3 stable（Dart 3.14.x）。
- **Linux 桌面运行环境**：需要 Flutter GTK runner 对应的系统库；`.deb`/RPM 已声明运行依赖。
- **Web 服务端**：Linux x64 服务端二进制与运行时；发布包/AppImage 已内置 Web UI 静态资源（也可用 `--web-dir` 指定）。
- **Android**：设备需匹配 APK ABI；按需请求蓝牙/权限；应用数据按安装隔离。
- **Windows**：x64 Windows；安装器/打包检查覆盖 MSVC 运行库要求；当前无 Authenticode 签名。

## 下载与安全

- 从 [GitHub Releases](https://github.com/DingWH03/rsterm/releases) 下载。**不要使用 v1.3.2 / v1.3.3**（启动回归），请使用 v1.3.4 或更新版本。
- 有 `SHA256SUMS` 时请核对校验值。GPG `.asc` 与 Windows Authenticode 签名仅在维护者配置密钥/证书后提供；详见 [发布流程与签名](../../release-process.md)。
- Android release 使用独立于 1.3.0 之前的签名密钥；从旧版本迁移前请备份应用数据。
