# RsTerminal 用户手册

RsTerminal 是 Rust 核心 + Flutter 界面的多协议终端模拟器与双栏文件管理器。
English: [User Guide](../README.md)

## 目录

1. [安装、升级与卸载](install.md)
2. [快速开始](getting-started.md)
3. [配置参考](configuration.md)
4. [数据、备份、恢复与重置](data-and-backup.md)
5. [权限与隐私](permissions.md)
6. [快捷键](shortcuts.md)
7. [常见问题](faq.md)
8. [已知限制](known-limitations.md)
9. [平台支持](platform-support.md)
10. [故障排查与诊断](troubleshooting.md)
11. [无障碍与翻译](accessibility-i18n.md)

相关文档：[隐私与网络访问](../../../PRIVACY.md)、[Web 部署与安全](../../web-deployment.md)、[支持与版本策略](../../../SUPPORT.md)、[发布流程与签名](../../release-process.md)、[已实现功能](../../features.md)、[路线图](../../roadmap.md)。

## 平台支持

| 平台 | 官方支持 | 分发形式 |
|------|----------|----------|
| Linux x64 | 是 | AppImage、便携 tar.gz、.deb、Arch 包、RPM |
| Windows x64 | 是 | Inno Setup 安装包、便携 zip、单文件便携 exe（当前未签名） |
| Android | 是 | 按 ABI 拆分的 APK（arm64-v8a / armeabi-v7a / x86_64），侧载 |
| Web | 是 | Linux x64 `rsterm-server` 目录包或 AppImage |
| macOS / iOS | 否 | 无官方构建/支持，欢迎社区实验但不保证 |
| Linux arm64 等 | 否 | 无官方包；源码构建可能可用 |

## 版本支持

- 当前次版本 `1.3.x`：修复缺陷与安全问题。
- 上一版本 `1.2.x`：自 `1.3.0` 发布起最长 6 个月内仅安全修复。
- 更旧版本：不再支持。

## 本版本要点

- 共享紧凑 UI 组件、自绘侧边栏图标、顶部居中毛玻璃 Toast。
- SSH 主机密钥校验与指纹确认、加固 `known_hosts`、ProxyJump、`-L/-R/-D` 端口转发。
- SFTP 断点续传/并行传输、双栏文件管理器、大文件虚拟编辑器与后台语法高亮、主机监视。
- Web 服务认证/Cookie/Host/Origin 防护、长轮询、静态资源流式 Range。
- **首次启动询问是否启用更新检查**（默认关闭，无遥测）；详见 [PRIVACY.md](../../../PRIVACY.md)。
- 设置 → 关于 → 内存诊断进入二级页面，提供结构化内存/缓存诊断与会话占用估算；关于页同时提供更新检查、链接、开源许可证、诊断信息复制/导出与运行环境信息。
