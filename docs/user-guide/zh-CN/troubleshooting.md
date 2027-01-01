# 故障排查与诊断

## 首先

1. 更新到当前支持的 `1.3.4` 或更高版本（**请勿使用 `v1.3.2`/`v1.3.3`**，它们在桌面端/Android 上无法打开）。
2. 查阅 [SUPPORT.md](../../../SUPPORT.md) 的平台与版本策略。
3. 在“设置 → 关于 → 诊断”复制或导出诊断文件；分享前检查/移除敏感路径与主机名。Android 导出会打开系统分享面板；Web 界面诊断会通过已认证 RPC 请求服务端日志的尾部脱敏摘录（遵循服务端 `RSTERM_LOG_DIR` 或 `<配置目录>/logs`），若无可读日志则报告中会注明。
4. 查看 `<配置目录>/logs/rsterm.log`（设置 `RSTERM_LOG_DIR` 时为 `$RSTERM_LOG_DIR/rsterm.log`；路径见 [数据与备份](data-and-backup.md)）。
5. 提 issue 时使用 Bug 模板，写明步骤、期望/实际、版本、平台与脱敏诊断；不要包含密码、私钥、令牌或完整私有配置。

## 启动与数据库

- **“Database is already in use by another process”**：另一个实例（主窗口/编辑器/`rsterm-server`）占用 `app.db.lock`。关闭占用同一配置目录的进程后重试。
- **加密数据库要求密码/无法解锁**：输入数据库密码；`db.key` 缺失时无法自动解锁；密码错误或 `app.db` 损坏会 fail-closed，请从备份恢复。密码无法找回，详见 [数据与备份](data-and-backup.md)。
- **升级后数据库损坏**：查看配置目录中的 `app.db.bak-*`/`prefs.json.corrupt-*` 与日志，操作前先备份整个配置目录。
- **设置无法保存/路径不对**：检查 `XDG_CONFIG_HOME`（Linux/Web 服务）与配置目录写权限；“关于 → 运行环境”显示实际路径。

## 终端与界面

- **输入法/候选窗位置异常**：检查“设置 → 终端/通用”的输入模式（鼠标/触摸）；记录桌面环境（X11/Wayland）与输入法框架后再反馈。
- **界面过大/过小或文字截断**：调整系统缩放或窗口尺寸；应用文本缩放限制在 0.8–2.0，低于桌面最小窗口会整体缩放；终端字号可用 `Ctrl+=`/`Ctrl+-` 或 Profile 设置。
- **出现原生标题栏**：自定义窗口初始化失败时的回退，不影响使用。
- **复制粘贴不生效**：终端默认 `Ctrl+Shift+C/V`，文件管理器默认 `Ctrl+C/X/V`；检查“设置 → 快捷键”是否改过。

## 内存占用

- **内存占用高 / 查看缓存来源**：打开 **设置 → 关于 → 内存诊断** 并点击刷新，查看终端历史/图像、帧缓存、文件/编辑器缓存、连接队列、Web 服务端投影和客户端界面缓存；会话明细按估算占用排序。数值为估算值；进程 RSS 还包含运行时、字体和图形开销，且仅在 Linux/Android 显示。滚动历史会按用户配置完整保留，如需减少占用请降低 Profile 的回滚行数；文本编辑器为保持响应性有意不设置紧内存上限。

## 连接

- **SSH 主机密钥弹窗**：先核对 SHA256 指纹再信任；已知主机密钥变化会直接拒绝，确认服务器合理变更后再手动修改 `~/.ssh/known_hosts`。
- **SSH 认证失败**：检查用户名/密钥/密码、SSH agent（`SSH_AUTH_SOCK`）、密钥口令与 `~/.ssh/config`；可尝试从 `~/.ssh/config` 导入；ProxyJump 跳板机同样需要可达并受信任。
- **端口转发不生效**：检查规则绑定地址/端口、目标、服务器 `AllowTcpForwarding`/网关配置与本地防火墙；动态转发为 SOCKS5，非回环绑定仅建议可信网络使用。
- **Linux 串口打不开**：确认设备存在、用户属于 `dialout`/`uucp` 或配置 udev 规则（改组后需重新登录），核对波特率与 `/dev/ttyUSB*`/`/dev/ttyACM*` 路径。
- **BLE 扫描/连接失败**：确认蓝牙已开启、Android 已授予蓝牙权限（Android 11 及以下还需位置权限）；Linux 检查 BlueZ/DBus 与适配器状态；部分设备需要配对或特定 UART Profile。

## 文件、SFTP 与编辑器

- **SFTP 不可用**：服务器可能未启用 SFTP，或会话缺少已保存 SSH Profile 映射；用已保存的 SSH 连接重连并检查日志。
- **传输中断/重试**：上传/下载使用 `.rsterm-part` 临时文件，可重试续传；确保目标磁盘空间与权限，冲突可选跳过/重命名/覆盖。
- **编辑器保存冲突/外部修改**：内置编辑器按大小+mtime 检测并要求确认，外部监视器会提示文件变化；当前保存并非所有平台原子写，重要文件请保留备份。
- **超大文件**：编辑器支持至 200 MiB；超长行/页高亮可能截断（状态栏提示）；更大文件建议用专用外部工具。

## Web 服务

- **非回环绑定被拒绝**：必须设置 `--token` 或 `RSTERM_WEB_TOKEN`，并通过 HTTPS 反向代理；HTTPS 部署加 `--secure-cookie`。
- **反向代理后 403/401**：检查 Host/Origin 允许列表（`--allow-host` / `RSTERM_WEB_ALLOWED_HOSTS`）、token/Cookie 登录流程（`/?token=...`）及代理是否改写/剥离请求头；见 [Web 部署与安全](../../web-deployment.md)。
- **长轮询超时/503**：调整 `--max-long-polls`、`--max-poll-wait-ms`、`--max-connections` 与代理读超时。
- **静态资源仍是旧版**：确认 `--web-dir` 指向与服务器匹配的新 Flutter Web 构建；静态资源支持 ETag/304。

## 更新与构建发布

- **检查更新失败**：离线、GitHub 被阻断/限流，或发布响应非法/超限；这些情况会明确提示失败，而不会误报“已是最新版本”。更新检查完全可选，不影响正常使用，关于页可手动重试。启动检查默认关闭（需用户首次确认）。
- **Android release 构建报未配置签名**：这是预期的 fail-closed 行为。配置被 git 忽略的 `flutter/android/signing.properties` 或四个 `RSTERM_ANDROID_*` 环境变量/CI Secrets，详见 [发布流程与签名](../../release-process.md)。开发/PR CI 产物为 `*-debug.apk`。
- **校验产物**：核对 `SHA256SUMS`；GPG/Windows 签名可能在签名基础设施配置前缺失，当前状态见 [release-process.md](../../release-process.md) 与 [SECURITY.md](../../../SECURITY.md)。

## 诊断隐私

诊断信息会自动脱敏常见密钥格式（带前缀环境变量如 `SSH_PASSWORD`、引号/多词赋值、PEM 私钥块、授权头与 `--token`/`--api-key` 命令行参数），但日志仍可能包含本地路径、用户名、主机名或终端标题，公开分享前请检查。Web 浏览器诊断会在服务端日志可读时通过已认证 RPC 获取脱敏日志摘录；若报告显示无摘录，请检查服务端的 `RSTERM_LOG_DIR` 与日志权限。
