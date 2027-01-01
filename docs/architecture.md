# rsTerminal 架构说明

本文描述当前仓库的代码结构、核心数据流与安全边界，内容随实现同步维护；发布与开发流程见 [development.md](development.md)，每轮迭代协作规范见 [iteration-workflow.md](iteration-workflow.md)，角色与用例见 [use-cases.md](use-cases.md)，关键设计决策见 [adr/README.md](adr/README.md)，已实现能力见 [features.md](features.md)，路线与待办见 [roadmap.md](roadmap.md)，安全边界见 [security-model.md](security-model.md)，接口协议见 [protocols.md](protocols.md)。

## 目录

- [1. 总体分层](#1-总体分层)
- [1.1 核心数据流](#11-核心数据流)
- [2. Rust 运行时](#2-rust-运行时)
- [3. Flutter 应用结构](#3-flutter-应用结构)
- [4. Web 服务端](#4-web-服务端)
- [5. 构建、测试与发布](#5-构建测试与发布)
- [6. 演进约束](#6-演进约束)

## 1. 总体分层

```text
┌─────────────────────────────────────────────────────────────┐
│ Flutter UI (flutter/lib)                                    │
│  app/        控制器、主题、快捷键、窗口与语言               │
│  features/   terminal / files / connections / settings ... │
│  shared/     通用小组件与设计令牌                           │
└───────────────┬───────────────────────────────┬─────────────┘
                │ flutter_rust_bridge (native)  │ HTTP JSON-RPC (web)
┌───────────────▼───────────────────────────────▼─────────────┐
│ Rust 运行时                                                 │
│  flutter/rust  FRB 桥接 / DTO 映射 / Engine 适配             │
│  rsterm-engine  无头 Engine 状态、调度、输入路由与纯逻辑     │
│  rsterm-session-core  会话、文件面板、传输、页式编辑状态     │
│  rsterm-terminal      终端解析/屏幕/OSC 协议                 │
│  rsterm-highlight     可扩展后台语法高亮引擎                 │
│  rsterm-connection    PTY/SSH/SFTP 复用/串口/BLE、认证        │
│  rsterm-remote        远端状态 agent、协议、指标              │
│  rsterm-fs            本地文件系统、SFTP 客户端与进度         │
│  rsterm-data          SQLite 持久化、加密、偏好/连接/用户     │
│  rsterm-config        偏好与主题配置结构                     │
│  rsterm-platform      平台适配（通知、打开文件、权限等）     │
│  rsterm-logging       日志轮转与统一日志输出                 │
│  rsterm-server        Linux Web 静态资源 + JSON-RPC 服务     │
└─────────────────────────────────────────────────────────────┘
```

原则：

- Rust 是业务逻辑、连接状态、文件操作与持久化状态的唯一事实来源。
- Flutter 持有界面状态（布局、滚动、焦点、未提交的编辑器缓冲），业务变更通过 Engine API 提交，并通过事件唤醒加兜底轮询获取投影。
- 本地桌面、移动端通过 `flutter_rust_bridge` 调用同一 Engine；Web 服务端通过 `rsterm-server` 的 JSON-RPC 暴露同一 Engine 方法。
- 独立编辑器是独立进程，通过本机 JSON Lines IPC 与主进程通信，不直接共享内存。

### 1.1 核心数据流

```mermaid
flowchart LR
    U["用户输入/操作"] --> UI["Flutter UI"]
    UI -->|"BridgeContract / Editor IPC"| API["Engine API / DTO"]
    API --> CORE["Session Core / Terminal / Files / Editor / Monitor"]
    CORE --> CONN["Connection: PTY / SSH / SFTP / Serial / BLE"]
    CORE --> HL["rsterm-highlight 后台线程池"]
    CORE --> DATA["SQLite / prefs.json / 密钥"]
    CONN --> HOST["本地或远端主机"]
    HL -->|"UTF-16 token span"| UI
    CORE -->|"RuntimeDelta / TerminalFrame / 文件与监视投影"| UI
    DATA -->|"bootstrap / 配置投影"| API
```

- 原生调用链：Flutter → FRB 生成绑定 → `rust_lib_rsterm::Engine` → 领域 crates。
- Web 调用链：浏览器 → HTTP JSON-RPC / `webPoll` 长轮询 → `rsterm-server` 投影缓存 → 同一 Engine。
- 独立编辑器：编辑器进程 → JSON Lines IPC → `EditorIpcServer` → 同一 Engine；不直接访问数据库或远端主机。

## 2. Rust 运行时

### 2.1 Engine 与会话

`flutter/rust/src/api/engine.rs` 定义面向 FRB 的 `Engine` 薄适配器，核心状态与纯逻辑已分阶段下沉到无头 crate `rsterm-engine`：`state` 提供写时复制 `Catalog`、`SessionRegistry`/`SessionSlot`/`TerminalEntry`/`SessionEntry`、通用 `RuntimeState`、`JobStore` 与 `PendingPrompt`，FRB DTO 或帧类型由扁平的泛型参数注入；`file_panes`、`text`、`session_helpers`、`file_jobs`、`file_errors`、`edit_monitor` 分别承载文件面板导航/刷新/路径与传输目标、文本分页/搜索扫描/编解码/指标、会话连接打开/重连/构建逻辑、文件源解析/私有临时目录/异步打开任务、文件操作错误摘要/日志与外部修改监视核心；`input_route`、`tick_pool`、`runtime_wake` 提供输入快路径、持久 worker 池与事件唤醒。`flutter/rust` 只保留 FRB 导出、DTO 映射、会话工作流编排与尚未迁移的适配逻辑，并由 `scripts/check-engine-boundary.sh` 防止把已抽离实现重新写回桥接层。共享状态拆成多个独立锁域，消除配置持久化、全局元数据与单会话热路径之间的串行：

- **Catalog 域**（`Arc<Mutex<Arc<Catalog>>>`，写时复制快照）：`persist`、`persistence_gate`、`prefs`、`profiles`、`connections`、`commands`、`users`、`ssh_keys`。热点路径只短暂取 `Arc<Catalog>` 快照，不持有 catalog 锁执行解析/取帧；配置写入通过写时复制替换快照，不与 runtime tick/frame 共用互斥锁。凭据 DTO 只向 UI 下发 `has_password`/`has_ssh_password` 等状态标记，不回传明文密码；编辑已有凭据通过独立设置接口更新。
- **Session 域**（`SessionRegistry` + 每会话 `SessionSlot`）：Registry 锁只在查找/快照/增删时短暂持有；每个 `SessionSlot` 拥有独立 `Mutex<SessionEntry>`。终端 `TerminalEntry` 内含 `ActiveSession` 与会话级帧缓存 `frame_cache`，文件管理器为 `FileManagerSession`。`SessionRegistry` 还缓存 `local_terminal` 元数据供调度判断，避免为扫描本地终端而锁所有会话。
- **Runtime 元数据域**（独立小锁）：`RuntimeState` 只保留 `focused`、`sessions_dirty`、`command_finish_seen`、`session_info_cache`、`runtime_wake`；文件打开任务（`JobStore`）、编辑监视器（`MonitorStore`）与主机密钥提示（`PromptStore`）拆为各自独立锁，互不阻塞。首次连接未知 SSH 主机时挂起连接线程并下发主机、密钥类型与 SHA256 指纹确认请求，用户确认后写入 `known_hosts`。
- **Input 路由域**：`InputRoute` 独立表（见下）只保存连接发送者与活动端口。
- **Tick 门**：独立 `tick_gate` 串行化完整 `tick()` 过程（防止 Web/RPC 与原生端并发 tick 造成 dirty 集合、命令完成序号和会话缓存乱序），同时保留单个 tick 内多会话 worker 并行。

#### 终端/会话编号规格

- 每个打开的会话（终端会话与文件管理器会话共用同一编号池）在创建时由 Engine 分配一个稳定编号，取值范围为 **1–255**，通过 `SessionInfo.number` 暴露给 Flutter/Web。
- 已分配编号在会话存续期间 **永不改变、永不复用给其他仍在打开的会话**；关闭其他会话、列表排序、焦点切换、终端活动状态变化都不会重排或刷新既有编号。
- 新会话从当前空闲编号中按 **从小到大** 的顺序分配，因此关闭的编号优先被下一个新会话复用。
- 同一时刻最多允许 **255** 个打开的会话；达到上限后拒绝新建会话并返回明确错误，不覆盖或复用仍在使用中的编号。
- 标题栏、活跃会话列表与任务切换器必须显示 `SessionInfo.number`，不得再按列表下标重新计算编号。
- 会话顺序由 `SessionRegistry` 的有序槽列表维护，`Engine::reorder_session`（FRB/Web RPC 暴露为 `reorderSession`）移动槽位并标记 `sessions_dirty`/唤醒投影；编号与普通会话身份不随排序变化。侧栏“活动”列表与多任务切换器共享该顺序：侧栏在指针模式用垂直拖拽（触摸模式长按拖动），任务切换器用 `LongPressDraggable` + 保持会话键的 `AnimatedPositioned` 做滑动/缩放/透明度动画并带边缘自动滚动与减弱动效降级；控制器先乐观更新本地投影，引擎成功或失败后以权威顺序校正。
- 关闭当前聚焦会话后，焦点切换到列表中相邻的上方会话；若关闭的是第一个会话，则切换到下一个仍存在的会话。

Flutter 通过 `tick()` 驱动会话：连接线程产生的 `ConnIn` 事件在 `drain_connection()` 中进入终端屏幕，窗口帧由 `terminal_frame()` 按 revision 提供给 UI；会话状态变化通过 `RuntimeDelta` 返回，避免每次轮询全量重建。原生端每个连接/共享 SFTP 的 `RepaintNotifier` 接到引擎的 `RuntimeWake`，输出或状态到达时记录对应脏会话并经 FRB `StreamSink` 推送唤醒信号，Flutter 立即触发 tick（若 tick 在途则记录一次待执行唤醒），不再等空闲退避定时器；输入后短暂保持 16ms 快速轮询，空闲时保留低频兜底轮询。每个会话每次 tick 的 `ConnIn` 读取有字节/事件预算（64 KiB / 256 事件），超出的数据保留顺序并在 tick 结束后立即推送下一次唤醒，避免大输出单次长时间占用会话锁。连接线程的所有状态变化（包括 SSH 认证失败等 `ConnectionState::Error`）都经 `emit_conn_state` 写入并触发 `RepaintNotifier`/`RuntimeWake`，确保 tick 立即排空错误事件并把会话从 connecting 更新为 error。tick 只对存在唤醒/脏标记的终端执行主题对齐、输出解析与自动着色，空闲终端跳过这些热路径而仅做轻量文件/监视维护；异步文件面板与传输仍按需轮询。多会话时 tick 通过持久 worker 池（2–4 个 `rsterm-tick-*` 线程）并行推进各会话，每个任务只锁自己的 `SessionSlot`，结果按原会话顺序合并到 `RuntimeDelta`；单个会话重输出解析或忙碌不会阻塞其他终端推进。每个 `SessionSlot` 持有不可变帧快照与 revision 元数据：可见终端在脏 tick 的会话 worker 中顺手发布新快照，`terminal_frame_async` 对同 revision 直接读取快照，不再获取会话锁；隐藏终端按请求延迟投影，tick 会清理超过取帧活跃窗口的发布快照以收回大终端内存。帧投影位于 `rsterm-terminal::frame`，通过 `FrameRowCache` 按行哈希复用未变化行的投影，只重新计算脏行；行缓存上下文包含主题、覆盖色与 OSC 4 调色板 epoch，调色板变化会使旧行投影失效。单个视图超过 `128 × 1024` 个投影单元格时跳过行缓存以限制每终端缓存内存，直接投影当前帧。自动着色在 `rsterm-terminal` 中维护可见行与滚动缓冲逻辑行的脏标记/快照，tick 在会话锁外按每会话每 tick 最多 128 个视觉行的预算分词（单个超长折行逻辑行可整体处理以避免饥饿；超出部分保留脏标记并通过 backlog 立即续帧），再以行哈希与宽度/布局校验回填可见行或整条滚动缓冲行并发布帧；未成功回填、worker panic 或布局变化时保留脏标记供后续重试，关闭开关或进入备用屏幕时只清理待处理标记而不再同步分词。滚动、resize、插入/删除行与备用屏幕切换不再调用同步 `flush_auto_colors()`；显式 `flush_auto_colors()` 仅作为直接终端/测试的同步辅助保留。普通终端主视图、搜索跳转与任务切换器预览均通过异步 FRB 方法 `terminal_frame_async` 取帧，让帧投影、复制、会话锁等待与 FFI 序列化离开 UI isolate；Flutter 不再在 UI isolate 上同步取终端帧。

Engine API 按职责拆分为 `engine/` 子模块：`sessions`（生命周期/连接）、`terminal`（输入/帧）、`open_files` / `open_jobs`（异步打开）、`file_editor` / `file_text_editor` / `file_text`（文件打开、页式编辑/搜索）、`file_operations` / `file_panes`（文件管理）、`drag_stream`（Windows 虚拟文件拖出流登记/分块读取）、`sidebar_files`、`monitor`（远端指标）、`memory`（结构化内存诊断）、`dto`（DTO 映射）等；其中文件面板辅助、文本纯函数、会话连接辅助与核心状态类型已迁移到 `rsterm-engine`，后续按 `docs/roadmap.md` 的 `ISSUE-036` 继续收敛剩余工作流编排。

锁与异步边界：Catalog、Runtime 元数据与各会话锁统一使用可恢复的 `lock_recover`（含 Catalog/Runtime 双锁中毒恢复测试）；数据库/SFTP 变更、会话关闭临时目录清理和本地指标采样在状态锁外执行，目录/密钥等持久化读改写通过专用 `persistence_gate` 串行化；本地目录枚举与 `statvfs` 在后台线程完成后由后续 tick 轮询提交，`files_navigate` 的本地枚举/容量查询也在获取会话锁之前完成。文件、侧栏文件、监视、会话列表、编辑器文件流等会等待锁或执行 I/O 的 FRB 方法不再使用 `frb(sync)`；终端 `tick_offload`、`terminal_frame_async` 以及文件/SFTP 重操作通过 `offload`（`spawn_blocking`）放到专用阻塞池，避免占用 Flutter UI isolate 与共享 FRB worker 池，慢速磁盘/远端操作也就不会拖住终端刷新或输入。Flutter 侧边栏、文件页、监视条/监视页的定时轮询改为异步并在同一会话上保留 in-flight 去重，防止定时器堆积请求；`AppController` 用低频 watchdog 在事件循环出现长间隔时写入诊断日志。需要同时访问全局元数据与会话的方法遵守稳定的加锁顺序（Catalog 快照 → Runtime 元数据 → Registry 查找 → 会话锁），慢 I/O 不持有会话锁；高频终端输入（`send_bytes`/`send_text` 及鼠标/滚轮/滚动）保留有序同步快路径且不等待会话锁：字节/文本与鼠标/滚轮事件通过独立的 `InputRoute` 发送者与活动端口表直接投递连接通道，鼠标/滚轮协议标志来自会话槽上的原子快照（tick/切换端口/粘贴时更新）；`scroll` 使用 `try_lock`，锁被占用时把最新偏移写入原子待处理槽，由下一次 tick 或取帧完成，UI isolate 不阻塞；`paste`/`resize`/`switchPort` 等会修改会话状态的输入操作走异步绑定。`RuntimeWake` 同时支持 Rust 回调监听，供 Web 服务端等 headless 消费方订阅同一事件源。Engine 集成测试使用独立临时 SQLite 实例并行运行。

### 2.2 终端与连接传输

- `rsterm-highlight` 是独立的可扩展语法高亮 crate：`SyntaxProvider` / `SyntaxRegistry` 支持按文件名注册语言提供者（锁中毒可恢复），共享工作线程池限制为 2–4 个线程并按时间/数量批发布 UTF-16 token 到只增缓存，任务可取消；每个页面复用同一个最新任务槽位，连续编辑/翻页会直接替换旧任务文本而不会在队列累积空槽位；provider panic 会被捕获并标记 complete，避免前端无限轮询；达到 span 上限时返回 `truncated` 标记。界面只查询可见范围缓存并负责着色，不执行分词。文本编辑器只启动并保留当前页的高亮缓存，切换页面时释放其它页面缓存，避免大文件累积 token 内存。编辑器与终端共用 `rsterm-highlight::SyntaxPalette` 的深浅配色，经 `BootstrapData` / 编辑器 IPC 握手下发，Flutter 不再保存硬编码颜色表。
- `rsterm-terminal` 负责字节流解析、屏幕缓冲、滚动区、选择、主题颜色覆盖与 OSC 序列统一分发（`screen/osc.rs`），支持标题、颜色查询/设置/重置、OSC 7/8/52/133/633 等；DCS 仅响应 xterm XTGETTCAP `DCS +` 能力查询与 DECRQSS `DCS $ q`，忽略 vim 等应用的私有 DCS 探测（被忽略的 DCS 不触发分发）；CSI 分派按 intermediate/private 前缀严格隔离，支持冒号子参数 SGR（真彩色、下划线样式/颜色）、隐藏/上划线、DECSTR/DECRQM/DECSCUSR/REP/CHT/CBT/HPA/TBC/IRM/LNM/1048/DECALN/标题栈、主/次设备属性、DSR/像素尺寸查询与 8 位 C1 控制。屏幕单元格（`Cell` 约 28 字节）保存基字符、字素簇表 ID、颜色、下划线颜色、链接 ID 与打包样式位；字素簇表在屏幕内去重并有上限，帧投影携带可见簇表供 Flutter/Web 绘制、选区复制与搜索使用。OSC 支持标题/颜色/工作区/OSC 8/52/133/633、OSC 9/777/99 通知、OSC 22 指针形状；OSC 133 按 A 提示符开始、B 提示符结束、C 命令执行、D 命令结束更新语义状态，`P;Cwd=` 同步 cwd，并修正 PowerShell/cmd 提示符顺序。DEC 同步更新（`CSI ?2026h`..`CSI ?2026l`）在终端层按完整帧缓冲后再提交，避免 TUI 半帧重绘暴露中间光标位置。OSC 8 链接按单元格记录 URI，终端帧投影可见链接范围；OSC 52 剪贴板写入与多行粘贴在 Flutter 侧按偏好设置决定是否先向用户确认（设置 → 终端 → 终端行为，默认开启；关闭时直接复制或粘贴）。终端搜索由 `rsterm-session-core::search_screen` 扫描滚动缓冲与可见行，支持大小写敏感、匹配高亮与上一个/下一个跳转；搜索栏由右上角菜单（仅终端窗口显示）或 `Ctrl+Shift+F` 勾选悬浮显示，关闭按钮或取消勾选后隐藏。
- 终端自动着色同样在 Rust 终端核心完成（`screen/auto_color.rs`）：可见行内容变化后先标记脏行，由 tick worker 在会话锁外按行快照分词，可识别 `//`、`/* */` 注释、`"..."`/`'...'`/`` `...` `` 字符串、数字、日志级别关键词（`ERROR/FAIL/FATAL/PANIC...`、`WARN/TIMEOUT/RETRY`、`SUCCESS/OK/PASS`、`INFO/NOTICE/LOG`、`DEBUG/TRACE`，不区分大小写）、括号与常见操作符。分词结果以 `AutoColor` 类别存入符合条件（默认前景色、非反显、非宽字符续位、非空白）的单元格，行为类似 ANSI 前景色属性；显式 ANSI 颜色不覆盖。仅当设置开启时写入主屏幕的新输出参与着色：开启前的已有行不回算，改写/擦除会清理旧类别；备用屏幕（vim/top/htop 等 TUI）完全跳过自动着色，退出后恢复主屏幕已存类别。可见行与滚动缓冲逻辑行都携带待处理标记，滚入滚动缓冲、重排拆分/合并时标记随行迁移，由后续 worker 分词并更新视觉缓存；关闭开关只清除待处理标记而不触发正则分词。帧投影根据当前终端背景亮度（遵循 OSC 11 背景覆盖）从共享 `SyntaxPalette` 解析最终 `fg`；设置 → 终端中的开关不再触发分词，Flutter 只按帧的 `fg` 绘制，不再进行分词或持有自动着色缓存。规则按物理行独立匹配，跨行注释/字符串不会跨行延续。
- 文件管理会话与侧栏目录缓存只保留规范列表和可见索引，避免筛选视图重复保存条目字符串；帧行缓存、帧 DTO 与 Web 预序列化缓存均提供估算字节供诊断汇总。终端帧投影与内存细节：`Engine` 在每个会话的 `TerminalEntry` 中缓存共享 `Arc<TerminalFrame>`，仅以影响帧的会话 `frame_revision`（终端输出、滚动、resize、切换端口、profile palette/bold-is-bright 变化、全局自动着色开关）失效；`TerminalFrame.revision` 使用该会话自己的 `frame_revision`。metrics `Status` 等监控事件只推进 `SessionMetrics::revision`（监控数据域），不触发 `changed_ids`/`sessions_dirty`/帧缓存刷新；`save_prefs` 仅在 `terminal_auto_highlight` 实际变化时推进所有终端，profile 保存/删除/默认切换只失效解析后 frame 相关设置变化的会话。Web 服务端通过 `server_support::terminal_frame_if_changed` 按 revision 跳过未变化会话，不克隆/编码整帧；Web 紧凑帧以 `Arc<RawValue>` 缓存预序列化 JSON，按编码后字节记账（默认 32 MiB）并按 `webPoll` 访问时间 LRU 淘汰，`webPoll` 按客户端只克隆共享引用。Flutter Web 列式解码使用 `Uint32List` 持有 `codes/fgs/bgs/flags`，绘制通过列访问器读取，只有兼容性 `cells[index]` 访问才按需构造 `TerminalCellData`。`terminal_frame` 不再在取帧路径同步刷新待处理脏行，脏行由 tick worker 处理。滚动缓冲只持久保存逻辑行与 `visual_starts` 前缀行号/行数，视觉行在帧投影/选择/搜索需要时通过 `layout_logical_segment_at` 按需物化并裁掉尾部空白（不再保存第二份全量 `visual_cache`）；`visual_starts` 使用带基址偏移的 `VecDeque` 使最旧行裁剪为 O(1)，滚动缓冲行回收复用被滚出行的存储，自动着色待处理逻辑行 ID 使用 `BTreeSet`，避免大量极短行（如 `yes`）输出时出现二次复杂度搬移/队列扫描；滚动缓冲严格保留 Profile `scrollback_lines` 设置的可回看行数，不增加字节上限，按逻辑单元格估算的字节数仅用于 `memory_report` 诊断。隐藏终端在帧请求窗口过期后释放发布帧、内部帧缓存与 `FrameRowCache`。屏幕单元格（`Cell`）样式/自动着色类别/宽字符续位打包进 32 位 meta 字段，`Cell` 约 28 字节（含字素簇 ID 与下划线颜色）；主屏幕行仍保持完整 `cols` 布局以保证终端光标和擦除语义。`Engine::memory_diagnostics` 提供跨域结构化快照（终端滚动/图像/行帧缓存、文件列表/自动补全/编辑器页与搜索缓存、连接队列、会话明细与可选进程 RSS），`memory_report` 保留单行兼容摘要；Web `memoryDiagnostics` RPC 在同一快照上合并服务端帧/投影缓存计数，设置对话框具备二级页面叠层（头部返回按钮、窄屏隐藏底栏），关于页“内存诊断”二级页面与 Web 端展示同一 DTO，Flutter 侧再补充图像像素、字形与任务切换器缓存计数（见 [ADR-0017](adr/0017-memory-diagnostics-page.md)）。
- 终端图形与 BiDi：`rsterm-terminal` 解析 Sixel（DCS `q`）、Kitty graphics（APC `G`，支持 PNG 直传/分片/显示/删除与回复）与 iTerm2 `OSC 1337` 内联 PNG，在 Rust 中解码/编码为 PNG；图像存入内容寻址的有界 `ImageStore`（相同 PNG 只保存一份），并由 Engine 全局 `ImageBudget` 约束所有会话/端口的图像总字节（默认 8 MiB），超限按 LRU 淘汰并 GC；放置锚定当前屏幕单元格或滚动缓冲逻辑行/逻辑单元格，随滚动区、IL/DL、ED/EL、备用屏幕与 resize reflow 移动、转换或清理，部分可见多行图像裁剪绘制、重新可见时恢复，部分擦除按矩形相交移除。帧 DTO/Web 紧凑帧只携带图像放置、内容 id 与可为负的视口相对行/尺寸，不再携带 PNG 字节；原生 `terminal_image_async`、兼容 Web `terminalImage` RPC 与 `GET /api/terminal-image`（认证、ETag/304、immutable 缓存头）按内容 id 返回 PNG；Flutter 按内容 id 缓存解码图像、在无引用/会话切换/在途取消时释放，并以全局 `TerminalImagePixelBudget` 限制解码像素总量（超限时缩小目标宽度或重试），帧 DTO 不克隆图像字节（见 [ADR-0014](adr/0014-image-store-and-logical-anchors.md)）。双方向文本由 `screen/bidi.rs` 以单元格为粒度运行 `unicode-bidi`，在帧中为含 RTL 的可见行提供 `bidiRows`（视觉↔逻辑列映射与视觉顺序 level runs），光标视觉列由同一布局计算；Flutter 按 run 顺序/方向与样式段整段使用 `TextPainter` 排版整形，鼠标/触摸命中先经映射转为逻辑列后再用于选区/词选/链接，鼠标上报仍用原始视觉网格坐标；选区、矩形选区、搜索与链接高亮通过映射转换为视觉矩形；复制/搜索仍使用 Rust 逻辑缓冲区（见 [ADR-0013](adr/0013-bidi-visual-logical-mapping.md)）。终端输入协议：鼠标模式区分点击/拖动/移动与 `1004` 焦点上报，编码支持 X10/UTF-8(`1005`)/SGR(`1006`)/urxvt(`1015`)/SGR 像素(`1016`)，悬停移动、中键/右键与修饰键经 `sendMouse` 转发；应用捕获鼠标时右键交给应用，`Shift+右键` 与未捕获时的右键一致弹出终端区域菜单，`Shift+左键拖动` 优先本地选择。键盘支持 `modifyOtherKeys`、Kitty 键盘协议压栈/弹栈/查询、应用小键盘与 F13–F24；终端帧暴露鼠标模式/编码、焦点上报、应用小键盘、键盘协议状态、光标形状/指针形状与通知字段，Flutter 侧按帧状态编码输入、绘制光标/下划线/隐藏与通知提示。终端帧缓存上下文包含字素表 epoch，帧投影还生成纯文本 URL 链接；`setTerminalCellPixels` 将实际单元格像素尺寸同步到终端用于 `CSI 14/16 t` 查询。
- 虚拟键盘（`VirtualKeyboardPanel`）保持为无业务编码的纯 UI 层，仅通过原有 `onSpecialKey`/`onText` 与 `TerminalInputController` 交互；内部使用紧凑的工具栏、全键盘/功能键布局、符号层与可横向滚动的 F1–F12 功能键条，字母键与 Shift/删除等功能键保持接近的宽度比例（约 1:1.25），避免功能键挤压整排按键；功能键布局移除空格/回车并压缩为三行，顶栏整合模式切换、F1–F12（宽屏均分、窄屏横向滚动）与右侧收起按钮，Esc/Tab 分居两行最左，Ctrl/Alt/Shift 与退格位于底行，方向键跨两行排列为倒 T；全键盘顶栏同样承载可横向滚动的常用功能键（方向键、Home/End、PgUp/PgDn、Ins/Del、F1–F12），顶部功能键条统一用 ScrollController 支持触摸/鼠标拖动与滚轮横向滚动，Ctrl/Alt 移入底部并压缩空格宽度，退格键统一使用矢量图标；`KeyboardMode`、新 Profile 与 `VirtualKeyboardPanel` 默认均为功能键布局，schema v8 将旧数据库中的默认 Profile 从全键盘迁移为功能键，非默认 Profile 保留用户设置。移动端/触摸模式打开全键盘布局时，`TerminalSurface.suppressSystemIme` 会关闭并抑制系统 IME（点击终端不会弹出系统软键盘）；切换到功能键布局时通过布局变更回调恢复系统输入法，关闭虚拟键盘后下次点击终端恢复正常行为。物理键盘事件仍由 `TerminalInputController` 直接编码发送，不依赖系统 IME 是否附着，因此全键盘模式下外部物理键盘的字符、退格、方向键和修饰键仍可用；桌面默认指针模式不启用该抑制，物理键盘与中文 IME 行为保持不变。
- 终端底部监视条（`TerminalStatusBar`）与终端页面未覆盖区域在浅色和深色应用主题下都直接跟随当前终端 Profile 的 `theme.bg`/`theme.fg`（不依赖 Material surface 容器色），监视条横向铺满终端面板，并按终端配色亮度选择对应的指标强调色。
- Android 渲染稳定性：`AndroidManifest.xml` 显式设置 `io.flutter.embedding.android.EnableImpeller=false`（使用 Skia 渲染路径），同时全局主题统一使用 `InkRipple.splashFactory`，规避部分 Android GPU/Impeller 组合在设置通用页出现的图层/着色器花屏；在设备上重新验证 Impeller 前不得移除该回退。
- `rsterm-connection` 对上层只暴露统一的 `ConnectionHandle`（`ConnOut` 输入、`ConnIn` 输出）：
  - `local`：本地 PTY；Unix 下 PTY master 在子进程退出后返回 `EIO` 时按正常 `Closed` 处理，并同样触发运行时唤醒。所有连接线程到 Engine 的输出事件经有界 `sync_channel`（32 事件）发送，消费者落后时读取线程阻塞形成背压而不丢弃终端字节；sender/receiver 的原子计数提供队列容量、当前事件/字节与峰值快照供内存诊断使用；PTY 单次 burst 上限 64 KiB，SSH 内部 SFTP/输出桥接使用有界 Tokio channel。
  - `local`（续）：`ConnectionHandle` 的预算内 drain 与 pending 顺序队列保持现有行为；`ConnIn` 状态/端口事件与数据共享同一有界队列。
  - `ssh`：`russh` PTY + 单连接复用 SFTP + 状态 agent；每个 SSH 连接使用 2-worker Tokio runtime，将连接读循环与共享 SFTP/端口转发异步任务在运行时层面隔离；终端字节收集对首个数据块直接移动所有权，后续块追加，减少每 tick 的无谓复制。远端 shell 通道收到 `ExitStatus`/`ExitSignal`/`Eof`/`Close` 结束时先在会话状态中发布 `Closed`（异常断链为 `Lost`）并唤醒 tick，再执行网络/SFTP 清理，避免退出后的清理等待导致会话长时间不结束；SFTP `Shutdown` 与退出清理对后台任务执行 `abort_all` 并设置短超时上限，agent/SFTP 文件清理、通道关闭与断连同样带超时，卡住的后台任务不会阻塞 SSH 主循环或会话关闭；自动关闭会话与手动关闭共用同一套资源清理（编辑监视器、打开任务、临时目录与输入路由）。认证由 `ssh_auth.rs` 处理，按配置私钥 → SSH agent（`SSH_AUTH_SOCK`，Windows 为 OpenSSH 命名管道）→ 默认密钥/环境密码（仅 legacy）→ 密码 → keyboard-interactive → none 顺序尝试。终端与 SFTP 客户端连接时均通过 `host_keys.rs` 校验 `~/.ssh/known_hosts`（可用 `RSTERM_KNOWN_HOSTS` 覆盖；Android 使用应用数据目录下的 `.ssh/known_hosts`）：未知主机需用户在 UI 确认 SHA256 指纹后才持久化，已知主机密钥变更直接拒绝并返回含指纹的风险错误；写入时创建 `.ssh`（0700）与 `known_hosts`（0600），持有文件锁并同步追加。`ssh_config.rs` 解析 `~/.ssh/config` 的具体 Host 条目（HostName/User/Port/IdentityFile/ProxyJump），由 Engine 批量导入连接与未加密密钥。SSH 连接现在会实际建立 ProxyJump 跳板链（支持逗号分隔多级跳板，跳板可为已保存连接名或 `[user@]host[:port]`），并通过同一连接执行本地转发（`-L`）、远程转发（`-R`）与本地 SOCKS5 动态转发（`-D`）；转发配置随连接持久化并在连接编辑器中管理。
  - `sftp_mux` / `sftp_endpoint`：在一条 SSH 连接上复用 SFTP 通道，供文件面板、传输和状态脚本上传；Windows 拖出直写按流保存持久顺序读文件句柄，复用底层 SFTP 预读流水线并在关闭/会话结束时释放。
  - `serial`、`ble`：串口与 BLE UART，统一映射到端口/数据事件。
  - `shell_integration/` 按 shell 分模块生成 bash/zsh/fish/POSIX sh-dash-ksh/tcsh/xonsh/nu/PowerShell/cmd 启动计划（`ShellKind` + 本地/SSH 启动计划），避免本地与远程各自重复分支（避免污染历史与 PTY 回显）；POSIX sh/dash/ksh 通过 `$ENV` 加载临时提示符脚本并恢复用户原 `$ENV`，仅提供提示符/完成标记（无通用 preexec 钩子）；csh/tcsh 使用临时 HOME `.tcshrc` shim 并在脚本内恢复原 HOME；xonsh 通过额外 `--rc` 并显式加载用户默认 rc；nushell 通过额外 `--config` 加载用户配置（best-effort）；旧版 fish 检测到不支持 `-C` 时回退普通登录 shell；SSH POSIX 探测失败后探测 Windows OpenSSH（`cmd.exe`/PowerShell），使用 UTF-16LE Base64 `-EncodedCommand` 或 cmd `PROMPT`；Windows 本地 PowerShell/pwsh 通过 `-NoExit -Command` 加载临时提示符钩子，cmd 通过 `PROMPT` 做 best-effort OSC 7/133 注入，不修改用户 profile；zsh 的 `.zshenv`/`.zprofile`/`.zshrc` shim 在加载用户文件时使用并保存用户原始 `ZDOTDIR`，启动文件之间仅以非导出 shell 变量传递临时 shim 路径，最终在提示符返回前恢复/取消导出 `ZDOTDIR`，避免安装器和子进程把环境变量写入临时目录，并兼容自定义 `ZDOTDIR`；fish 使用 `fish -l -C "source <integration.fish>"` 在用户 config 加载后包装 `fish_prompt` 并注册 `fish_preexec` 事件，不修改配置目录；PowerShell 在 PSReadLine 可用时通过回车键钩子发出命令开始标记。bash/zsh/fish/POSIX sh/xonsh 的 `tmux` shell 函数把 `default-command` 设为指向私有运行时 helper 的短命令；`shell_integration/runtime.rs` 在 `$XDG_RUNTIME_DIR/rsterm`（否则临时目录下按 uid 隔离）维护 `shell-integration/v1/tmux/<kind>/<key>` 私有目录（0700/0600、内容寻址、原子写入、拒绝符号链接并清理旧版本），稳定脚本、`entry.sh` 与带 `cksum`/大小清单的 `manifest.json` 安装在私有目录，wrapper 启动时校验集成文件完整性并动态读取 `ZDOTDIR`/`ENV`/HOME，文件缺失、损坏或被修改时回退普通登录 shell；`default-command` 入口在 `entry.sh` 本身缺失时也直接回退登录 shell；关闭会话只清理会话级临时脚本，不删除运行时 helper，因此 detached tmux server 之后新建窗格仍保持集成。远端 SSH 在 SFTP 可用时探测同一私有运行时根并上传/设置权限稳定 helper（失败回退会话级），见 [ADR-0015](adr/0015-persistent-shell-integration-runtime.md)。本地会话级临时脚本/目录随 PTY 读取线程结束清理，远端会话级临时文件随会话关闭清理。远程状态由 `rsterm-remote` 的 POSIX agent 提供。主机指标侧，本地采样与远端 agent 统一按真实块设备/文件系统收集磁盘（覆盖 LVM `/dev/mapper`、`/dev/dm-*`、LUKS、分区等，排除伪文件系统与重复设备，最多 64 个挂载点），磁盘数据每 60 秒采样一次，CPU/内存/网络速率约每秒采样；性能曲线只保留最近 60 秒滚动历史，监视页只渲染这一分钟历史曲线、网络双曲线与扁平磁盘列表，底部监视栏同步显示网络与可滚动的全部磁盘占用。
- Flutter 终端 `TerminalSurface` 使用自定义 `CustomPainter` 绘制屏幕格，`terminal_glyph_layout.dart` 按自然字形比例在单元格内居中、仅压缩超宽字形（避免 CJK 被横向拉扁）；字形 `TextPainter` 缓存使用带权重的 LRU（最多 1024 项/约 1M 权重，字体切换时清理）；任务切换器只在打开时按需加载会话帧并在关闭时释放完整帧快照，不常驻所有会话网格；终端输入通过 `send_bytes` / `send_text` 发送。帧投影由 Rust 解析 ANSI 色与已存储的自动着色类别后直接给出每格最终 `fg`（flags bit 8 仍标记默认前景色来源），Flutter 只按 `fg` 绘制、不参与自动着色计算；终端快捷操作支持搜索结果 `F3`/`Shift+F3` 与回滚翻页 `Shift+PageUp`/`Shift+PageDown`。Web/桌面选区文本与复制统一由 Rust `selectionText` 生成（Web bridge 通过异步 RPC 调用，UI 复制等待结果并在失败时提示），软换行、宽字符/续位、尾随空白与滚动缓冲区语义一致。桌面 Windows/Linux/macOS 与 Web 通过 `TextInputClient` 接入系统输入法，Android 使用同一 IME 通道弹出软键盘；Windows 等桌面平台显示未提交预输入浮层：可定位终端光标时跟随光标单元格，否则回退到终端中央；同步发送终端表面的尺寸与根变换矩阵，并把 IME 组合/光标矩形更新到相同锚点（预输入开始时强制刷新），让 Linux GTK 与 Windows IME 候选窗跟随光标而不是停在左上角；预输入浮层按光标位置排列：光标在终端上半区时紧贴光标下方显示，原生 IME 候选窗按浮层下沿锚定到外侧；光标在下半区时在光标上方预留较小候选区，候选窗同样按浮层下沿锚定，落在浮层与光标之间（从上到下为浮层、候选窗、光标）。水平方向随光标移动并在左右边缘内自动回退，避免终端顶部/底部及边缘处互相遮挡。滚轮在鼠标上报模式下按指针所在单元格发送 SGR 滚轮事件，备用屏幕方向与常规滚动统一由 `terminal_surface_gestures.dart` 处理。快捷键由 `app_shortcuts.dart` 按全局/终端/文件/编辑器作用域统一分发，自动重复事件会被消费而不重复触发；终端硬件按键、虚拟键盘输入与 IME 输入由 `terminal_input.dart` 的 `TerminalInputController` 统一路由（平台差异、AltGr/修饰键判断、隐藏输入缓冲同步与重置），按键编码支持 AltGr、数字键盘、Shift 字符和带修饰键的导航/功能键，虚拟键盘的特殊键与文本同样经过该路由并应用粘滞修饰键。屏幕模型按显示列处理 BS/CUB/CUF，宽字符删除与行擦除会同步清理其两列，避免 CJK 宽字符光标错位。zsh 行编辑兼容逻辑（延迟 CR、连续 CRLF 合并等）仅用于 POSIX 风格 shell；本地 Windows 的 cmd/PowerShell 关闭这些启发式，按标准 VT CR/LF 语义解析 ConPTY 输出以保证 Tab 补全重绘位置正确。

### 2.3 文件管理器与文本编辑器

- 文件面板状态由 `rsterm-session-core` 的 `FileManagerSession` / `FilePaneState` / `FileTransferState` 管理。本地双栏使用本地文件系统，SSH 模式为远端 + 本地双栏；目录枚举、排序、筛选、递归搜索与分栏缓存均在 Rust 侧完成。本地栏与侧边栏文件缓存的目录枚举/磁盘容量查询在后台线程执行，结果由随后 tick 提交；独立文件管理器的 SFTP 客户端与终端复用连接一样挂接 `RepaintNotifier` 唤醒，并在每次刷新后清除合并标记以允许下一次到达事件立即唤醒。网格视图按 `GridView.builder` 实际构建的可见/邻近目录发起预览，经 `filesPreviewChildren` 一次批量返回（单批最多 12 个路径、每个最多 8 个名称与准确总数，远端 SFTP 最多 2 路并发）；前端预算本地最多 6 个目录、远端最多 2 个并延迟触发，导航/刷新递增 epoch 忽略过期结果及取消定时器。
- 传输队列在后台线程执行本地复制/移动、SFTP 上传/下载与远端重命名，通过 `TransferSnapshot` 投影到 UI；冲突策略（`skip` / `rename` / `overwrite`）由调用方指定。上传/下载通过同目录 `.rsterm-part` 临时文件记录已写字节，重试时按文件偏移续写并在完成后原子重命名为目标文件；重试沿用作业务保存的源→目标映射。多文件任务及目录子项支持最多 4 路并发，SFTP 工作线程并发调度请求，进度快照使用并发安全的文件进度 token。文件删除/重命名等操作在 Engine 集中处理失败原因：原始 SFTP/IO 错误连同路径写入日志，返回 UI 的仅为简短原因概述（权限、非空、已存在、占用、服务不可用等）；SFTP 目录删除递归清理子项且不跟随符号链接。侧边栏与双栏文件面板共享同一套右键/触摸菜单和路径编辑交互规则（指针模式右键锚定菜单、触摸模式长按底部面板，路径栏双击编辑并可复制当前路径）。
- 文件操作与路径安全：本地目录复制在目标不存在时先写入同目录私有暂存目录并在成功后原子重命名，失败/取消会删除暂存目录而不留下半成品；远程导入/粘贴的目标名称和远程拖放目标统一经过单段名校验，拒绝遍历、分隔符与无效字符。打开任务全局并发上限为 8（超出返回明确错误），连续 3 分钟没有进展的任务会被标记超时、请求取消并由后续 tick 回收，持续有进度的大文件打开不受总时长限制；已完成任务按完成时间保留 5 分钟供 UI 取用（不按创建时间淘汰长时间运行的完成结果），迟到的完成结果会清理临时目录；编辑外部修改监视的本地/远端元数据检查都放到后台线程并限制并发检查数（最多 8），外部打开文件的本地修改探测在会话语义锁外完成后提交基线更新，避免打开大量文档或慢目录阻塞 tick 或堆积线程。SFTP 桥接只约束单个协议请求（`sftp.set_timeout` 与连接/认证建立超时），不再对整次上传、下载、文本读写或目录统计设置固定总时长；持续有进度的传输只会在用户取消、连接关闭或单请求失败时中止。Web 服务端读取请求头/请求体使用 30 秒空闲超时（每次有数据到达即重置），慢速但持续推进的上传不会被总时长截断；独立编辑器 IPC 与 Web RPC 客户端也不对慢速保存/重载施加固定 120 秒总超时。外部拖放：Flutter 的 `DropRegion`/`DropItem` 在 `onPerformDrop` 返回前完成原生数据读取（Windows OLE drop 生命周期要求），再调用 `files_import_external` / `terminal_files_import_external` 进入传输队列。Windows 向外拖出在 `CF_HDROP` 之外补充 `Shell IDList Array`（CIDA）与 `Preferred DropEffect`，路径统一规范为反斜杠绝对路径；远端文件拖出的临时目录不在拖拽会话结束时立即删除，而是随所属来源会话关闭清理，切换当前会话或销毁文件页面不会删除它；若目标程序仍在该目录内异步复制，关闭来源会话会删除该会话的临时目录并中断复制。
- Windows 远端文件拖出直写：Windows 上拖出普通远端文件时优先通过 OLE 虚拟文件（`CFSTR_FILEDESCRIPTOR`/`CFSTR_FILECONTENTS`）按需从 SFTP 拉取 1 MiB 块写入目标程序，由目标直接落盘，不在应用临时目录先生成完整副本；Engine 以 `files_drag_stream_read` / `files_drag_stream_close` 管理按会话登记的有界流句柄，底层 SFTP 按流持久打开顺序读文件（`OpenReadStream`/`ReadStream`/`CloseReadStream`，单块上限 1 MiB）并复用 `russh-sftp` 预读流水线，目标取消、读取错误与关闭会话会释放句柄；Web 服务端禁用该直写路径。Dart 侧将 SFTP 读到的 1 MiB 块切成 16 KiB 小片写入原生虚拟文件 sink，并在片间让出事件循环，避免原生 sink 的同步拷贝/临时文件写入长时间阻塞 Flutter UI isolate 或无法取消；直写路径不依赖临时目录，但关闭来源会话仍会终止其 SFTP 连接并中断仍在读取的目标复制；Linux、远端目录或无法直写的场景回退到临时目录物化，回退临时目录随所属来源会话关闭清理，页面切换/销毁不清理；复制尚未完成时关闭来源会话同样会中断目标复制（见 [ADR-0011](adr/0011-windows-file-drag-direct-stream.md)）。
- 文件操作边界：`rsterm_fs::validate_relative_path` / `validate_entry_name` 统一拒绝空路径、NUL、绝对路径和 `.`/`..` 穿越；文件管理创建/重命名/删除/剪贴板/粘贴、侧栏文件操作与文件打开源解析均校验 UI/Web 传入名称，符号链接打开按解析后的真实目标处理；递归复制本地目录时拒绝跟随符号链接目录环路。
- 系统文件剪贴板通过 `super_clipboard` 桥接，Windows 使用 `Preferred DropEffect` 标记复制/剪切；内部剪贴板仍由 Rust 保存。
- 文本编辑器采用 Rust 页式工作副本：打开文本文件（上限 200 MiB）后按 2 MiB 分页保存于 `TextEditState`，超长行（>256 KiB）按安全边界切分避免不可断段落；页面读取、增量 UTF-16 编辑（`filesTextApplyEdit`）、保存与冲突检测由 Engine 提供，保存时拼接所有页；旧的 `filesTextUpdatePage` 仅保留兼容用途。
- 搜索在 Rust 侧执行正则/字面量、大小写与全词匹配；结果位置按紧凑结构缓存（最多缓存 20 万条匹配前缀，编辑页或重载时失效），翻页复用缓存，行预览按返回窗口按需生成。当前页搜索高亮由 Rust `files_text_search_highlights` 使用与搜索相同的 `regex` 构造与选项计算并返回裁剪到可见区间的 UTF-16 span；Flutter 只绘制，不再用 Dart/JS `RegExp` 重算或回溯，内联标志/非法表达式语义与后端一致。
- Flutter `TextEditorDocument` 负责页面导航、搜索侧栏与状态栏；大页面（>64 KiB）无论是否开启自动换行都采用虚拟化视图：完整页文本保存在文档状态中，仅将当前滚动位置附近的行窗口挂载到 `TextField`，换行模式按折行行高定位窗口与行号，滚动、光标移动与搜索定位会切换窗口并在窗口变更时清理局部撤销历史；全选/复制/剪切等逻辑选区、IME 与保存仍覆盖完整页。页面级行指标由 `EditorPageMetrics` 增量维护：加载时扫描一次，之后每次编辑只扫描受影响行片段并局部更新 `lineStarts`/列宽计数；折行行数/行顶由 `EditorWrapMetrics` 按行缓存并用 Fenwick 树增量更新（仅在宽度/字号变更或换页时整页重算，长行才调用 `TextPainter`）。页面同步通过 `filesTextApplyEdits` 批量提交有界 UTF-16 编辑操作（start/end/replacement），Rust 页式工作副本在锁内原子顺序应用、一次性更新 newline/page revision 并返回紧凑指标；防抖/保存/翻页/重载前只 flush 待处理增量，不再回传整页字符串。`FileOpenData.pageRevision` 与 `TextPageData.revision` 在首次打开、编辑器快照/重连与重载路径中传递当前页 revision；`TextEditInner::replace_pages` 保持页 revision 跨重载单调递增（取旧最大值 +1），避免旧客户端在重载后通过过期 revision 校验。浏览器的 `filesTextApplyEdit(s)`、编辑器 IPC 与 Engine 均要求正整数 `expectedRevision`，旧 `filesTextUpdatePage` 入口已移除。语法高亮由 Rust `rsterm-highlight` crate 在共享后台线程池中异步完成，前端通过 `filesTextHighlight` 按可见字符范围增量获取 token span，并累计缓存已高亮范围：滚动/窗口切换不会清空既有缓存，页面修订变化或局部编辑只替换受影响范围，避免阻塞 GUI；请求槽在等待页同步前即占用，失败按有界退避重试，避免并发响应互相覆盖。Rust `filesTextLayout` 返回各页换行计数，页面内行号与总行数使用跨页全局编号，状态栏光标行号同步换算；文本保存与冲突检测仍在 Rust 拼接全部页面并写入。行号栏、滚动条、按行折行测量与页面布局由 Flutter 维护。集成编辑器面板与独立编辑器共用 `EditorShortcutLayer` 的编辑器快捷键作用域，标签切换、搜索侧栏关闭和编辑器收起后会恢复编辑区焦点。
- 独立编辑器进程通过 `EditorIpcServer`/`RemoteEditorClient` 以 JSON Lines 协议连接主进程，文档快照、分页、保存、搜索事件均走同一 Engine API 投影。Linux/macOS 通过仅监听回环的 TCP socket 和权限 600 的 endpoint 文件连接，服务端拒绝非回环来源并常量时间校验 token；Windows 使用继承的 stdin/stdout 管道，不开放 TCP 监听。关闭文档握手有界等待并记录超时与断连原因；关闭窗口/退出对编辑器 IPC 停止有上限保护，桌面窗口关闭超时后记录日志并调用平台退出兜底，避免界面看似无响应却无任何日志。

### 2.4 大文本编辑器架构与流畅性设计

文本编辑器针对“数百 MiB 日志/源码仍要像小文件一样流畅滚动”设计，核心原则是：**Rust 持有完整业务状态并承担重活，Flutter 只持有当前页面视图和很小的可视窗口；任何单帧工作都与文件总大小脱钩。** 当前实现通过 2 MiB 分页与虚拟窗口隔离总文件大小，编辑路径使用增量行指标/折行缓存、Rust 搜索高亮与增量 UTF-16 页面同步；Flutter 仍负责当前页文本工作副本与受影响行的折行 `TextPainter` 测量（按行缓存、仅编辑/宽度变化时局部重算），完整页面文本不会作为每键同步载荷传输。

#### 分层与职责

```text
Flutter TextEditorDocument
  ├─ 页面状态：当前页索引、全局行号、搜索侧栏、状态栏、滚动条
  ├─ 虚拟窗口：只把当前滚动位置附近约 240 行挂载到 TextField
  ├─ 行号/滚动：可见行二分定位、折行高度缓存、滚动条与窗口同步
  └─ 高亮显示：按可见范围请求并缓存 Rust 返回的 token
        │ flutter_rust_bridge / Web JSON-RPC / 独立编辑器 IPC
        ▼
Rust Engine + rsterm-session-core
  ├─ TextEditState：完整文件按 2 MiB 分页的工作副本（上限 200 MiB）
  ├─ filesTextPage / filesTextApplyEdit：按页读取与增量 UTF-16 编辑，保存时拼接
  ├─ filesTextLayout：每页换行计数，供前端换算跨页全局行号
  ├─ filesTextHighlight：按页查询增量语法 token，按页修订号失效
  └─ filesTextSearchHighlights：与搜索同语义的可见窗口高亮 span
        │
        ▼
rsterm-highlight crate
  ├─ SyntaxProvider / SyntaxRegistry：内置语言与可扩展提供者
  ├─ 共享工作线程池：使用全部可用 CPU 线程并支持取消
  └─ HighlightHandle：后台分词、按批发布 UTF-16 span、只增缓存
```

#### 数据流

1. **打开文件**：Rust 异步读取并校验文本文件，按 `TEXT_PAGE_BYTES = 2 MiB` 切页（超长行 >256 KiB 先按安全边界切开避免不可断段落），页文本、页修订号、页换行计数留在 Rust `TextEditInner`；只把第一页内容和页数返回 Flutter。Flutter 不会收到整份 200 MiB 文本。
2. **滚动**：Flutter 的 `SingleChildScrollView` 只根据整页总高度移动一个绝对定位的 `TextField` 窗口；滚动监听把滚动偏移映射到逻辑行号，只有可视区接近当前窗口边缘时才切换窗口文本，并前后保留约 32 行缓冲。普通滚动帧只更新滚动位置和行号绘制，不重新布局整页文本。
3. **高亮**：Rust 后台线程对当前页分词，边分词边把 span 放入该页只增缓存；Flutter 用 `filesTextHighlight` 查询当前窗口字符范围，后端只返回与该范围相交的 span 和 `complete` 标记。未完成时前端定时轮询补齐，颜色逐步出现，主线程不等待分词。
4. **编辑**：`TextField` 里的改动与页面工作副本做前缀/后缀差分，只更新受影响行的行/列/折行缓存与局部语法高亮 span；后台防抖队列只向 Rust 发送 `start/end/replacement` UTF-16 增量编辑（`filesTextApplyEdits` 批量接口；单条 `filesTextApplyEdit` 保留兼容），保存/搜索/翻页/重载前按顺序 flush 待处理增量；保存时仍由 Rust 拼接全部页并做冲突检测与原子写盘。
5. **翻页/定位**：翻页、搜索命中、全选/复制/剪切等逻辑操作都基于完整页字符串；切换窗口会清空该窗口局部撤销历史，避免把旧窗口的 undo 偏移误用到新窗口。光标行号、状态栏总行数、行号栏都通过 Rust `filesTextLayout` 的每页换行计数换算为全局编号。

#### 为什么流畅

- **渲染量与文件大小无关**：无论文件是 2 MiB 还是 200 MiB，挂载到 Flutter 的始终只有约 240 行（几十 KiB）；行号栏也是 `CustomPainter`，每帧只绘制可见的少数行号。滚动条的可滚动高度使用整页总高度，拖动时不会因为窗口切换而改变滚动范围。
- **慢速拖动滚动条精准**：虚拟化 `TextField` 内部仍有一个嵌套的垂直 `Scrollable`，它会发出自己的 `ScrollMetricsNotification`。外层滚动条只接受外层编辑视口（`depth == 1`）的垂直通知，避免内部窗口的零/短滚动范围把滚动条滑块误算成整条或跳变长度。
- **嵌套滚动不干扰主滚动**：内层 `TextField` 使用 `NeverScrollableScrollPhysics` 且窗口外内容不挂载；外层 `SingleChildScrollView` 是唯一交互滚动容器。滚动通知过滤后，慢速拖动或窗口切换时滑块长度保持稳定。
- **换行模式也虚拟化**：以 `>64 KiB` 为阈值，无论 `editorWordWrap` 是否开启都进入虚拟窗口；换行模式按行折行高度建立 `lineTops` 并用 Fenwick 前缀和/二分查找把滚动偏移映射到逻辑行。折行行数按逻辑行增量缓存，编辑只重测受影响行；宽度/字号变更或换页时全页重算一次，只有长行、宽字符或 Tab 行需要 `TextPainter` 精确测量，普通 ASCII 行用保守列宽估算。窗口顶部、高度、行号位置和滚动内容高度使用同一套 `lineTops`，因此折行后行号不漂移。
- **跨页全局行号且不重复**：Rust 维护每页 `\n` 计数，Flutter 计算 `pageStartLine` 与 `totalLines`；非末页以换行符结尾产生的末尾空行实际是下一页首行的起点，行号栏会跳过这个空行的编号，所以第一页末尾是 6740、第二页首行是 6741。
- **语法高亮不阻塞 UI**：分词、正则扫描、UTF-16 偏移换算都在 Rust 线程完成；`HighlightHandle` 每 1024 个 span 或约 8 ms 批量发布一次并让出线程，任务带取消标记，编辑/翻页后的旧任务会被丢弃。Flutter 对已获取 span 的区间替换和可见 token 提取都使用二分查找，避免滚动时扫描整页数万个 span。
- **内存受控，不盲目堆内存**：分页工作副本让 Rust 持有整份文件文本（200 MiB 文件约 200 MiB 常驻，加载切页峰值约 400 MiB）；高亮只启动并保留**当前页**缓存，`release_other_highlights` 在翻页时清掉其它页的 token 缓存，避免遍历 400 页后累积数百 MiB span。当前页高亮缓存上限 250000 span，和前端渲染上限一致，修复了 8000 span 截断导致长日志只着色前 426 行的问题。整体远低于单文件 1 GiB 的内存预算。
- **交互不触发全量工作**：滚动不会重新分词整页，不会重建整页 `TextField`，不会清空已经显示的高亮，也不会因为等待 Rust 返回而卡顿。编辑路径只扫描受影响行片段并局部更新行/列/折行缓存（2 MiB 页码测试中单键仅扫描数百 code unit），防抖后只发送增量 `start/end/replacement` 编辑，搜索高亮由 Rust 同语义正则计算；保存/翻页/重载前 flush 待处理增量，不再整页回写。
- **细节兜底**：窗口切换时保留逻辑选区、IME、全选/复制/剪切语义；滚动时若当前光标行靠近窗口边缘会重新居中窗口；`lineTops` 长度与行数不一致时行号绘制安全回退，避免布局异常崩溃；200 MiB 级日志场景有超过 8000 token、自动换行、跨页全局行号与滚动条通知过滤的回归测试。

#### 相关代码位置

- Rust：`crates/rsterm-highlight/src/{lib.rs,worker.rs,builtins.rs}`、`crates/rsterm-session-core/src/file_manager.rs`（`TextEditInner`）、`flutter/rust/src/api/engine/file_text.rs`、`file_text_editor.rs`、`open_files.rs`。
- Flutter：`flutter/lib/src/features/files/text_editor_dialog.dart`（文档状态与生命周期）、`text_editor_virtual.dart`（虚拟窗口与滚动同步）、`text_editor_layout.dart`（编辑器/行号/滚动条布局）、`text_editor_line_numbers.dart`（行号绘制与跨页边界编号）、`text_editor_highlight.dart`（高亮缓存与增量同步）、`text_editor_actions.dart`（页面/搜索/保存/光标与行号换算）、`syntax/highlighting_text_controller.dart`（token 渲染）。

### 2.5 持久化与日志

- 主应用启动时通过 `rsterm-data` 的 `InstanceLock` 持有配置目录下的 `app.instance.lock`（跨进程独占文件锁）；检测到已有主应用实例时 `acquireAppInstanceLock` 返回错误并拒绝进入主界面，独立编辑器进程与 `rsterm-server` 不获取该主窗口锁。
- `rsterm-data` 用 SQLite 持久化连接、用户、SSH 密钥、终端配置、偏好与命令；支持数据库加密（`db_security.rs`）：随机数据密钥由用户口令经 Argon2id 派生的 KEK 包装，数据库以 AES-256-GCM 整体加密保存。自动解锁使用的权限受限 `db.key` 与数据库同目录，威胁模型依赖本机账户/文件权限隔离；如不需要自动解锁可后续提供关闭选项。未开启数据库加密时，连接/用户/SSH 密钥凭据仅保存在本地数据库（系统 keyring 后端仍待接入）。启动时创建/校验应用配置目录并将 Unix 权限收紧为 0700，目录创建失败或元数据/加密库解锁失败时 fail-closed 阻止写入而不覆盖原库；启用数据库加密先原子写入元数据与自动解锁密钥再替换数据库（中途失败清理安全文件并保留明文库可用），关闭加密先写回明文再删除元数据（残留未使用的 key 删除失败只记日志）；修改按当前实现整体序列化并原子写盘，`write_atomic` 在重命名前后执行文件与目录 `sync_all` 并保持私有文件/目录权限；`Persist::batch` 在单个 savepoint 内合并多实体变更，只做一次序列化/加密/落盘并在失败时回滚，旧 SSH 密钥迁移已使用批量写入。启动成功且初始落盘完成后会清理旧的 `app.db.bak-*` 迁移备份，避免历史凭据残留在配置目录。
- 凭据安全：`ConnectionData` / `UserData` 的密码字段只作为客户端显式输入，持久化到 UI 的 DTO 始终为 `None` 并仅携带 `has_*_password`；连接/用户/SSH 密钥/密钥记录等敏感类型的 `Debug` 输出已脱敏，内存中的 SSH 凭据、密钥材料和数据库数据密钥使用 `zeroize`/`Zeroizing` 清理。
- `rsterm-config` 定义默认偏好、主题、终端配置；`theme_import.rs` 解析 iTerm2 `.itermcolors` 与 Windows Terminal JSON 主题文件，Engine 的配置编辑器可将其应用到当前 profile；字体导入会校验 `.ttf/.otf/.ttc` 并复制到配置目录 `fonts/`。`VERSION` 为唯一版本源，`scripts/set-version.sh` 同步 `Cargo.toml`、Flutter pubspec 等。
- `rsterm-logging` 统一处理 Rust 与 Flutter 日志转发、轮转与保留，并提供 `active_log_path` / `redact_diagnostic_secrets` / `read_redacted_log_tail` 作为路径、尾部截断与脱敏的单一事实源。Engine 通过 `diagnostics_log_path` / `diagnostics_log_tail` 暴露，BridgeContract 对应 `diagnosticsLogPath` / `diagnosticsLogTail`，经 Web RPC 与编辑器 IPC 传递；Flutter 诊断/关于页只展示 RPC 返回的解析路径与已脱敏摘录（不再保留 Dart 路径/脱敏/日志读取副本或二次脱敏）。Web 诊断通过认证 RPC 请求服务端已脱敏日志摘录，关于页与导出使用同一服务端路径；Web 服务端同样复用该日志初始化。

## 3. Flutter 应用结构

- 入口：`flutter/lib/main.dart`（桌面/移动，`--editor` 进入独立编辑器模式；普通主窗口启动在数据库/界面初始化前获取单实例锁，失败时显示启动错误页并拒绝启动）与 `flutter/lib/main_web.dart`（Web，加载本地 CJK 字体后启动共享应用）。
- `lib/src/app/`：
  - `app_controller*.dart`：控制器按职责拆分为偏好、会话、编辑器、文件等扩展；只保存 UI 派生状态。`update_checker.dart` 查询 GitHub 最新稳定发布版本，启动后以非侵入式提示展示，关于页可手动检查并打开发布页，不自动下载。
  - `bridge_io.dart` / `bridge_web.dart`：分别实现共享抽象 `BridgeContract`，由 analyzer 校验两端方法签名一致；`web_json_codec.dart` 由 `scripts/generate_web_codec.py` 从 `flutter/rust/src/api/types.rs` 生成，CI 使用 `--check` 防止漂移。
  - `shell*.dart` / `shell/`：主壳、侧栏、任务切换动画、标题栏与菜单；任务切换器打开时自动将当前会话卡片居中，`app.toggleTaskSwitcher`（默认 `Ctrl+Shift+P`）可配置或清空。`SessionInfo` 提供结构化身份字段：`name` 为稳定会话名，`host` 为可选 SSH 主机/IP（来自连接配置的 `ssh_host`，不读取操作系统主机名或远端终端 OSC 标题），`activity` 为前台命令或非空闲 OSC 标题，`label` 保留旧版动态标签兼容。侧边栏活动页、任务切换器和标题栏第一行显示稳定身份：已填写名称时为 `名称(IP)`，未填写名称的 SSH 会话为 `username@host`（不重复附加主机）；第二行空闲显示工作路径、忙时显示活动名称；空闲/活动判定与 `tab_label()` 共用 Rust 的前台命令与非主机标题规则（串口/BLE 无活动名，空闲回退连接名；本地/SSH 空闲回退 `user@host`）。保存连接的名称允许留空，连接列表与最近连接同样由前端投影回退身份（SSH 为 `username@host`，本地为本地终端，串口/BLE 为端口/设备名），编辑连接时仍可补填名称。
  - `theme.dart` / `platform_info_*.dart`：跨平台主题与平台能力；Web 使用内置 `RsCjkFallback` 字体回退。
  - `editor_app.dart` / `editor_ipc*.dart` / `editor_chrome.dart` / `editor_title_bar.dart`：独立编辑器进程与 Web `/editor` 页面。
- `lib/src/features/`：
  - `terminal/`：终端表面绘制、输入法、手势、虚拟键盘、状态栏、字体加载、搜索栏、OSC 8 链接确认，以及受全局偏好控制的 OSC 52 剪贴板写入确认与多行粘贴确认。
  - `files/`：双栏文件管理、拖放、系统剪贴板、传输面板、页式文本编辑器（仅渲染 Rust 返回的语法 token）与搜索。
  - `connections/`、`commands/`、`home/`、`monitor/`、`settings/`：连接编辑与 `~/.ssh/config` 导入、命令、主页、监控与设置（含主题/字体文件导入）。
- `lib/src/rust/`：FRB 生成绑定（由 `flutter_rust_bridge_codegen generate` 生成，不手改）。

## 4. Web 服务端

`rsterm-server`（`crates/rsterm-server`）是单进程 HTTP/1.1 服务：

- `main.rs`：解析 CLI/环境变量，校验绑定与认证策略，启动 Engine 与后台 tick 缓存线程；线程通过条件变量等待 `RuntimeWake` 回调唤醒，输出/状态到达或积压续帧时立即刷新缓存；超时兜底按状态分级（传输活跃 50 ms、有会话 200 ms、空闲 1000 ms），慢缓存按 500 ms 时间节拍刷新而非固定 tick 计数；限制并发连接并处理连接，未捕获 panic 通过日志 panic hook 记录。
- 认证与边界：
  - `--bind` 默认 `127.0.0.1:7337`；非回环地址必须提供 `--token` 或 `RSTERM_WEB_TOKEN`，否则拒绝启动。
  - token 比较使用常量时间实现；支持 `X-Rsterm-Token` 请求头与 `?token=`（仅建议本地开发/受控入口使用）。`POST /api/login` 可校验 token 并换取 `HttpOnly; SameSite=Strict` 的 `rsterm_token` Cookie，HTTPS 反向代理部署可用 `--secure-cookie` / `RSTERM_WEB_SECURE_COOKIE=1` 追加 `Secure`；Web 客户端登录后通过 `history.replaceState` 移除地址栏 token，RPC 仍发送 `X-Rsterm-Token`。
  - `/api/*` 校验 Host 与 Origin（可用 `--allow-host` 增加允许的主机名，非回环绑定允许 IP 字面量 Host）以防 DNS rebinding。
  - 请求头 ≤64 KiB，`/api/*` 请求体 ≤4 MiB，其他路径 ≤64 KiB；每个连接读超时 30 秒（支持 keep-alive 空闲复用）、写超时 5 秒，单连接最多 4096 个请求且总生命周期不超过 30 分钟（超限在响应中关闭连接，客户端重连）；并发连接上限默认 128（`--max-connections` / `RSTERM_WEB_MAX_CONNECTIONS`）。HTTP/1.1 keep-alive 复用连接；`webPoll` 支持 `waitMs` 长轮询，默认最多等待 30 秒（`--max-poll-wait-ms` / `RSTERM_WEB_MAX_POLL_WAIT_MS`，上限 300 秒），按客户端可见数据域 generation 与条件变量在变化时立即唤醒；并发等待默认上限 32（`--max-long-polls` / `RSTERM_WEB_MAX_LONG_POLLS`），超限返回 HTTP 503。登录/令牌认证失败按 60 秒窗口限速（默认 20 次后返回 HTTP 429），合法 token 不受失败限速影响。
  - 静态资源路径拒绝 `..`、NUL、反斜杠，并通过 `canonicalize` 校验目标位于 Web 根目录内，阻止符号链接越界。
- `state.rs`：维护会话、终端帧、文件帧、监控、传输、文本事件和主机密钥提示的投影缓存；仅在会话结构/摘要变化时递增会话版本，`changed_ids` 增量刷新终端帧，空闲时跳过慢缓存刷新；缓存锁 poisoned 时 RPC 返回错误、后台 tick 记录并恢复。各数据域独立维护 generation，长轮询按客户端可见域（`editorOnly` 忽略终端帧/终端文件/文件帧/监视/传输域）构造等待键并唤醒，避免无关变化惊群；客户端游标记录各自已见帧/列表/事件/提示，互不干扰，常态客户端超过 300 秒未活动会被清理。缓存中的终端帧是预序列化的列式 JSON `Arc<RawValue>`：`webPoll` 按客户端只克隆共享引用并在锁外序列化响应，`refresh_cache`/`refresh_frame_cache` 通过 Engine revision 检查跳过未变化帧，不做整帧克隆/重编码；紧凑格式由自定义 `Serialize` 直接输出四个数值数组，不构造逐 cell `serde_json::Value`。Flutter Web 解码以 TypedData 列保存单元格，绘制路径通过访问器读取而不物化每格对象（兼容旧对象格式）。
- `rpc.rs`：将浏览器 JSON-RPC 方法映射到 Engine API；`webPoll` 可带 `waitMs` 长轮询超时，保持原有增量 delta 契约；与 `flutter/lib/src/app/bridge_web.dart`、`web_json_codec.dart` 保持契约一致，并有 `web_bridge_contract_test.dart` 校验方法覆盖。Web 桥接使用单个持久 `http.Client` 复用连接。
- `http.rs` / `static_files.rs`：支持 keep-alive 顺序请求、保留流水线剩余字节、`HEAD` 仅返回头部但保留正确 `Content-Length`；Host/Origin/认证策略、Flutter Web 静态资源和 SPA 回退；静态响应支持 ETag/304、单段 `Range`（206/416、`Accept-Ranges: bytes`）与正确 MIME，文件内容按 64 KiB 块流式发送而不整文件读入内存；HTTPS 反向代理/systemd/容器部署方法见 [web-deployment.md](web-deployment.md)。

## 5. 构建、测试与发布

- Rust 检查：`cargo fmt --all -- --check`、`cargo clippy --workspace --all-targets --all-features -- -D warnings`、`cargo check --workspace --all-targets`、`cargo test --workspace`、`RUSTDOCFLAGS="-D warnings" cargo doc --workspace --no-deps`。
- 集成测试：Web 黑盒用例位于 `crates/rsterm-server/tests/web_server/`（真实子进程 + 临时回环端口），Engine 组件用例位于 `flutter/rust/src/api/engine/integration_tests/`（独立临时 SQLite）；用例矩阵、夹具、隔离与稳定性规则见 [testing.md](testing.md)。
- Flutter 检查：`flutter analyze`、`flutter test`；桥接方法或 DTO 变化后重新生成 FRB、运行 `scripts/generate_web_codec.py` 并执行 `web_bridge_contract_test`。
- UI 规范：共享组件、自绘侧边栏图标、页面切换动效与顶部 Toast 约定见 [ui-guidelines.md](ui-guidelines.md)。
- 打包脚本位于 `packaging/`：桌面/移动 Flutter 构建、Linux tarball/AppImage/Arch/deb、Windows 安装包与便携包、Web 服务端 tar/AppImage。版本号来自根 `VERSION`，发布流程由 `.github/workflows/` 的 Develop → RC → Master → Release 与 Security 流水线约束，外部 Actions 固定 commit SHA，质量流水线启用 Rust 缓存、`cargo deny`（`deny.toml`）与 Web codec 生成检查；发布产物由 `scripts/check-release-assets.sh` 白名单校验。

## 6. 演进约束

- 新增功能优先落在 Rust 业务层与 `Engine`，Flutter 仅做状态投影和交互。
- 修改 `flutter/rust/src/api/**` 必须同步更新 FRB 绑定与 Web JSON codec/契约测试。
- 涉及认证、凭据、路径、主机校验或安全默认值时，必须补充对应测试与文档说明。
- 大型 UI/性能改动应优先做边界隔离（如页式缓冲、视口绘制、缓存失效），避免在单一全局锁或整页渲染路径上线性放大。
