# ADR-0012: UI 线程无阻塞 FFI 与有界关闭/清理

- 状态：Accepted
- 日期：2026-12-30
- 相关代码：`flutter/rust/src/api/engine.rs`、`flutter/rust/src/api/engine/{terminal,sessions,file_manager,sidebar_files,file_editor,file_operations,file_text_editor,open_files,drag_stream,monitor}.rs`、`flutter/lib/src/app/{bridge_contract,bridge_io,bridge_web,editor_ipc_server,shell,app,app_controller}.dart`、`flutter/lib/src/features/{terminal,files,monitor}/`、`crates/rsterm-connection/src/ssh.rs`、`crates/rsterm-fs/src/sftp.rs`、`crates/rsterm-engine/src/file_panes.rs`

## 背景

Windows 真机在终端页面运行时曾出现整界面不刷新、点击无响应且无法关闭，日志没有 Rust panic/error。代码审查发现三类风险叠在一起：

1. 多个 FRB 方法仍标记为 `frb(sync)`（文件信息/权限/所有者、侧边栏文件快照、文件面板帧/导航、监视数据、会话列表、终端帧、搜索跳转等），直接在 Flutter UI isolate 上获取会话锁或执行本地/SFTP I/O；`files_navigate` 甚至在持有会话锁时调用 `list_dir`/磁盘容量查询，慢挂载或网络盘会阻塞整个 UI。
2. 非 sync 的 FRB 调用仍共享 FRB worker 线程池；大量阻塞的 SFTP/文件操作可能占满线程池，使 `tick` 和终端取帧无法被调度。各面板定时轮询没有 in-flight 去重，可能在慢请求期间继续堆积。
3. 关闭链路存在无界等待：SSH 主循环收到 SFTP `Shutdown` 时 `join_next` 无限等待所有 SFTP 任务；会话退出清理的 SFTP `remove_file`/`disconnect`、独立 SFTP worker 关闭、编辑器 IPC 关闭握手和桌面窗口关闭/停止都没有合理超时或日志，失败/取消静默返回。

此外 Windows 虚拟文件 sink 在 UI isolate 同步按 16 KiB 调用原生写入，1 MiB 块会连续同步写 64 次，大文件或临时文件溢出时可阻塞界面。

## 决策

### 1. UI isolate 不执行阻塞 FFI

- 移除所有会获取会话/全局锁或执行 I/O 的 `frb(sync)` 注解，保留的同步 FFI 仅限启动配置/纯元信息，以及有序终端输入快路径（字节/文本使用独立 `InputRoute`，鼠标/滚轮/滚动短锁）。
- Flutter `BridgeContract`/`bridge_io`/`bridge_web` 同步方法改为返回 `Future`；侧栏文件、文件页、监视条/监视页、任务切换器和终端搜索跳转都改为异步读取。
- 各定时轮询添加 in-flight 去重与 generation 校验，避免定时器在慢请求期间堆叠请求，并在切换会话后丢弃过期结果；轮询异常只记录一次日志而不是永久静默。

### 2. 慢操作使用独立阻塞池

- `flutter/rust/src/api/engine.rs` 提供 `offload`：通过 FRB 的 `spawn_blocking_with` 在专用阻塞池执行闭包，避免占用 FRB worker 线程池；`Engine` 克隆共享所有 `Arc` 状态。
- `tick_offload`、`terminal_frame_async`、文件/侧栏 I/O 方法（打开、导航、重命名、删除、属性、目录大小、拖拽准备/读块、搜索、预览、保存、外部提交等）、连接/打开文件管理器/关闭会话等使用异步 FRB 入口（`*_offload` / `terminal_frame_async`）；同步 Rust 方法继续供 Web 服务端与集成测试直接调用。
- 本地文件面板 `files_navigate` 在做目录枚举/容量查询时不持有会话锁；本地面板列表在后台线程计算后再提交，避免慢挂载拖住 tick。
- 终端输入中 `paste`/`resize`/`switchPort` 改为异步绑定；输入文本/字节仍保留有序快路径以维持键入顺序。

### 3. 有界关闭与可观测性

- SSH 会话 SFTP `Shutdown` 使用 `abort_all` + 有界超时（500 ms 级别）回收 JoinSet，退出清理对 SFTP 临时文件删除设置 2 秒上限，agent/channel/disconnect 各设置 1 秒上限并记录超时日志；独立 SFTP worker 同样 abort 任务并有界等待/关闭流。
- 编辑器 IPC 关闭握手超时记录警告（保留用户保存/取消交互时间，默认 30 秒）；`EditorIpcServer.stop`、桌面窗口关闭、编辑器窗口销毁设置超时，窗口关闭超时后记录日志并调用平台退出兜底；通知退出逐个关闭会话设置 3 秒上限。
- `AppController` 增加低频 UI 事件循环停顿 watchdog：周期回调实际间隔超过 2 秒时写入 `rsterm::ui` 警告日志，为非崩溃型卡死提供现场证据。

### 4. 拖拽虚拟文件分片写入

- `streamVirtualFile` 仍以 1 MiB 向 Rust 读取 SFTP 数据，但写入原生 `VirtualFile` sink 时切成 16 KiB 小片，片间 `await` 让出事件循环，并在片间检查取消标记；避免单次 `sink.add` 在 UI isolate 上长时间同步拷贝/写临时文件。

## 后果

### 正面

- Flutter UI isolate 不再等待会话锁或慢速本地/SFTP I/O；终端 tick/取帧与慢操作隔离，单一慢文件操作不会让整界面停止刷新或点击无响应。
- 关闭窗口/会话/SFTP/编辑器 IPC 的最坏等待有界，超时会留下明确日志；下次复现可直接从日志确认是否 UI isolate 停顿以及关闭链路卡点。
- 保留服务器/Web/集成测试对原有同步 Engine 方法的兼容，FRB 绑定重新生成即可，Web RPC 协议不变。

### 代价与风险

- 文件/监视/侧栏首次加载由同步变为异步，切页首帧可能短暂显示加载占位；已通过现有页保留上次状态与 in-flight 去重降低影响。
- 拖拽流按 16 KiB 分片会增加事件循环调度次数；SFTP 读仍按 1 MiB 批量，吞吐影响有限。
- Windows 真机卡死最终根因仍需真机复现与日志验证；本改动消除了已识别的无界等待与 UI 线程阻塞路径，不能证明所有原生插件/系统级挂起均不存在。

## 验收标准

- 目录下 `rg 'frb\(sync\)' flutter/rust/src/api/engine` 仅剩终端有序输入快路径等少量非阻塞方法，文件/监视/会话/终端帧均无同步 UI FFI。
- Rust 新增 `files_navigate_local_error_does_not_wait_for_session_lock`、`shutdown_drain_returns_bounded_for_stuck_tasks`；Flutter 新增轮询去重、拖拽分片与 IPC 有界超时测试；完整 Rust/Flutter 门禁通过。
- Windows 真机验证：终端长时间运行、拖拽大文件同时操作界面、关闭会话/关闭窗口/断开 SSH/SFTP 场景界面持续刷新、可点击、可退出；若再次卡顿，诊断日志应包含 UI 停顿或关闭超时记录。
