# rsTerminal 用例与交互设计

本文从用户与外部系统视角描述 rsTerminal 的参与者、主要用例、关键交互时序和状态模型。模块实现与安全边界见 [architecture.md](architecture.md) 及架构专题，关键设计取舍见 [adr/README.md](adr/README.md)。

## 1. 参与者与系统边界

```mermaid
flowchart LR
    User[用户]
    Browser[Web 浏览器 / 独立编辑器客户端]

    subgraph RS [rsTerminal]
        UI["Flutter UI"]
        Core["Rust Engine / Session Core"]
        Term["终端模拟与 IME"]
        Conn["连接层: 本地 PTY / SSH / SFTP / 串口 / BLE"]
        Files["文件管理与传输"]
        Editor["页式文本编辑器"]
        Metrics["主机监视与磁盘采集"]
        Store["SQLite + 配置/密钥持久化"]
    end

    LocalHost["本机系统"]
    RemoteHost["本地/远端主机<br/>SSH 服务器、跳板机、文件系统"]
    Display["屏幕 / 剪贴板 / 通知"]

    User --> UI
    Browser -->|Web JSON-RPC / 独立编辑器 IPC| Core
    UI --> Core
    Core --> Term
    Core --> Conn
    Core --> Files
    Core --> Editor
    Core --> Metrics
    Core --> Store
    Conn --> LocalHost
    Conn --> RemoteHost
    Files --> LocalHost
    Files --> RemoteHost
    Metrics --> LocalHost
    Metrics --> RemoteHost
    UI --> Display
```

### 角色

| 角色 | 职责/关注点 |
|------|-------------|
| 桌面用户 | 打开本地终端、SSH 会话、文件管理器和文本编辑器，管理连接与配置 |
| Web 用户 | 通过浏览器访问同一 Rust Engine 投影的共享会话和文件/编辑器功能 |
| 独立编辑器 | 通过编辑 IPC 与主程序通信，只负责编辑窗口展示 |
| 远端主机 | 提供 SSH shell、SFTP、状态 agent 和端口转发目标；可由跳板机链访问 |

## 2. 用例总览

```mermaid
flowchart TB
    U((用户))

    subgraph Connections [连接与终端]
        UC1["管理连接/用户/密钥/配置"]
        UC2["打开本地终端"]
        UC3["通过 SSH 打开终端（含 ProxyJump/端口转发）"]
        UC4["输入、IME、粘贴与滚动"]
        UC5["搜索终端滚动缓冲"]
        UC6["切换/管理活动会话"]
    end

    subgraph FM [文件管理]
        UC7["浏览本地/远端目录"]
        UC8["上传/下载/复制/移动/重命名/删除"]
        UC9["查看传输进度、取消、重试与断点续传"]
        UC10["打开/预览文本文件"]
    end

    subgraph ED [文本编辑器]
        UC11["打开 200 MiB 大文本/日志"]
        UC12["虚拟滚动、换行与跨页全局行号"]
        UC13["渐进式语法高亮"]
        UC14["搜索、编辑、保存与外部变更处理"]
    end

    subgraph OPS [监控与设置]
        UC15["查看 CPU/内存/网络/磁盘监视"]
        UC16["配置偏好、主题、字体、语言与更新检查"]
        UC17["安全校验：主机密钥确认/凭据管理"]
    end

    U --> UC1
    U --> UC2
    U --> UC3
    UC2 --> UC4
    UC3 --> UC4
    UC4 --> UC5
    U --> UC6
    U --> UC7
    UC7 --> UC8
    UC8 --> UC9
    UC7 --> UC10
    U --> UC11
    UC11 --> UC12
    UC11 --> UC13
    UC11 --> UC14
    U --> UC15
    U --> UC16
    UC3 --> UC17
```

## 3. 主要用例说明

### 3.1 UC-01 打开 SSH 终端并确认主机密钥

- **参与者**：用户、Flutter UI、Rust Engine、`rsterm-connection`、远端 SSH 主机。
- **前置条件**：已保存或临时填写 SSH 连接；网络可达。
- **主流程**：
  1. 用户点击连接；Engine 解析认证方式（密钥/agent/密码/键盘交互）与 ProxyJump 链。
  2. 终端与 SFTP 连接均检查 `known_hosts`。
  3. 首次出现未知主机密钥时，向上层发出确认请求，UI 展示主机、端口、密钥类型、SHA256 指纹与风险提示。
  4. 用户接受后写入 `known_hosts`（`.ssh` 0700、`known_hosts` 0600，持锁同步追加）；拒绝则连接失败。
  5. 认证成功，建立共享 SFTP、状态 agent、可选的 `-L/-R/-D` 端口转发，并请求 PTY shell。
  6. 会话进入 Connected，终端会话标题优先显示前台程序/非主机标题；空闲 shell 的 `user@host[:path]` 标题被识别为宿主标题，最终显示保存的连接名称。
