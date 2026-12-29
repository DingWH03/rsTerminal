# 术语表

本文统一项目文档、界面与代码中的常用术语。英文标识符保持原样，界面文案按中英文 locale 显示。

| 术语 | 含义 |
|------|------|
| Session（会话） | 一个打开的终端或文件管理会话；`SessionInfo` 通过 `kind` 区分 `terminal` / `files`。会话身份显示稳定名称/配置 host，不得用动态活动名称替代。 |
| SavedConnection（保存连接） | 持久化的连接配置，类型为 `local` / `ssh` / `serial` / `ble`；名称允许留空，SSH 显示时回退为 `用户名@主机`，命名连接显示 `名称(IP)`。 |
| Temporary connection（临时连接） | 不保存到数据库的一次性连接，仅用于当前会话。 |
| Host / `ssh_host` | SSH 连接配置中填写的主机名或 IP；会话显示中的 host 只来自配置，不读取操作系统主机名或终端 OSC 标题。 |
| Port（端口） | 两类含义：① 连接监听/转发端口（如 SSH 22、Web 7337）；② RsTerminal 会话中的逻辑端口/标签（终端、串口、日志等 `PortInfo`）。上下文需明确区分。 |
| Profile（终端配置） | 终端显示/行为配置集合（字体、字号、主题、滚动缓冲、光标、键盘模式等），保存于数据库并可按连接指定。 |
| AuthUser（认证用户） | 保存的用户名/密码/密钥引用，供连接选择；区分于本机操作系统用户。 |
| SSH Key（密钥） | RsTerminal 管理的或从 `~/.ssh` 导入的私钥/公钥记录，支持生成、导入、导出与指纹展示。 |
| `known_hosts` | OpenSSH 格式主机密钥记录；用于 SSH 主机身份校验。 |
| ProxyJump | SSH 跳板链配置，可引用保存连接名或 `[user@]host[:port]`。 |
| Port Forwarding（端口转发） | SSH `-L`（本地）、`-R`（远程）、`-D`（动态 SOCKS5）转发配置。 |
| SFTP | SSH 文件传输子系统；文件管理器的远端文件面板与传输队列基于它实现。 |
| Transfer（传输） | 文件/目录复制、移动、上传、下载任务；支持冲突策略、续传、并行与取消。 |
| `TextEdit` / Editor Document | 内置/独立编辑器中打开的文本文件工作副本，包含页、revision、dirty 状态与高亮/搜索状态。 |
| Page revision | 编辑器页面/文档的并发修改版本号；用于拒绝过期编辑并在重载/重连时保持单调递增。 |
| Highlight（高亮） | Rust `rsterm-highlight` 提供的语法/日志 token 高亮，按页与可见范围缓存；与终端自动着色（terminal auto-highlight）不同。 |
| Terminal auto-highlight | 终端帧中未显式着色文本按语法/日志调色板着色；结果保存在 Rust 单元格中，可由设置开关控制。 |
| Monitor（主机监视） | 本地/SSH 会话的 CPU、内存、网络、磁盘、运行时间采样与历史曲线；远程由 POSIX agent 提供数据。 |
| Engine | Rust 侧核心状态与命令入口，统一服务桌面、Web 服务端与独立编辑器 IPC。 |
| Bridge | Flutter 与 Rust Engine 之间的适配层；IO 桌面/移动走 FRB，Web 走 JSON-RPC，独立编辑器走 IPC。 |
| WebBridge / `rsterm-server` | 无头 HTTP 服务端与浏览器客户端桥接层；使用 token/Cookie 鉴权、长轮询与列式终端帧。 |
| IPC / `editor-ipc.json` | 本机独立编辑器与主进程之间的 JSON Lines 协议及本地 endpoint 文件；包含认证 token 与关闭握手。 |
| FRB | `flutter_rust_bridge` 生成的 Dart/Rust 绑定；生成文件由工具维护，禁止手改。 |
| Web codec | `web_json_codec.dart`，将 Dart DTO 映射到 Web JSON-RPC；由脚本从 Rust DTO 生成/校验。 |
| 短 ID / ISSUE / R / P / F | 历史计划编号前缀：`P*`/`R*`/`ISSUE-*` 为问题或工程项，`F-*` 为功能候选；编号不复用，已归档项见 [archive/README.md](archive/README.md)。 |
| ADR | Architecture Decision Record；记录难以回退的设计取舍，索引见 [adr/README.md](adr/README.md)。 |
