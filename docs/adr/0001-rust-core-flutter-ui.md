# ADR-0001: Rust 核心与 Flutter/Web/独立编辑器边界

- 状态：Accepted
- 日期：2026-12-27
- 相关文档：`docs/architecture.md`、`docs/development.md`、`docs/iteration-workflow.md`

## 背景

rsTerminal 需要同时支持 Linux/Windows/Android 桌面或移动端、Web 浏览器访问、独立编辑器进程，并承载终端模拟、SSH/SFTP、串口/BLE、文件管理、文本编辑器、监控与 SQLite 持久化。若把业务状态分散到各 UI 平台，会产生三套状态机、安全边界不一致和难以复现的缺陷。

## 决策

1. **Rust 是业务状态的唯一事实来源**：终端解析、连接/SFTP/SSH、文件操作、文本页、传输队列、监控采样、偏好/数据库持久化都在 Rust crates 中。Flutter 只保存界面派生状态（布局、焦点、滚动、临时编辑缓冲），通过 Engine API 获取投影并提交操作。
2. **统一 Engine API + 多传输适配**：
   - 原生桌面/移动：`flutter_rust_bridge` 生成 Dart 绑定调用 `rust_lib_rsterm` Engine。
   - Web：`rsterm-server` 暴露 JSON-RPC，`BridgeContract` 约束 `bridge_io.dart` / `bridge_web.dart` 同签名；Web codec 从 Rust DTO 生成并 CI 校验。
   - 独立编辑器：`EditorIpcServer` / `RemoteEditorClient` 以 JSON Lines IPC 代理同一 Engine API；Linux/macOS 使用回环 TCP + 权限 600 endpoint/token，Windows 使用继承管道。
3. **重活下沉 Rust、UI 增量投影**：分页、搜索、分词、保存、传输、监控都在 Rust 后台完成；Flutter 通过 revision/range 拉取 DTO，不扫描整份文件或整库状态。
4. **独立 crate 隔离职责**：`rsterm-terminal`、`rsterm-connection`、`rsterm-fs`、`rsterm-highlight`、`rsterm-remote`、`rsterm-data`、`rsterm-session-core`、`rsterm-server` 各自拥有边界与测试。

## 后果

### 正面

- 桌面、Web、独立编辑器共享同一业务逻辑与安全校验。
- UI 可以专注于绘制与交互；性能问题可以通过 Rust 异步/增量接口解决。
- 新增 API 时有 FRB、Web codec 与 bridge 契约测试防止漂移。

### 代价/风险

- API/DTO 变更是跨层联动（Rust DTO、FRB、Web codec、Dart bridge、编辑器 IPC）。
- 生成文件与 DTO/契约需保持同步；需要严格执行生成与检查命令。
- 单一 Engine 内部锁仍是后续需要关注的性能点（见迭代计划 R2-2）。

### 缓解

- `docs/iteration-workflow.md` 规定 API 改动必须同步 FRB/Web codec/契约并跑完整门禁。
- 生成绑定由工具产生，不手改；Web bridge 契约测试校验 RPC 覆盖。

## 备选方案

| 方案 | 放弃原因 |
|------|----------|
| Flutter/Dart 实现业务逻辑 | 跨平台重复、安全校验分散、SSH/SFTP/PTY 依赖不可行 |
| Web 端直接访问本地 Rust 二进制 | 浏览器无此能力，且多客户端/会话代理必须由服务端集中处理 |
| 独立编辑器直接共享主进程内存 | 进程隔离与崩溃隔离要求使用 IPC 投影 |

## 验证

- 自动检查：workspace 测试、Flutter analyze/test、Web codec `--check`、`web_bridge_contract_test.dart`、编辑器 codec 测试。
- 跨平台待验证：Windows 管道 IPC、Android 平台能力需在对应环境实测。