- **异常流**：
  - 已知主机密钥变更：直接拒绝并提示风险。
  - 认证失败/超时：返回错误，不重试无限循环。
  - ProxyJump 失败或远端禁止转发：返回/记录明确错误，终端连接按失败处理；单个转发失败记录日志，不伪造成功。

```mermaid
sequenceDiagram
    actor U as 用户
    participant UI as Flutter UI
    participant E as Rust Engine
    participant C as rsterm-connection
    participant HK as known_hosts 校验
    participant H as 远端 SSH

    U->>UI: 连接 SSH 会话
    UI->>E: connect(connectionId)
    E->>C: connect_ssh_session(params, auth)
    C->>H: TCP/ProxyJump 建链 + 主机密钥探针
    C->>HK: 校验主机密钥
    alt 未知主机密钥
        HK-->>C: 需要用户确认指纹
        C-->>E: HostKeyPrompt
        E-->>UI: 展示指纹与风险
        U->>UI: 接受/拒绝
        UI->>E: resolveHostKeyPrompt
        E->>C: 接受后持久化 / 拒绝终止
    end
    C->>C: 认证 + 打开 SFTP/状态 agent/转发
    C->>H: 请求 PTY Shell
    C-->>E: Connected / 终端输出
    E-->>UI: SessionInfo + TerminalFrame
```

### 3.2 UC-02 终端交互、输入法与滚动

- 用户输入通过 `TerminalInputController` 统一路由：普通按键、AltGr、修饰键、数字键盘、IME 组合输入、虚拟键盘与粘贴。
- 桌面 IME 候选窗/预输入浮层优先跟随终端光标；终端换行/宽字符/BS/CUB/CUF/DEL 按显示列处理，保证中文宽字符不残留半格。
- 滚轮在鼠标上报模式下向 TUI 发送 SGR 滚轮事件；备用屏幕与普通滚动分别处理。
- 窗口尺寸变化发送 PTY resize 与 SIGWINCH；终端搜索在 Rust 扫描滚动缓冲并返回匹配。

### 3.3 UC-03 文件管理与 SFTP 传输

- 本地双栏与 SSH 远端+本地双栏共享同一套 Rust 文件状态；目录枚举、排序、过滤、递归搜索、冲突检测均在 Rust 完成。
- 传输队列后台执行本地复制/移动、SFTP 上传下载；支持冲突策略 `skip/rename/overwrite`。
- 上传/下载以同目录 `.rsterm-part` 保存中间状态，重试沿源→目标映射与原偏移续传；多文件/目录子项最多 4 路并发。
- 用户在 UI 可见任务队列、进度、取消与重试；完成或失败后 Rust 通知相关面板刷新。

```mermaid
sequenceDiagram
    actor U as 用户
    participant UI as 文件管理 UI
    participant E as Rust Engine
    participant T as Transfer Worker
    participant SFTP as 远端 SFTP

    U->>UI: 上传/下载/重试
    UI->>E: filesPaste / filesTransferRetry
    E->>T: 入队 TransferJob（保留 resume_targets）
    T->>T: 扫描计划文件与总字节
    T->>SFTP: 查询/续写 .rsterm-part 偏移
    T-->>E: 更新 TransferSnapshot 进度
    alt 失败/取消
        T-->>E: failed/cancelled + 保留 partial
        U->>UI: 重试
        UI->>E: filesTransferRetry
        T->>SFTP: 从已有偏移继续
    else 完成
        T->>SFTP: 原子重命名到目标
        T-->>E: 完成并刷新面板
    end
```

### 3.4 UC-04 大文本编辑器

- 支持最多 200 MiB 文本按 2 MiB 分页保存在 Rust 工作副本；打开只返回第一页，不把整文件传给 Flutter。
- Flutter 对大页面（>64 KiB，无论是否换行）只挂载滚动位置附近约 240 行窗口；换行模式按 `lineTops` 同步行号、窗口与滚动。
- 语法高亮由 Rust 后台线程池渐进分词；Flutter 查询可见范围 token 并累计缓存；滚动不清空已有高亮，局部编辑只平移/删除受影响范围。
- 行号、状态栏当前行和总行数使用 Rust 每页换行计数换算为跨页全局编号，并跳过跨页边界重复空行。
- 达到 250000 span 上限时标记 `truncated`，状态栏提示；编辑差异只作用于受影响范围，保存由 Rust 拼接所有页并检查外部修改冲突。

