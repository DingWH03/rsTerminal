# 配置参考

RsTerminal 的配置与数据保存在本地文件中。大部分选项可在应用界面修改；本页列出文件位置，以及诊断、自动化和 `rsterm-server` 部署支持的环境变量。

## 1. 配置目录

准确路径显示在 **设置 → 关于 → 运行环境**。

| 平台 | 默认配置目录 |
|------|--------------|
| Linux 桌面 | `$XDG_CONFIG_HOME/rsterminal` 或 `~/.config/rsterminal` |
| Linux Web 服务端（`rsterm-server`） | `$XDG_CONFIG_HOME/rsterminal-server` 或 `~/.config/rsterminal-server` |
| Windows 桌面 | `%APPDATA%\rsTerminal\rsTerminal\config` |
| Android | 应用私有数据目录 `/config`（在关于页显示） |

配置目录内的主要文件：

| 文件 | 用途 |
|------|------|
| `prefs.json` | 语言、主题、布局、更新检查选择、快捷键、终端/文件/编辑器偏好 |
| `app.db` | SQLite 数据库：连接、终端 Profile、认证用户、命令、SSH 密钥与凭据 |
| `db.meta.json` | 启用数据库加密后存在：密码派生盐与密钥元数据 |
| `db.key` | 可选的本地自动解锁密钥文件 |
| `app.db.lock` | 跨进程单写者锁；应用运行时不要复制 |
| `app.instance.lock` | 主应用单实例锁；桌面/移动主窗口运行时持有 |
| `logs/rsterm.log` | 诊断日志（按大小/数量/天数轮转） |
| `editor-ipc.json` | 桌面独立编辑器本地 endpoint/临时 token |
| `diagnostics/` | 在“设置 → 关于”中导出的诊断文件 |

配置目录外的 SSH 文件：

- `~/.ssh/known_hosts`：受信任主机密钥，可用 `RSTERM_KNOWN_HOSTS` 覆盖。
- `~/.ssh/config`：导入 SSH 主机时读取。
- `~/.ssh/` 下的密钥：仅在你导入、发现或导出密钥时读取/写入。

备份、恢复与重置步骤见 [数据、备份与重置](data-and-backup.md)。

## 2. 应用内设置

在 **设置** 中修改的选项会立即保存到 `prefs.json` 与 `app.db`。常见分组：

- **通用**：语言、主题、更新检查选择、数据库加密、文本打开方式。
- **终端 / Profile**：默认配置、字体、字号、行距、回滚行数、光标、配色、自动着色、复制/粘贴确认弹窗与快捷键。
- **连接**：已保存的 SSH/本地/串口/BLE 连接、认证用户、SSH 密钥。
- **文件**：分栏布局、视图模式、隐藏文件、拖拽模式、远程文件监视开关。
- **内存**：在“关于 → 内存诊断”二级页面实时查看进程 RSS、终端历史/图像/帧缓存、文件与编辑器缓存、连接队列、Web 服务端缓存和客户端界面缓存的估算占用，以及各会话明细。
- **关于 / 权限**：版本、运行路径、诊断导出、更新检查与 Android 权限状态。

## 3. 环境变量

### 应用与存储

| 变量 | 作用 |
|------|------|
| `XDG_CONFIG_HOME` | 修改 Linux 与 `rsterm-server` 的配置根目录（桌面版为 `$XDG_CONFIG_HOME/rsterminal`，服务端为 `$XDG_CONFIG_HOME/rsterminal-server`） |
| `RSTERM_KNOWN_HOSTS` | 覆盖 SSH `known_hosts` 文件路径 |
| `RSTERM_DB_PASSWORD` | 启动 `rsterm-server` 时解锁加密数据库的密码（请通过受限环境/Secret 提供，勿写入命令历史） |
| `SSH_AUTH_SOCK` | Unix-like 系统上 SSH agent 认证使用的 socket |
| `SSH_PASSWORD` | 仅在启用旧式 SSH 认证时使用的兼容密码回退；建议在受保护的连接/用户配置中保存凭据 |

### 日志与诊断

| 变量 | 作用 |
|------|------|
| `RSTERM_LOG_LEVEL` | 日志级别（如 `error`、`warn`、`info`、`debug`） |
| `RSTERM_LOG_DIR` | `rsterm.log` 所在目录；解析后的路径显示在关于页/诊断信息中 |
| `RSTERM_LOG_CONSOLE` | 是否输出控制台日志（`1`/`0`） |
| `RSTERM_LOG_MAX_BYTES` | 单个日志达到该大小时轮转 |
| `RSTERM_LOG_MAX_FILES` | 保留的轮转日志数量上限 |
| `RSTERM_LOG_MAX_AGE_DAYS` | 轮转日志保留天数上限 |

日志会尽量避免写入密码、token 与私钥，但仍可能包含路径、用户名或主机名；分享诊断信息前请先检查。

### `rsterm-server` 参数

命令行参数与对应环境变量（完整列表以 `rsterm-server --help` 为准）：

| 命令行参数 | 环境变量 | 默认值 / 说明 |
|------------|----------|---------------|
| `--bind` / `-b` | `RSTERM_WEB_BIND` | `127.0.0.1:7337`；绑定非回环地址必须提供 token |
| `--token` / `-t` | `RSTERM_WEB_TOKEN` | 非回环绑定必填；使用高熵随机值 |
| `--web-dir` | `RSTERM_WEB_DIR` | 构建后的 Web UI 静态资源目录 |
| `--allow-host HOST` | `RSTERM_WEB_ALLOWED_HOSTS` | 额外允许的主机名（环境变量逗号分隔，命令行可重复） |
| `--max-connections N` | `RSTERM_WEB_MAX_CONNECTIONS` | 默认 `128` |
| `--max-long-polls N` | `RSTERM_WEB_MAX_LONG_POLLS` | 默认 `32`；超限返回 HTTP 503 |
| `--max-poll-wait-ms MS` | `RSTERM_WEB_MAX_POLL_WAIT_MS` | 默认 `30000`，最大 `300000` |
| `--secure-cookie` | `RSTERM_WEB_SECURE_COOKIE` | HTTPS 反向代理后设置为 `1`/启用参数，让登录 Cookie 带 `Secure` |

反向代理、systemd、容器部署示例与安全要求见 [Web 部署与安全](../../web-deployment.md)。

## 4. 注意事项

- 偏好缺失或非法值会回退默认值；检测到偏好文件损坏时会隔离为 `.corrupt-*` 备份。
- 应用运行时不要直接编辑 `app.db`；请通过应用修改，或先停止进程。
- 备份/恢复详见 [数据、备份与重置](data-and-backup.md)。
- 诊断报告内容与隐私说明见 [PRIVACY.md](../../../PRIVACY.md)。
