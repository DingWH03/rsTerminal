# 数据、备份、恢复与重置

RsTerminal 所有数据都保存在本地，没有云同步。实际配置目录显示在“设置 → 关于 → 运行环境”。

## 数据位置

| 平台 | 配置目录 |
|------|----------|
| Linux 桌面 | `$XDG_CONFIG_HOME/rsterminal` 或 `~/.config/rsterminal` |
| Windows 桌面 | `%APPDATA%\rsTerminal\rsTerminal\config` |
| Android | 应用私有支持目录下的 `/config`（设置 → 关于可见路径） |
| Web 服务端 | `$XDG_CONFIG_HOME/rsterminal-server` 或 `~/.config/rsterminal-server`（独立于桌面版，可与桌面版同时运行；建议 systemd/容器显式设置 `XDG_CONFIG_HOME`） |

目录内文件：

| 文件 | 内容 |
|------|------|
| `prefs.json` | 界面/行为偏好（语言、主题、布局、更新检查选择、快捷键） |
| `app.db` | SQLite 数据库：连接、终端 Profile、用户、命令、SSH 密钥与保存的凭据（可加密） |
| `app.db.lock` | 跨进程单写者锁（空文件，运行中不要复制/删除） |
| `app.instance.lock` | 主应用单实例锁（空文件，阻止再次启动主窗口） |
| `db.meta.json` | 开启数据库加密时存在：Argon2id 盐与被密码包装的数据密钥元数据 |
| `db.key` | 可选的本机自动解锁密钥（权限受限） |
| `logs/rsterm.log` 等 | 日志与轮转日志（按大小/数量/天数清理） |
| `editor-ipc.json` | 独立编辑器本地 IPC 端点（含临时令牌） |
| `diagnostics/` | 从关于页主动导出的诊断文件 |
| `prefs.json.corrupt-*`、`app.db.bak-*` | 损坏隔离/迁移前自动备份 |

配置目录之外：

- `~/.ssh/known_hosts`（Windows：`%USERPROFILE%\.ssh\known_hosts`；Android：沙箱 `.ssh/known_hosts`；可用 `RSTERM_KNOWN_HOSTS` 覆盖）。
- `~/.ssh/config`：导入连接时读取。
- `~/.ssh/` 密钥：用于认证探测；只有你显式导出时才写入；导入/生成的密钥保存在 `app.db`。

## 备份

1. 完全退出 RsTerminal（包括独立编辑器）或停止 `rsterm-server`，确保数据库已落盘且释放锁。
2. 复制整个配置目录到安全位置。至少包括 `prefs.json`、`app.db`；若启用数据库加密，包含 `db.meta.json` 与 `db.key`（或记住密码）。
3. 如需保留主机信任/外部密钥，另行备份 `~/.ssh/known_hosts` 和导出的密钥文件。
4. 备份属于敏感数据：`app.db` 可能含密码/私钥，`db.key` 可自动解锁加密数据库，请妥善保管。

## 恢复

1. 关闭应用/停止服务。
2. 先把当前配置目录移走，避免直接覆盖。
3. 将备份文件放回配置目录（文件名保持一致）；Unix 下建议对数据库/密钥文件使用 `chmod 600`。
4. 启动应用。如果备份是加密数据库且缺少 `db.key`，需要输入数据库密码解锁。

## 重置

先关闭应用，可按需选择：

- **仅重置偏好**：删除 `prefs.json`（及 `prefs.json.corrupt-*`），连接/用户/密钥保留。
- **全部重置**：删除整个配置目录；Android 可在系统设置 → 应用 → RsTerminal → 存储中清除数据。不会删除其他位置的文件或 `~/.ssh`。
- **仅重置数据库**：删除 `app.db`、`app.db.lock`、`db.meta.json`、`db.key`，保留 `prefs.json`。
- **Web 服务**：删除该服务配置的 `XDG_CONFIG_HOME` 目录。

## 数据库加密与忘记密码

“设置 → 通用 → 数据库加密”可设置/修改/关闭密码。开启后 `app.db` 以 AES-256-GCM 整体加密，数据密钥由密码经 Argon2id 派生的 KEK 包装；同目录 `db.key` 用于本机自动解锁，若不可用则必须输入密码。

- 密码**无法**从项目或 GitHub 找回。
- 如果应用因 `db.key` 仍能自动解锁但你忘记密码：可以继续使用数据，但修改/关闭加密需要输入当前密码；无法提供时只能恢复备份或重置数据库文件（`app.db` 中的连接/用户/密钥会丢失）。
- 加密数据库无法解锁时应用会 fail-closed，不会覆盖原文件；修复前请先备份整个配置目录。

## 日志与诊断

- 日志位于 `<配置目录>/logs/rsterm.log`（设置 `RSTERM_LOG_DIR` 时为 `$RSTERM_LOG_DIR/rsterm.log`），可用 `RSTERM_LOG_DIR`、`RSTERM_LOG_LEVEL`、`RSTERM_LOG_CONSOLE`、`RSTERM_LOG_MAX_BYTES`、`RSTERM_LOG_MAX_FILES`、`RSTERM_LOG_MAX_AGE_DAYS` 调整；“关于 → 运行环境”和诊断信息会显示实际路径。
- “设置 → 关于 → 诊断”可复制诊断信息或导出 `.txt` 到 `<配置目录>/diagnostics/`（Unix 下目录权限 0700、文件 0600，重复导出自动使用唯一文件名）。内容包含版本、平台、路径、偏好开关与最近日志摘录；带前缀环境变量、引号/多词值、PEM 私钥块与命令行 token 参数等常见密钥会自动脱敏，但日志仍可能包含主机名、用户名或本地路径，公开分享前请检查。
- Android 导出后会打开系统分享面板，可将文件发送到所选应用，而不是只留在普通用户无法访问的私有目录。
- Web 界面的诊断会通过已认证 RPC 请求服务端日志尾部脱敏摘录（遵循服务端 `RSTERM_LOG_DIR` 或 `<配置目录>/logs/rsterm.log`，默认最多 160 行/16 KiB）；若日志缺失、为空或不可读，报告中会注明无摘录，可到服务器主机检查日志目录与权限，公开分享前请检查摘录中可能残留的路径、用户名或主机名。