```mermaid
sequenceDiagram
    actor U as 用户
    participant E as Rust Engine
    participant H as rsterm-highlight
    participant UI as Flutter 编辑器

    U->>UI: 打开 200 MiB 日志
    UI->>E: filesOpen
    E-->>UI: page 0 内容 + pageCount/大小
    par 后台高亮
        E->>H: start(page, revision)
        H->>H: 分批分词并发布 UTF-16 span
    and 前台渲染
        UI->>UI: 只挂载可视窗口附近行
        UI->>E: filesTextHighlight(visible range)
        E-->>UI: 当前范围 spans + complete/truncated
        UI->>UI: 增量着色，不清空已缓存高亮
    end
    U->>UI: 滚动/换行/翻页
    UI->>E: filesTextLayout / filesTextPage
    E-->>UI: 全局行号元数据/目标页
    UI->>UI: 行号、窗口、滚动条保持同步
```

### 3.5 UC-05 主机监视

- 选择本地/SSH 终端后，侧边监视栏显示最近 60 秒 CPU/内存/网络趋势与当前磁盘列表，底部终端监视栏显示单行主机指标。
- CPU/内存/网络约每秒采样；磁盘每 60 秒采样，覆盖真实块设备/文件系统并排除伪文件系统，按设备去重，最多展示 64 个挂载点。
- 监视数据由 Rust 统一采集/缓存，UI 只渲染；字段缺失或旧数据不导致崩溃。

### 3.6 UC-06 设置、更新与独立编辑器

- 设置项覆盖语言、主题、输入方式、编辑器字体/换行/搜索、文件管理器布局、终端监视栏、启动时检查更新开关等；首次启动询问是否启用启动更新检查，未启用时启动不发请求，关于页仍可手动检查；关于页可复制/导出脱敏诊断信息。
- 独立编辑器通过本机 IPC 与主进程通信；Windows 使用继承管道，Linux/macOS 使用回环 socket + 权限 600 endpoint 文件与 token 校验。
- Web 客户端与桌面共享同一业务 Engine；Web 使用 HTTP/1.1 keep-alive、长轮询 `webPoll`、服务端 token/Cookie/Host/Origin 校验与静态资源路径边界。

## 4. 状态模型

### 4.1 连接/会话生命周期

```mermaid
stateDiagram-v2
    [*] --> Connecting
    Connecting --> Connected: 认证/PTY/agent 成功
    Connecting --> Error: 网络/指纹/认证/ProxyJump 失败
    Connected --> Closed: shell 正常退出或用户关闭
    Connected --> Lost: 网络断开/管道错误
    Connected --> Error: 不可恢复错误
    Lost --> [*]
    Closed --> [*]
    Error --> [*]
```

### 4.2 文本页高亮生命周期

```mermaid
stateDiagram-v2
    [*] --> Queued: 打开/切换页/编辑同步
    Queued --> Running: 工作线程取到最新 revision
    Queued --> Cancelled: 旧 revision 被替换/取消
    Running --> Complete: 分词结束（未截断）
    Running --> Truncated: 达到 span 上限
    Running --> Cancelled: 取消/页面失效
    Complete --> Queued: 页面修订更新
    Truncated --> Queued: 页面修订更新
    Cancelled --> [*]
```

### 4.3 文件传输任务状态

```mermaid
stateDiagram-v2
    [*] --> Queued
    Queued --> Running: 调度线程启动
    Running --> Done: 所有文件完成并重命名
    Running --> Failed: 存在错误（保留 partial）
    Running --> Cancelled: 用户取消（保留 partial）
    Failed --> Queued: 重试
    Cancelled --> Queued: 重试
```

## 5. 异常与验收场景

| 场景 | 期望行为 | 验证点 |
|------|----------|--------|
| 200 MiB 日志自动换行滚动 | 只挂载可视窗口；颜色逐步出现且不阻塞滚动 | 超过 8000 token 不截断；滚动流畅；行号连续 |
| 跨页边界行号 | 第 1 页末尾 6740、第 2 页首行 6741 | 非末页末尾换行空行不编号 |
| 第一次连接未知 SSH 主机 | 弹出指纹确认；拒绝不写入、不变更 | 指纹接受/拒绝/变更拒绝测试 |
| SSH 空闲会话标题 | `user@host[:path]` 远端标题显示连接名称；程序标题如 vim/htop 保留 | 主机名与配置别名不一致仍识别 |
| 传输中断后重试 | 从 `.rsterm-part` 偏移继续，而不是从 0 重传 | 续传偏移/目标映射/并发进度测试 |
| Web 空闲页面 | 长轮询等待数据变更或 25 秒超时；连接复用 | keep-alive、长轮询唤醒/超时、HEAD 无 body 测试 |
| 关闭启动更新检查 | 启动不请求 GitHub；关于页手动检查仍可工作 | 偏好持久化与启动判断测试 |
| 旧数据库升级 | schema 自动迁移，旧连接/配置可读 | schema v1/v3/v6/v7→v8 迁移测试 |
