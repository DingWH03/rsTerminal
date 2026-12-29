# 常见问题

## 通用

**RsTerminal 把数据存在哪里？**  
存在 **设置 → 关于 → 运行环境** 显示的配置目录中。文件列表与各平台路径见 [数据、备份与重置](data-and-backup.md) 和 [配置参考](configuration.md)。

**RsTerminal 有账号、遥测或广告吗？**  
没有账号、遥测、统计、崩溃上报或广告。启动更新检查默认关闭，首次启动时询问是否开启；详见 [PRIVACY.md](../../../PRIVACY.md)。

**支持哪些平台？**  
Linux x64、Windows x64、Android 与 Web（由 Linux x64 的 `rsterm-server` 提供）。macOS、iOS 与其他架构无官方构建/支持；详见 [平台支持](platform-support.md)。

**为什么不推荐 v1.3.2 / v1.3.3？**  
这两个版本在桌面端和 Android 存在启动回归（进程可能驻留但不显示窗口）。请使用 **v1.3.4 或更新版本**；旧版本 Release 说明仍保留警告。

## 连接与终端

**连接类型怎么选？**  
本地终端使用本机 PTY；SSH 使用主机密钥校验连接远端；串口/BLE 连接本机设备。保存连接的名称可以留空。

**会话列表/标题里显示什么？**  
第一行是稳定身份：命名 SSH 连接显示 `名称(IP)`，未命名 SSH 显示 `用户名@主机`；主机来自连接配置，不读取本机操作系统主机名或远端终端标题。第二行显示连接状态；空闲时显示工作路径，忙碌时显示活动命令/标题。

**SSH 询问主机指纹时怎么办？**  
接受前请核对 SHA256 指纹与服务器可信指纹是否一致。未知主机会要求确认；已记录主机密钥变更会被拒绝。如果是有意更换服务器密钥，请参考 [故障排查](troubleshooting.md)。

**可以导入 `~/.ssh/config` 吗？**  
可以。Host 别名、主机名、用户、端口、IdentityFile 与 ProxyJump 会导入为保存连接（未加密的本地密钥也可能导入应用数据库）。详见 [快速开始](getting-started.md)。

**Web 连接失败怎么排查？**  
检查绑定地址、token（`--token` 或 `RSTERM_WEB_TOKEN`）、Cookie 配置（HTTPS 后需 `--secure-cookie`）与允许的主机名。详见 [Web 部署与安全](../../web-deployment.md)。

## 文件、编辑器与数据

**可以编辑大文件吗？**  
可以。内置编辑器按页加载并使用虚拟化视图，支持多页搜索/高亮，并在关闭/退出时保护未保存文档；用法见 [快速开始](getting-started.md)。

**如何备份或迁移到另一台电脑？**  
先停止 RsTerminal（以及独立编辑器和 Web 服务），再复制整个配置目录；启用数据库加密时一并保留 `db.meta.json`/`db.key`，或者保留数据库密码。详见 [数据、备份与重置](data-and-backup.md)。

**忘记数据库密码怎么办？**  
项目无法找回密码。如果本机自动解锁仍可用，可以继续使用数据，但修改/关闭加密需要当前密码；否则请恢复备份或重置数据库。详见 [数据、备份与重置](data-and-backup.md)。

**Android release APK 有签名吗？**  
官方 release APK 由 CI 签名并发布到 GitHub Releases；CI debug 包命名为 `*-debug.apk`，不属于发布资产。Windows 产物与 GPG 签名当前未配置，详见 [发布流程与签名](../../release-process.md)。

## 故障排查

启动问题、日志、诊断信息、SSH/串口/BLE 与 Web 错误见 [故障排查](troubleshooting.md)。提交 Issue 时请勿粘贴密码、私钥、token 或完整私人配置。
