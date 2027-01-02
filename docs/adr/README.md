# 架构决策记录（ADR）

本目录记录 rsTerminal 中影响长期演进的关键决策。每条 ADR 说明背景、决策、后果与被放弃的方案，便于后来者理解“为什么这样设计”，也作为回滚与演进评估的基线。

## 索引

| 编号 | 标题 | 状态 | 关键主题 |
|------|------|------|----------|
| [0001](0001-rust-core-flutter-ui.md) | Rust 核心与 Flutter/Web/独立编辑器边界 | Accepted | 分层、FRB、JSON-RPC、IPC |
| [0002](0002-ssh-host-key-and-known-hosts.md) | SSH 主机密钥校验与 known_hosts 加固 | Accepted | TOFU、指纹确认、文件权限/锁 |
| [0003](0003-web-auth-keepalive-long-poll.md) | Web 认证边界、HTTP keep-alive 与长轮询 | Accepted | token/Cookie、Host/Origin、webPoll |
| [0004](0004-large-file-virtual-editor.md) | 大文件分页虚拟编辑器与 Rust 高亮引擎 | Accepted | 2 MiB 分页、虚拟窗口、异步 token |
| [0005](0005-sftp-resume-parallel-transfer.md) | SFTP 断点续传与并行传输队列 | Accepted | `.rsterm-part`、重试映射、并发 |
| [0006](0006-ssh-proxyjump-port-forwarding.md) | SSH ProxyJump 与端口转发 | Accepted | 多级跳板、-L/-R/-D、schema v7 |
| [0007](0007-host-monitor-sampling-layout.md) | 主机监视采样与侧边栏布局 | Accepted | 60 秒历史、网络、磁盘 60 秒刷新 |
| [0008](0008-persistence-schema-and-secrets.md) | 数据库迁移、配置兼容与凭据边界 | Accepted | schema 迁移、DTO 脱敏、偏好默认值 |
| [0009](0009-iteration-docs-governance.md) | 迭代协作规范与文档治理 | Superseded in part by 0010 | 方案拍板、提交/打包门禁、文档结构 |
| [0010](0010-documentation-information-architecture.md) | 文档信息架构：功能清单、路线图与历史归档 | Accepted | features/roadmap/archive、公开与内部文档分层、缺失文档补齐 |
| [0011](0011-windows-file-drag-direct-stream.md) | Windows 文件拖出直写（虚拟文件流） | Accepted | Windows 虚拟文件流直写、临时目录回退、会话清理 |
| [0012](0012-async-ui-ffi-bounded-shutdown.md) | UI 线程无阻塞 FFI 与有界关闭/清理 | Accepted | 异步轮询、阻塞池隔离、SFTP/IPC/窗口超时、UI 停顿诊断 |
| [0013](0013-bidi-visual-logical-mapping.md) | 终端 BiDi 行布局与视觉/逻辑坐标统一映射 | Accepted | Rust 行布局、视觉/逻辑映射、命中/选区/渲染 |
| [0014](0014-image-store-and-logical-anchors.md) | 内容寻址图像存储、逻辑行锚点与帧引用 | Accepted | ImageStore、滚动缓冲锚点、帧引用与异步取图 |
| [0015](0015-persistent-shell-integration-runtime.md) | tmux 持久化 Shell 集成运行时 helper | Accepted | 私有运行时目录、版本化 helper、wrapper 回退 |
| [0016](0016-memory-governance.md) | 内存治理基础：滚动缓冲按需物化、缓存上限与背压 | Accepted | 逻辑行按需物化、历史不设字节上限、隐藏缓存释放、Web/连接/flutter 缓存与背压 |
| [0017](0017-memory-diagnostics-page.md) | 结构化内存诊断 DTO 与设置页 | Accepted | 跨域统计、RSS、会话明细、Web 合并、设置页与目录索引去重 |
| [0018](0018-global-backend-agent.md) | 全局后端 Agent（目标架构） | Proposed | 工作区级上下文、Rust Agent 运行时、AgentTool 枚举、权限审批与审计、分阶段目标 |

## ADR 状态约定

- `Proposed`：已提出，尚未确认或实现。
- `Accepted`：已作为当前实现基线；后续变更需新增 ADR 或在原 ADR 标记被取代。
- `Superseded by NNNN`：被后续 ADR 取代，保留历史原因。
- `Deprecated`：不再采用但代码中可能仍有过渡实现。

## 新增 ADR 流程

1. 复制 [template.md](template.md) 为 `NNNN-<short-kebab-title>.md`，编号递增。
2. 填写背景、决策、影响、备选方案和验证方式；状态先写 `Proposed`。
3. 更新本索引；实现落地且用户确认后改为 `Accepted`。
4. 若新决策取代旧决策，更新旧 ADR 的状态并在两者中交叉链接。
5. ADR 属于文档变更；用户要求先审阅时保持未提交。

## 文档关系

- 架构现状：[../architecture.md](../architecture.md)
- 用例与交互：[../use-cases.md](../use-cases.md)
- 已实现功能：[../features.md](../features.md)
- 路线与修复计划：[../roadmap.md](../roadmap.md)
- 每轮迭代流程：[../iteration-workflow.md](../iteration-workflow.md)
- 分支与提交类型：[../development.md](../development.md)
