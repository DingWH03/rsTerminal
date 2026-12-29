# RsTerminal

[![Master CI](https://github.com/DingWH03/rsterm/actions/workflows/master-ci.yml/badge.svg?branch=master)](https://github.com/DingWH03/rsterm/actions/workflows/master-ci.yml)
[![Release](https://img.shields.io/github/v/release/DingWH03/rsterm)](https://github.com/DingWH03/rsterm/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Platforms](https://img.shields.io/badge/platforms-Linux%20x64%20%7C%20Windows%20x64%20%7C%20Android%20%7C%20Web-lightgrey)](#平台支持)

[English](README.md) · **简体中文**

RsTerminal 是快速、本地优先的多协议终端模拟器与双栏文件管理器，采用 Rust
内核（本地 PTY、SSH/SFTP、串口、BLE、SQLite 持久化）与紧凑的 Material 3
Flutter 界面，覆盖桌面、Android 与浏览器。

![RsTerminal 首页](docs/images/home.png)

## 功能亮点

- **终端**：本地 PTY、SSH、串口、BLE UART；多会话与任务切换器；IME/键盘输入、滚动缓冲搜索、256/真彩色主题、可配置终端 Profile。
- **SSH 与网络**：基于 `known_hosts` 的主机密钥校验与 SHA256 指纹确认、SSH agent/密钥、`~/.ssh/config` 导入、多级 ProxyJump、本地/远程/SOCKS5 端口转发（`-L/-R/-D`）。
- **文件与传输**：本地/SFTP 双栏文件管理器、拖放、权限/所有者修改、冲突策略、后台传输队列与断点续传（`.rsterm-part`，最多 4 路并发）。
- **内置编辑器**：200 MiB 分页编辑器、大文件虚拟视图、自动换行、全页搜索、语法高亮、外部变更提示，桌面端支持独立编辑器窗口/进程。
- **监视**：侧边栏与终端状态栏显示本地/SSH 会话的 CPU、内存、网络速率、运行时间与磁盘，并带滚动历史曲线。
- **Web 服务**：无界面 `rsterm-server` 提供同一套 Flutter 界面，支持 token/Cookie 认证、Host/Origin 校验、长轮询、ETag/Range 静态资源与部署文档。
- **隐私默认**：无账号、遥测、分析或广告；**首次启动询问是否启用更新检查**，默认不联网；测试不访问外部主机。首次拉取依赖或打包 AppImage 时会下载依赖/固定版本工具，之后可复用缓存离线构建。

| 终端 | 文件管理器 |
|------|------------|
| ![终端](docs/images/terminal.png) | ![文件管理器](docs/images/file-manager.png) |

![设置 → 关于](docs/images/settings-about.png)

## 平台支持

| 平台 | 官方支持 | 下载形式 / 说明 |
|------|----------|-----------------|
| **Linux x64** | 是 | AppImage、便携 `.tar.gz`、`.deb`、Arch `.pkg.tar.zst`、RPM |
| **Windows x64** | 是 | Inno Setup 安装包、便携 `.zip`、单文件便携 `.exe`（当前未签名） |
| **Android** | 是 | 按 ABI 拆分的 APK（`arm64-v8a`、`armeabi-v7a`、`x86_64`），仅 GitHub Releases 侧载 |
| **Web** | 是 | Linux x64 `rsterm-server` 包/AppImage，提供 Flutter Web 界面 |
| **macOS / iOS** | 否 | 无官方构建/支持；欢迎社区实验但不保证 |
| **Linux arm64 等** | 否 | 无官方包；源码构建可能可用 |

- **版本支持**：`1.3.x` 修复缺陷与安全问题；`1.2.x` 自 `1.3.0` 发布起最长 6 个月仅安全修复；更旧版本不支持。详见 [SUPPORT.md](SUPPORT.md)。
- **签名现状**：Android release APK 由 CI 私有 Secrets 签名，调试 CI APK 名为 `*-debug.apk`；GPG `SHA256SUMS.asc` 与 Windows Authenticode 尚未配置，对应签名文件会缺失；详见 [docs/release-process.md](docs/release-process.md) 与 [SECURITY.md](SECURITY.md)。

## 下载与安装

> **警告：`v1.3.2` 与 `v1.3.3` 存在严重的启动问题（桌面端与 Android 启动后进程驻留但没有窗口/界面），请勿下载或使用这两个版本。** 请使用 **`v1.3.4` 或更高版本**（或已确认可用的较早版本）。这两个旧版本的 GitHub Release 说明也已标注警示，但历史文件仍保留在发布页。

前往 [GitHub Releases](https://github.com/DingWH03/rsterm/releases) 下载对应平台产物，并尽量核对 `SHA256SUMS`：

- **Linux x64**：`chmod +x rsTerminal_<version>_linux-x86_64.AppImage && ./rsTerminal_<version>_linux-x86_64.AppImage`，或安装 `.deb`/Arch/RPM 包。
- **Windows x64**：运行 `rsTerminal_<version>_windows-x64-setup.exe` 或解压便携 zip。
- **Android**：安装与设备 ABI 匹配的 APK。
- **Web**：解压 `rsTerminal-web_<version>_linux-x64.tar.gz`，运行 `./rsterm-server --bind 127.0.0.1:7337`（非回环绑定需 `--token`，见 [Web 部署](docs/web-deployment.md)）。

完整步骤、依赖、升级与卸载：[安装、升级与卸载](docs/user-guide/zh-CN/install.md) · [English install guide](docs/user-guide/install.md)。

## 文档导航

**用户**

- [简体中文用户手册](docs/user-guide/zh-CN/README.md) · [User Guide (English)](docs/user-guide/README.md)
- [快速开始](docs/user-guide/zh-CN/getting-started.md) · [配置参考](docs/user-guide/zh-CN/configuration.md) · [数据、备份与重置](docs/user-guide/zh-CN/data-and-backup.md)
- [权限与隐私](docs/user-guide/zh-CN/permissions.md) · [快捷键](docs/user-guide/zh-CN/shortcuts.md) · [常见问题](docs/user-guide/zh-CN/faq.md)
- [已知限制](docs/user-guide/zh-CN/known-limitations.md) · [平台支持](docs/user-guide/zh-CN/platform-support.md) · [故障排查](docs/user-guide/zh-CN/troubleshooting.md)
- [隐私与网络访问](PRIVACY.md) · [Web 部署与安全](docs/web-deployment.md) · [支持与版本策略](SUPPORT.md)

**贡献者**

- [贡献指南](CONTRIBUTING.md) · [行为准则](CODE_OF_CONDUCT.md) · [治理](GOVERNANCE.md)
- [安全策略](SECURITY.md) · [发布流程与签名](docs/release-process.md)
- [开发规范](docs/development.md) · [测试指南](docs/testing.md) · [UI 规范](docs/ui-guidelines.md)
- [文档索引](docs/README.md)

**架构与规划**

- [架构说明](docs/architecture.md) · [用例与交互](docs/use-cases.md) · [安全模型](docs/security-model.md) · [ADR](docs/adr/README.md)
- [已实现功能](docs/features.md) · [路线图与修复计划](docs/roadmap.md) · [归档](docs/archive/README.md)
- [协议参考](docs/protocols.md) · [性能](docs/performance.md) · [术语表](docs/glossary.md) · [迭代协作规范](docs/iteration-workflow.md)

## 开发快速开始

Rust 使用滚动最新 **stable** 工具链（不固定版本），Flutter 使用 **3.50.3** stable。平台依赖、DCO 签署与 PR 流程见 [CONTRIBUTING.md](CONTRIBUTING.md)（英文）。

```bash
# Rust workspace
cargo fmt --all -- --check
cargo clippy --workspace --all-targets --all-features -- -D warnings
cargo test --workspace

# Flutter UI (from flutter/)
flutter --no-version-check pub get
flutter --no-version-check analyze
flutter --no-version-check test
```

容器辅助脚本：

```bash
./packaging/dev/build-flutter.sh linux release
```

目录结构：`crates/`（Rust 运行时）、`flutter/`（Flutter UI 与 FRB 绑定）、`packaging/`（平台打包）、`docs/`（文档）、`scripts/`（校验脚本）。生成文件（`flutter/lib/src/rust/**`、`frb_generated.*`、`web_json_codec.dart`）请勿手改。

## 许可证

RsTerminal 采用 [MIT License](LICENSE)。内置字体、打包模块与第三方 Android 源码的许可证见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
