# rsTerminal 协议与接口参考

本文是 rsTerminal 各进程/端之间通信的索引说明。协议实现以 Rust 类型、对应 codec 与契约测试为准；改动接口需同步更新 FRB、Web codec、编辑器 IPC 与测试（见 [architecture/web.md](architecture/web.md)、[architecture/editor.md](architecture/editor.md) 与 [development.md](development.md)）。

## 1. 协议总览

| 边界 | 传输 | 主要入口 | 说明 |
|------|------|----------|------|
| Flutter UI ↔ Rust Engine（桌面/移动） | `flutter_rust_bridge` FFI | `flutter/rust/src/api/**`、`flutter/lib/src/rust/**` | DTO 定义在 `flutter/rust/src/api/types.rs`；只允许通过 Engine API 访问核心状态 |
| 浏览器 ↔ `rsterm-server` | HTTP/1.1 keep-alive + JSON-RPC | `/api/state`、`/api/login`、`/api/rpc`、`/api/poll`、`/api/frame` 等 | Web 客户端与桌面共用同一 Engine 投影；认证/安全边界见 [security-model.md](security-model.md) |
| 独立编辑器 ↔ 主进程 | 本机 JSON Lines IPC | `editor_ipc_client.dart` / `editor_ipc_server.dart` / `editor_ipc_codec.dart` | 桌面临时 endpoint 记录于配置目录 `editor-ipc.json`；包含 token、握手与关闭确认 |
| SSH 远端状态 ↔ Engine | POSIX shell agent | `crates/rsterm-remote/src/agent.sh` | 通过 SSH 通道以标记段返回 CPU/内存/网络/磁盘/运行时间等采样 |
| 外部 SSH/SFTP/串口/BLE | 标准 SSH/SFTP、串口、BLE GATT | `crates/rsterm-connection/**` | 主机密钥校验、ProxyJump、端口转发、SFTP 传输由连接层处理 |
| 终端 ↔ 应用 | VT/ANSI、OSC/DCS/CSI | `crates/rsterm-terminal/**` | 解析器对缓冲区/参数设硬上限；OSC 8/52 等外部交互需用户确认或用户设置 |

## 2. Web JSON-RPC 要点

- **认证**：非回环绑定强制 token（`--token`/`RSTERM_WEB_TOKEN`）；支持 `X-Rsterm-Token` 或登录换取的 `HttpOnly; SameSite=Strict` Cookie；登录后 RPC 不接受 query token；`/api/rpc` 要求 JSON Content-Type。
- **Host/Origin**：`Origin` 与 `Host` 按 scheme+host+port 精确比较；默认仅允许回环/实际绑定主机，额外主机需 `--allow-host`/`RSTERM_WEB_ALLOWED_HOSTS`。
- **长轮询**：`webPoll` 接受 `waitMs`（上限由 `--max-poll-wait-ms` 控制，最大 300000ms），按客户端可见数据域 generation 唤醒；并发等待上限由 `--max-long-polls` 控制，超限返回 HTTP 503。
- **增量投影**：会话/终端帧/文件/监视/编辑器事件按版本与游标增量返回；终端帧采用列式紧凑 JSON（`codes/fgs/bgs/flags`）并由缓存共享预序列化结果。
- **Web codec**：`scripts/generate_web_codec.py` 从 `flutter/rust/src/api/types.rs` 生成/校验 `flutter/lib/src/app/web_json_codec.dart`，防止 DTO 与 Web 映射漂移。
- **协议演进**：当前尚未实现独立的协议版本/能力协商字段与兼容降级；相关计划见 [roadmap.md](roadmap.md) `R4-8`，修改请求/响应时必须同步 `crates/rsterm-server/tests/web_server/` 黑盒测试与 Flutter 契约测试。

## 3. 编辑器 IPC 要点

- 消息为 JSON Lines，由 `editor_ipc_codec.dart` 统一编码/解码；包含文档打开/快照、页面读取、批量编辑/保存、关闭握手、诊断日志等操作。
- 连接建立时校验本地认证信息；endpoint 权限与清理由主进程管理；客户端断开时等待中的关闭握手立即结束，避免卡死。
- 编辑操作携带正整数 `expectedRevision`，过期返回冲突；快照/重载保持页 revision 单调递增；关闭/退出前通过握手确认未保存文档。
- 协议测试见 `flutter/test/editor_ipc_codec_test.dart`、`flutter/test/editor_ipc_lifecycle_test.dart` 与 Rust 侧 IPC 集成测试。

## 4. 版本与兼容策略

- DTO 字段变更需先更新 Rust `types.rs`，再重新生成 FRB 与 Web codec 并提交生成文件；禁止手改生成绑定（见 [development.md](development.md)）。
- 旧客户端/旧前端兼容字段（如 `SessionInfo.label`）在明确迁移窗口内保留；移除前需更新所有客户端与契约测试。
- 协议安全测试不得依赖真实外网、真实 SSH 主机或用户 `~/.ssh`；使用临时目录、临时端口与注入 mock（见 [testing.md](testing.md)）。
- 待补：正式协议版本/能力协商、协议文档与代码自动生成校验、更多独立编辑器/IPC 边界用例（见 [roadmap.md](roadmap.md)）。
