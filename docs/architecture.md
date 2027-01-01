# rsTerminal 架构总览

本文是架构入口，只保留分层结构、核心数据流与专题文档索引；当前实现事实按领域拆分到 `docs/architecture/`，避免单文档过长和过期。发布/开发流程见 [development.md](development.md)，协作规范见 [iteration-workflow.md](iteration-workflow.md)，功能清单见 [features.md](features.md)，待办见 [roadmap.md](roadmap.md)，安全边界见 [security-model.md](security-model.md)，接口协议见 [protocols.md](protocols.md)。

## 专题文档

- [终端与输入](architecture/terminal.md)：VT 解析、屏幕/滚动缓冲、帧投影与缓存、自动着色、搜索、BiDi、图像协议与 Flutter 终端绘制/输入。
- [连接、文件与传输](architecture/connection.md)：PTY/SSH/SFTP/串口/BLE、Shell 集成、远端监视、文件管理器与文件传输。
- [编辑器](architecture/editor.md)：Rust 页式工作副本、增量编辑/搜索/高亮、虚拟大文件窗口与独立编辑器 IPC。
- [Web 服务端](architecture/web.md)：`rsterm-server` 认证边界、HTTP 静态服务、增量投影缓存、长轮询与 Web 桥接。
- [内存与诊断](architecture/memory.md)：滚动历史、帧/图像/字体/Web/连接缓存上限、嵌入与诊断可观测性。
- [运行时与工程](architecture/runtime.md)：Engine 分层/锁域、Flutter 应用结构、持久化/日志、构建/测试/发布与演进约束。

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

## 2. 核心约束

- Rust 是业务逻辑、连接状态、文件操作与持久化状态的唯一事实来源；Flutter 只保存界面状态（布局、滚动、焦点、未提交编辑缓冲），通过 Engine API 提交变更并接收投影。
- 本地桌面与移动端通过 `flutter_rust_bridge` 调用同一 Engine；Web 服务端通过 `rsterm-server` 的 JSON-RPC 暴露同一 Engine；独立编辑器是独立进程，通过本机 JSON Lines IPC 与主进程通信，不直接共享内存。
- API/DTO 改动必须同步 `flutter/rust/src/api/**`、FRB 生成物、Web JSON codec/契约测试与编辑器 IPC；共享业务规则与重计算下沉 Rust，Flutter 不复制状态机或正则/大文件计算。
- 安全默认值、凭据边界、路径校验与私有临时目录要求见 [security-model.md](security-model.md)；性能约束与基准见 [performance.md](performance.md)。

## 3. 核心数据流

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

## 4. 文档维护

- 架构专题文档只保留当前实现事实，不写版本进度日志；历史过程与验收证据放在 `docs/archive/`。
- `python3 scripts/check-docs.py` 在 CI 与本地门禁中校验文档版本元数据、相对链接、中英文 locale key 一致性与专题文档链接。
