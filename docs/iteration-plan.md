# rsTerminal 迭代计划与问题登记

本文档是当前**活跃问题**（缺陷、架构风险、工程治理任务）的唯一登记入口。

- 已完成任务与历史轮次：[iteration-history.md](iteration-history.md)
- 新功能想法与产品路线：[feature-roadmap.md](feature-roadmap.md)
- 每轮协作、验证、提交与打包规范：[iteration-workflow.md](iteration-workflow.md)
- 文档总索引：[README.md](README.md)

## 1. 使用与维护规则

### 1.1 优先级

| 优先级 | 含义 | 处理原则 |
|--------|------|----------|
| **P0** | 安全、数据丢失、启动/发布阻断或明确可利用的资源耗尽 | 优先修复；必须补回归测试并在改动说明中写明验证证据 |
| **P1** | 重要架构风险、并发/稳定性、凭据/发布治理与关键体验问题 | P0 之后按批次推进；可分阶段交付，但每阶段都需可验证 |
| **P2** | 边界改进、体验优化或需要先做产品/威胁模型评估的事项 | 按反馈与投入产出排期；评估结论也需回写条目 |

### 1.2 状态

| 状态 | 含义 |
|------|------|
| `待办` | 已确认需要处理，尚未开始 |
| `进行中` | 正在实现或拆分阶段实施中 |
| `待验收` | 实现与本地测试已完成，等待完整门禁/用户测试/环境验证 |
| `搁置` | 暂缓处理，必须记录原因与重新评估条件 |

> 标记 `已完成` 前必须满足：对应实现已落地、验收标准有证据、必要文档同步；随后从本文件移除并归档到 [iteration-history.md](iteration-history.md)。未通过验收不得只凭代码修改标完成。

### 1.3 编号与合并规则

- 历史编号（`P0-x`、`P1-x`、`D-x`、`CI-x`、`F-x`、`R2-x`、`R3-x`、`R4-x`）保持不变，便于追溯提交与评审记录；不复用、不重编号。
- 后续新增问题统一使用 `ISSUE-NNN`（三位递增，如 `ISSUE-001`），不按轮次重排；“来源”字段记录来自用户反馈、某轮检视、CI/运行时或安全审计。
- 每个问题只有一份活跃详情；旧问题被扩展或合并时，在下方映射表与“关联”字段交叉说明，不复制多份并行维护。

| 历史编号 | 当前跟踪位置 / 说明 |
|----------|---------------------|
| `P1-1` | 已部分完成（序列化错误处理、panic hook、部分锁恢复）；剩余并入 `R2-2`、`R3-7`、`R4-1`、`R4-5` |
| `R2-5` | 扩展并入 `R3-6`（取消、生命周期、并发去重与 handler 可注入） |
| `R3-7` | 伞形跟踪 `R2-2`/`R2-3`/`R2-8`，详细验收保留在各自条目 |

### 1.4 新问题登记流程

1. 先查重：搜索本文档与 [iteration-history.md](iteration-history.md)，已有条目则补充“关联/目标/验收”，不要重复建项。
2. 新问题分配下一个 `ISSUE-NNN`，按下表字段在“活跃问题总表”追加一行，并在对应优先级详情区（P0/P1/P2）末尾追加详情；标题前加 `<a id="issue-nnn"></a>`（小写编号）供总表链接。
3. 优先级/状态变化时同步更新总表与详情头部两处；实现完成但尚无验收证据时状态用 `待验收`。
4. 验收通过后：更新对应文档与 CHANGELOG，从活跃表/详情移除，并在历史归档记录编号、提交哈希、验证结果与遗留限制。
5. 文档/提交/打包约束遵循 [iteration-workflow.md](iteration-workflow.md)；用户要求先审阅时保持未提交。

新条目模板：

```markdown
<a id="issue-nnn"></a>
### ISSUE-NNN 标题
- **状态**：待办
- **优先级**：P1
- **来源**：用户反馈 / 第 N 轮检视 / CI / 运行时
- **关联**：相关编号或架构/ADR 文档
- **现状**：可复现现象、代码位置或证据（区分事实与推测）
- **目标**：要达成的行为、边界与兼容性要求
- **涉及文件**：路径列表
- **验收标准**：可验证的结果；需要新增的测试与不能依赖的环境
```

## 2. 活跃问题总表

| ID | 优先级 | 状态 | 领域 | 概述 | 来源 / 关联 |
|----|--------|------|------|------|-------------|
| [R3-1](#r3-1) | P0 | 进行中 | 文件/传输 | SFTP 断点续传身份校验、原子覆盖与全局并发上限 | 第三轮检视（v1.2.8）；新增 |
| [R4-1](#r4-1) | P0 | 进行中 | 数据/安全 | 持久化 fail-closed、事务迁移/备份、跨进程锁与加密库解锁 | 独立架构与开源成熟度检视（v1.2.8）；补强 R2-3/R2-8/R3-7 |
| [R4-2](#r4-2) | P0 | 待验收 | 终端/安全 | 终端解析器 DCS/CSI 等缓冲区硬上限与 fuzz | 独立架构与开源成熟度检视（v1.2.8）；新增 |
| [R4-3](#r4-3) | P0 | 进行中 | 文件/编辑器 | 本地复制/编辑器保存原子化、符号链接递归与跨平台路径名校验 | 独立架构与开源成熟度检视（v1.2.8）；补强 R3-1 |
| [R4-4](#r4-4) | P0 | 进行中 | 安全/发布 | 凭据删除残留、临时文件/IPC 权限与 Android 发布安全 | 独立架构与开源成熟度检视（v1.2.8）；补强 R2-3/R3-1 |
| [ISSUE-008](#issue-008) | P0 | 待验收 | 发布/启动 | FRB 动态库加载名回退 `UNKNOWN` 导致桌面端/Android 启动无窗口 | 用户反馈（1.3.2/1.3.3 Windows）；修复归入 1.3.4 |
| [ISSUE-009](#issue-009) | P0 | 待验收 | 编辑器/数据 | 编辑器增量同步失败丢弃队列并可能保存旧内容 | 2026-12-29 全量检视（v1.3.4）；关联 R4-3/R4-5 |
| [ISSUE-010](#issue-010) | P0 | 待验收 | 编辑器/生命周期 | 关闭会话/退出应用/独立编辑器未保护未保存文档 | 2026-12-29 全量检视（v1.3.4）；关联 R4-6/ISSUE-019 |
| [ISSUE-011](#issue-011) | P0 | 待验收 | 文件/安全 | SFTP READDIR 与拖拽名称路径遍历可任意写本地文件 | 2026-12-29 全量检视（v1.3.4）；关联 R3-1/R4-3 |
| [ISSUE-012](#issue-012) | P0 | 待验收 | 终端/资源 | CSI 超大数值参数导致终端 CPU 占用或溢出 | 2026-12-29 全量检视（v1.3.4）；关联 R4-2/R4-5 |
| [ISSUE-013](#issue-013) | P0 | 待验收 | 启动/健壮性 | 启动期异常无可见错误界面且 EditorIpcServer 失败阻断主界面 | 2026-12-29 全量检视（v1.3.4）；关联 ISSUE-008/R4-1 |
| [ISSUE-014](#issue-014) | P0 | 待验收 | 发布/门禁 | 发布产物缺 FRB/动态库/启动校验且下载入口仍指向坏版本 | 2026-12-29 全量检视（v1.3.4）；关联 ISSUE-008/R4-9/R4-11 |
| [R2-2](#r2-2) | P1 | 进行中 | 架构/并发 | Engine 锁治理与 panic 中毒防护 | 第二轮检视（v1.2.7）；R3-7a、R4-5 继续扩展 |
| [R2-3](#r2-3) | P1 | 待办 | 安全/数据 | 凭据系统收尾（系统 keyring 与关闭自动解锁） | 第二轮检视（v1.2.7）；R3-7b、R4-1 继续扩展 |
| [R2-8](#r2-8) | P1 | 待办 | 数据/持久化 | 数据库写入去抖与合并落盘 | 第二轮检视（v1.2.7）；R3-7c、R4-1 |
| [R2-9](#r2-9) | P1 | 进行中 | 测试 | 回归测试持续补齐与稳定性跟踪 | 第二轮检视（v1.2.7）；汇总 R3/R4 回归测试 |
| [R3-3](#r3-3) | P1 | 待验收 | 编辑器/并发 | 高亮 WorkSlot 丢唤醒竞争与截断/取消时序测试 | 第三轮检视（v1.2.8）；R2-4 后续修复 |
| [R3-4](#r3-4) | P1 | 待验收 | 连接/资源 | 共享 SSH 会话 SFTP JoinSet 已完成任务回收 | 第三轮检视（v1.2.8）；新增 |
| [R3-5](#r3-5) | P1 | 待验收 | Web/服务端 | Web 长轮询资源模型与按数据域唤醒 | 第三轮检视（v1.2.8）；扩展 R2-1 |
| [R3-6](#r3-6) | P1 | 进行中 | 连接/安全 | 主机密钥确认取消、生命周期绑定与并发去重 | 第三轮检视（v1.2.8）；原 R2-5 扩展 |
| [R3-7](#r3-7) | P1 | 进行中 | 架构/并发 | 遗留架构项分阶段推进（R2-2/R2-3/R2-8） | 第三轮检视（v1.2.8）；伞形跟踪 R2-2/R2-3/R2-8 |
| [R4-5](#r4-5) | P1 | 进行中 | 架构/并发 | Engine 同步 FFI 与锁内重 I/O 移出 UI/全局锁 | 独立架构与开源成熟度检视（v1.2.8）；扩展 R2-2/R3-7a |
| [R4-6](#r4-6) | P1 | 进行中 | 资源/后台任务 | 资源上限、远程大文件下载限制与 SSH/SFTP 复用 | 独立架构与开源成熟度检视（v1.2.8）；扩展 R3-6/R4-5 |
| [R4-7](#r4-7) | P1 | 进行中 | Web/运维 | Web slowloris、静态资源流式响应、安全头与部署边界 | 独立架构与开源成熟度检视（v1.2.8）；扩展 R3-5/R3-8 |
| [R4-8](#r4-8) | P1 | 待办 | 架构/协议 | 依赖倒置清理、headless Engine、协议版本与 codec 门禁 | 独立架构与开源成熟度检视（v1.2.8）；扩展 P1-4/R3-7 |
| [R4-9](#r4-9) | P1 | 进行中 | CI/发布 | CI 矩阵/发布签名、供应链与许可证合规 | 独立架构与开源成熟度检视（v1.2.8）；扩展 CI-1 |
| [R4-11](#r4-11) | P1 | 进行中 | 测试/可观测性 | 测试矩阵、覆盖率、可观测性与 200 MiB/锁竞争基准 | 独立架构与开源成熟度检视（v1.2.8）；扩展 R2-9 |
| [R4-12](#r4-12) | P1 | 待办 | 文档一致性 | 修正文档与实现不一致声明 | 独立架构与开源成熟度检视（v1.2.8）；扩展 D-1 |
| [ISSUE-001](#issue-001) | P1 | 待验收 | 终端/性能 | 终端帧 revision 失效粒度过粗与重复整帧克隆 | 本轮深度检视（v1.3.2）；关联 R4-5/R4-11 |
| [ISSUE-003](#issue-003) | P1 | 待办 | 发布/治理 | 分支保护规则集、DCO、Required Checks 与文档/发布流程不一致 | 本轮深度检视（v1.3.2）；关联 R4-9/R4-10/R4-12 |
| [ISSUE-015](#issue-015) | P1 | 待验收 | Windows/编辑器 | Windows 路径含 Editor 误判编辑器模式且独立编辑器入口不可用 | 2026-12-29 全量检视（v1.3.4）；关联 ISSUE-010 |
| [ISSUE-016](#issue-016) | P1 | 待验收 | 终端/并发 | PTY resize 持锁阻塞与 rows/cols 无上限 | 2026-12-29 全量检视（v1.3.4）；关联 R4-5/R4-6 |
| [ISSUE-017](#issue-017) | P1 | 待验收 | Web/安全 | Origin 校验忽略端口/协议且 RPC 缺 Content-Type 校验 | 2026-12-29 全量检视（v1.3.4）；关联 R3-8/R4-7 |
| [ISSUE-018](#issue-018) | P1 | 待验收 | Web/终端 | Web 输入/滚动/resize fire-and-forget 乱序与静默丢失 | 2026-12-29 全量检视（v1.3.4）；关联 R3-5/ISSUE-004 |
| [ISSUE-019](#issue-019) | P1 | 待验收 | Web/编辑器 | /editor 窗口复用两次导航丢编辑且关闭不清理文档 | 2026-12-29 全量检视（v1.3.4）；关联 ISSUE-010/R4-6 |
| [ISSUE-020](#issue-020) | P1 | 待验收 | Web/服务端 | 长轮询限流绕过、打开任务忙轮询、投影陈旧与缓存竞态 | 2026-12-29 全量检视（v1.3.4）；关联 R3-5/R4-6/R4-7 |
| [ISSUE-021](#issue-021) | P1 | 待验收 | 编辑器/并发 | 同一 editId 多客户端编辑无 revision 冲突保护 | 2026-12-29 全量检视（v1.3.4）；关联 ISSUE-009/ISSUE-019 |
| [ISSUE-022](#issue-022) | P1 | 待验收 | 连接/配置 | ConnectionData/UserData copyWith 无法清空 nullable 字段 | 2026-12-29 全量检视（v1.3.4）；关联 R2-3 |
| [ISSUE-023](#issue-023) | P1 | 待验收 | 发布/治理 | Release notes/tag 来源/生成物/锁文件门禁缺失 | 2026-12-29 全量检视（v1.3.4）；关联 R4-9/ISSUE-003/R4-8 |
| [ISSUE-024](#issue-024) | P1 | 待验收 | 解析/输入边界 | 主题颜色/HTTP 解码/RPC 截断/选区超大范围 panic 或空转 | 2026-12-29 全量检视（v1.3.4）；关联 R4-2/R4-7/ISSUE-006 |
| [R3-8](#r3-8) | P2 | 待验收 | Web/安全 | Web Cookie 解析、Secure Cookie、RPC 凭据来源与 IP 字面量收紧 | 第三轮检视（v1.2.8）；扩展 R2-7 |
| [R3-9](#r3-9) | P2 | 待验收 | 设置/隐私 | 更新检查 URL 白名单、响应上限与默认联网策略 | 第三轮检视（v1.2.8）；扩展 R2-6 |
| [R3-10](#r3-10) | P2 | 进行中 | 连接/转发 | 端口转发路由键/连接校验、失败可见性与 SOCKS5 边界 | 第三轮检视（v1.2.8）；端口转发/SOCKS5 后续 |
| [R3-11](#r3-11) | P2 | 进行中 | 监控/终端 | 网络接口口径、磁盘上限与空闲主机标题识别收紧 | 第三轮检视（v1.2.8）；监控与标题识别后续 |
| [ISSUE-004](#issue-004) | P2 | 待验收 | Web/性能 | Web 终端帧紧凑编码与 webPoll 的逐 cell 分配/整值深拷贝 | 本轮深度检视（v1.3.2）；关联 ISSUE-001/R4-8/R4-11 |
| [ISSUE-005](#issue-005) | P2 | 待验收 | 诊断/一致性 | 诊断日志下沉后 Dart 仍保留重复路径/脱敏/读取实现且缺集成覆盖 | 本轮深度检视（v1.3.2）；关联 R4-11/R4-12 |
| [ISSUE-006](#issue-006) | P2 | 待验收 | Web/终端 | Web bridge 在 Dart 重写 selectionText，与 Rust 选区语义漂移 | 本轮深度检视（v1.3.2）；关联 R4-8 |
| [ISSUE-007](#issue-007) | P2 | 待验收 | 文件/性能 | 网格预览预取最多 12 次目录枚举，远端 SFTP N+1 放大 | 本轮深度检视（v1.3.2）；关联 R4-6/R3-1 |
| [ISSUE-025](#issue-025) | P2 | 待办 | 编辑器 IPC | 编辑器 IPC 清理竞态、断连超时、未认证连接与 remote 桥缺口 | 2026-12-29 全量检视（v1.3.4）；关联 R4-4/R4-6/R4-8 |
| [ISSUE-026](#issue-026) | P2 | 待办 | 设置/多端 | Web 多标签偏好不同步与并发 savePrefs 旧快照覆盖 | 2026-12-29 全量检视（v1.3.4）；关联 R4-8/R4-12 |
| [ISSUE-027](#issue-027) | P2 | 待办 | 前端/体验 | noopener 误报、Web 字体导入无效/首帧阻塞、目录拖拽与多页 dirty | 2026-12-29 全量检视（v1.3.4）；关联 R4-9/R3-9 |
| [ISSUE-028](#issue-028) | P2 | 待办 | 本地化/文档 | locale 重复 key/占位符与全仓文档链接门禁 | 2026-12-29 全量检视（v1.3.4）；关联 R4-12 |
| [ISSUE-029](#issue-029) | P2 | 待办 | 打包/供应链 | 重复 deb 构建、Android versionCode、发行包依赖/入口与供应链细节 | 2026-12-29 全量检视（v1.3.4）；关联 R4-4/R4-9/R4-11 |

> 锚点使用 ID 小写形式（如 `#r3-1`）；如编辑器不支持中文标题锚点，可直接按 ID 搜索详情。

## 3. 推荐执行顺序

| 阶段 | 条目 | 完成标志 |
|------|------|----------|
| 阶段 1（P0 输入与数据安全） | `R4-2`、`R4-1`、`R3-1`、`R4-3`、`R4-4` | 解析器有界；持久化 fail-closed/可恢复；覆盖/保存/路径安全、SFTP 续传均有回归测试 |
| 阶段 2（P1 架构与并发） | `R4-5`、`R2-2`、`R3-7`、`R3-3`、`R3-4`、`R3-6`、`ISSUE-001` | UI 不再被锁内重活阻塞；帧失效按会话/内容收敛；锁/高亮/SFTP 任务/prompt 生命周期与并发问题可验证 |
| 阶段 3（P1 凭据、存储与资源） | `R2-3`、`R2-8`、`R4-6` | keyring/自动解锁策略明确；写入去抖；会话/任务/远程打开资源有上限与清理 |
| 阶段 4（P1 Web 与测试） | `R3-5`、`R4-7`、`R2-9` | 长轮询限流/按域唤醒；Web 安全头/slowloris/部署边界；回归测试补齐并稳定 |
| 阶段 5（P1 工程/治理与文档） | `R4-8`、`R4-9`、`R4-11`、`R4-12`、`ISSUE-003` | 依赖/协议/codec 门禁；CI/发布/许可证；测试可观测性；分支保护/DCO/发布流程与文档对齐；文档与实现一致 |
| 阶段 6（P2 边界） | `R3-8`、`R3-9`、`R3-10`、`R3-11`、`ISSUE-004`、`ISSUE-005`、`ISSUE-006`、`ISSUE-007` | Web Cookie/认证边界、更新检查隐私、端口转发/SOCKS5、监视/标题边界、Web 帧/诊断/选区与预览预取改进及测试通过 |

> 同阶段内可按依赖并行/拆分提交；每次完成实现后按 `iteration-workflow.md` 执行完整 Rust/Flutter/Web 与版本检查。文档/CHANGELOG 变更按用户审阅要求保持未提交，不自行 push/tag。


### 3.1 2026-12-29 全量检视新增问题建议顺序

| 顺序 | 条目 | 完成标志 |
|------|------|----------|
| 第 1 批（启动/数据/安全 P0） | `ISSUE-013`、`ISSUE-009`、`ISSUE-010`、`ISSUE-011`、`ISSUE-012`、`ISSUE-014` | 启动失败有可见错误界面；编辑器不再静默丢数据；SFTP/拖拽不可逃逸目标目录；超大 CSI 不冻结；发布产物与启动/质量门禁能拦截坏包并修正下载入口 |
| 第 2 批（Web/终端/编辑器 P1） | `ISSUE-016`、`ISSUE-017`、`ISSUE-018`、`ISSUE-019`、`ISSUE-020`、`ISSUE-021`、`ISSUE-022`、`ISSUE-024` | PTY resize 不阻塞不 OOM；Web 同机跨端口 CSRF/输入乱序/编辑器窗丢编辑/长轮询绕过修复；并发编辑有 revision 保护；配置可清空；外部输入不 panic |
| 第 3 批（发布/Windows P1） | `ISSUE-015`、`ISSUE-023` | Windows 主程序路径误判与独立编辑器入口可用；Release notes/tag 来源/生成物/锁文件门禁完整 |
| 第 4 批（P2 稳定化） | `ISSUE-025`~`ISSUE-029` 及既有活跃项补充 | IPC/偏好/前端一致性/本地化/文档链接/打包供应链问题收口 |

## 4. 待办详情

### 4.1 P0 待办

<a id="r3-1"></a>
### R3-1 SFTP 断点续传身份校验与原子覆盖
- **状态**：进行中
- **优先级**：P0
- **来源**：第三轮检视（v1.2.8）
- **关联**：新增
- **进展**：已实现 part 元数据校验（源/目标身份，不匹配丢弃重传）、上传/下载成功后备份替换并失败恢复、下载结果长度校验、SFTP 文件传输全局 4 路信号量、远端到远端唯一私有临时目录与全路径清理；仍需补完整 SFTP 故障/旧 part 回归测试与并发冲突 part 路径细化。

- **2026-12-29 全量检视补充**：SFTP 覆盖上传/下载在临时文件替换后未保留原目标权限（`crates/rsterm-connection/src/sftp_mux.rs:623-735,839-899`），原 0600/可执行权限可能被改写；SFTP READDIR 名称与拖拽路径遍历问题另行登记为 `ISSUE-011`。
- **现状**：
  - `sftp_mux.rs` 的 `local_part_path` / `remote_part_path` 只按文件名生成固定 `.rsterm-part` 路径，续传只比较 part 文件大小；源文件或目标文件变化后会拼接出损坏文件。
  - `download_file` 在本地目标文件大小等于远端大小时直接判定完成，未校验远端元数据/内容一致性；`upload_file` / `download_file` 递归目录时每个层级各自以 `FuturesUnordered` 限制 4 路，嵌套后会突破全局 4 路。
  - `transfer/execution.rs` 的 `resolve_local_dest` / `resolve_remote_dest` 在 `Overwrite` 策略下于传输开始前删除旧目标；SFTP 上传/下载提交时也存在先删目标再 rename 的行为，失败/取消/网络中断可能丢失原文件。
  - 远端到远端复制使用固定 `rsterm-copy-job-{job_id}-{index}` 临时目录，且仅在成功时清理，失败/取消会残留。
- **目标**：
  1. 为 part 保存并校验源/目标身份信息（至少包含格式版本、源原始大小与 mtime 或稳定摘要/标识、目标身份/大小；能取得摘要时优先校验内容摘要）；part 与当前源/目标元数据不匹配、旧格式不可识别或校验失败时丢弃并从头传输，禁止盲目拼接；提交前再次校验源/目标快照，下载完成后校验远端元数据/长度与写入结果一致。
  2. 覆盖传输不得提前删除旧目标：目标先写入唯一临时文件，全部写入、校验并 `sync` 成功后再原子替换；服务器支持 `posix-rename@openssh.com` 时使用扩展原子替换，不支持时保留旧文件备份，失败/取消/中断时恢复旧目标并清理临时文件；补原目标保留、覆盖失败恢复与中断重试测试。
  3. 引入作业级全局并发信号量（含目录递归与远端到远端复制），确保全任务同时在途传输不超过 4 路；并行任务不得共享冲突的 part/临时路径；取消时停止调度并清理本次创建的临时文件。
  4. 远端到远端复制使用私有唯一临时目录（按 job/attempt 隔离），成功、失败、取消路径都清理；补清理测试。
- **涉及文件**：`crates/rsterm-connection/src/sftp_mux.rs`、`crates/rsterm-connection/src/sftp_endpoint.rs`、`crates/rsterm-fs/src/sftp.rs`、`crates/rsterm-session-core/src/transfer/execution.rs`。
- **验收标准**：
  - 测试使用临时目录与本地 mock/嵌入式 SFTP 路径，不依赖真实 SSH 主机。
  - 覆盖旧 part 无身份信息、源文件大小/mtime 变化后重传、下载远端元数据变化/大小不符时不误判完成、覆盖失败保留原目标、取消/失败后临时文件清理、目录嵌套并发峰值不超过 4、远端到远端失败/取消临时目录清理。
  - 现有冲突策略 `skip/rename/overwrite`、续传与进度测试不回归。

<a id="r4-1"></a>
### R4-1 持久化打开/迁移/加密与多进程可靠性
- **状态**：进行中
- **优先级**：P0
- **来源**：独立架构与开源成熟度检视（v1.2.8）
- **关联**：补强 R2-3/R2-8/R3-7
- **进展**：已实现打开/迁移 fail-closed、迁移前备份与事务/版本上限拒绝、唯一临时文件原子写、跨进程 `app.db.lock`、batch 落盘失败回滚、偏好原子写/损坏隔离及 `RSTERM_DB_PASSWORD` 服务端解锁；剩余待补 UI 状态展示与更完整加密迁移/故障注入验收。

- **2026-12-29 全量检视补充**：`enable_encryption` 先覆盖 `app.db` 再写 meta/key，崩溃窗口可能永久丢失密钥且回滚失败仅 `let _ =`（`crates/rsterm-data/src/persist/mod.rs:359-370`）；`database_needs_unlock` 在 encrypted 文件存在但 meta 缺失时返回 `false`（`db_security.rs:299-314`）；单条 CRUD 在 `save_locked` 失败后不回滚内存 SQLite，产生未落盘幽灵状态（`persist/mod.rs:561-709`）。
- **现状**：
  - `crates/rsterm-data/src/persist/mod.rs::open` 对数据库反序列化失败、schema 迁移失败仅记录 `info!`，随后仍可能在 `!write_blocked` 下 `migrate_legacy_data()`/`flush()`，将空白或半迁移状态写回原文件；`schema::migrate` 无单事务包裹、无迁移前备份、未拒绝 `user_version > SCHEMA_VERSION`。
  - `db_security.rs::write_atomic` 使用固定 `<path>.tmp`，Windows 在 `rename` 前先 `remove_file` 目标，崩溃窗口会丢数据库；`Persist::batch` 在 `save_locked` 落盘前已释放 savepoint，落盘失败后内存变更仍保留；偏好 `prefs.json` 使用非原子 `std::fs::write`，解析失败回退默认值并覆盖。
  - 无跨进程文件锁/单写者协调，桌面与 `rsterm-server` 同时打开完整内存副本会产生最后写入覆盖；加密库在自动解锁密钥不可用时，`rsterm-server` 直接 `create_engine()`，缺少可用解锁入口。
  - 加密状切换（`enable_encryption`/`disable_encryption`/`change_encryption_password`）跨 `app.db`/`db.meta.json`/`db.key` 多文件更新，失败可能不一致。
- **目标**：
  1. 打开/迁移改为 fail-closed：读取、解密、反序列化或迁移失败时禁止覆盖原文件，保留损坏库/备份并向上报告状态；迁移前备份、迁移步骤包在单事务内、拒绝高于当前代码支持的 schema 版本；`load_meta`/`load_auto_key` 错误不得静默吞掉。
  2. 原子写盘改为唯一临时文件 + 同步 + 平台原子替换（Windows 使用 `ReplaceFileW` 或等价策略），并加跨进程文件锁/单写者协调（或明确多进程协议）；`batch` 保证落盘失败时内存回滚或可重放一致；偏好文件同样原子写 + 备份/损坏隔离。
  3. 为加密库提供运行时解锁接口或服务端明确启动解锁流程（交互/环境变量/拒绝启动并说明原因），明确关闭自动解锁与 keyring 的关系（与 R3-7b 联动）；加密开关/改密跨文件更新具备崩溃恢复或备份回滚。
- **涉及文件**：`crates/rsterm-data/src/persist/{mod.rs,db_security.rs,db/schema.rs}`、`crates/rsterm-data/src/prefs/**`、`flutter/rust/src/api/engine/**`、`crates/rsterm-server/src/{main.rs,rpc.rs}`。
- **验收标准**：新增损坏库/反序列化失败/迁移失败回滚与备份、`user_version` 过高拒绝、写盘失败注入的 batch 一致性、偏好损坏备份、进程间锁/双打开测试；加密库无需自动密钥时 Web 服务/unlock 流程有明确测试。平台相关原子替换路径需至少平台条件测试或可注入抽象测试。

<a id="r4-2"></a>
### R4-2 终端解析器缓冲区硬上限与 fuzz
- **状态**：待验收
- **优先级**：P0
- **来源**：独立架构与开源成熟度检视（v1.2.8）
- **关联**：新增
- **进展**：已为 OSC/DCS/CSI/ESC 缓冲区增加硬上限与超限丢弃恢复，新增超长序列及确定性伪随机压力测试（81 项终端测试通过）；未引入独立 `cargo-fuzz` 工程。

- **现状**：`crates/rsterm-terminal/src/parser.rs` 仅对 OSC 设置 `MAX_OSC_BYTES`；`dcs_buf`、CSI/DCS `params`/`intermediates` 可持续增长，恶意或异常远端输出可耗尽内存；解析在 `Engine::tick` 持锁期间执行会放大影响。
- **目标**：
  1. 为 DCS 负载、CSI/DCS 参数数量与长度、intermediate 字节、未知/长序列及 UTF-8 pending 等所有持留缓冲区设置硬上限；超限后安全消费并丢弃该序列，保持解析器状态可恢复、不崩溃、不再分配无界内存。
  2. 增加超长 DCS/CSI/OSC、参数字节洪泛、未终止序列和状态恢复回归测试；增加可本地运行的 fuzz/确定性伪随机压力测试目标（`cargo-fuzz` 或等价），防止后续回归。
  3. 避免在 Engine 全局锁内执行大段解析（与 R4-5 联动）。
- **涉及文件**：`crates/rsterm-terminal/src/parser.rs`、终端测试与 fuzz target。
- **验收标准**：新增上限边界/超限恢复/超长输入测试与 fuzz 入口；确保无 panic、无无界内存增长，现有终端解析/屏幕测试通过。

<a id="r4-3"></a>
### R4-3 本地复制/移动、编辑器保存与路径安全
- **状态**：进行中
- **优先级**：P0
- **来源**：独立架构与开源成熟度检视（v1.2.8）
- **关联**：补强 R3-1
- **进展**：已新增跨平台路径/保留名校验、本地复制/移动/编辑保存原子临时文件替换、目录复制使用已访问目录集合防止符号链接环路；按设计要求递归文件夹传输不设深度/文件数/总字节上限；本地与远端 `write_bytes` 已走原子替换；冲突检测仍为大小+mtime，待补内容摘要与完整失败恢复测试。

- **2026-12-29 全量检视补充**：终端侧栏 `file_panes.rs:22-103`、`sidebar_files.rs:462-685`、`sftp_mux.rs:590-620,937-950` 仍有跟随符号链接递归/无 visited 与 overwrite 先删目标的旧实现；`dir_size` 递归未见环路保护；SSH 密钥导出非原子见 `R4-4` 补充。
- **现状**：
  - `crates/rsterm-fs/src/local.rs` 的本地复制直接 `File::create(dst)` 覆盖目标且无临时文件/回滚，取消或失败会留下半截目标；跨文件系统移动依赖先复制后删源。
  - `flutter/rust/src/api/engine/file_text_editor.rs::files_text_save` 本地保存用 `std::fs::write`、远端用 `write_bytes` 直接截断目标；`file_editor.rs` 外部编辑器保存同样直接写；冲突检测仅比较大小+mtime，文档却称“原子写盘”。
  - `copy_dir_recursive_progress`/`collect_local_plan` 跟随目录符号链接且无 visited 集合、深度/数量上限，可形成递归环/磁盘膨胀。
  - `crates/rsterm-fs/src/lib.rs` 路径校验未覆盖 Windows 盘符相对前缀（如 `C:foo`）、ADS `:`、保留设备名（CON/NUL 等）、末尾空格/点等跨平台语义。
- **目标**：
  1. 统一本地/SFTP 安全写入助手：唯一临时文件（私密权限）→ 写入/sync → 校验 → 原子替换/备份回滚；本地复制/移动、编辑器保存、外部保存与覆盖传输共用该语义；保存冲突检测在可行时使用内容摘要/稳定快照而非仅大小+mtime，失败保留原文件。
  2. 递归复制/遍历增加明确符号链接策略、visited 集合、深度/文件数/总字节上限与错误报告，避免环和无限扩张。
  3. 统一跨平台名称/相对路径校验（拒绝盘符相对路径、ADS/冒号、Windows 保留名、末尾点/空格、控制字符等），在创建/重命名/上传目标路径一致应用并补边界测试。
- **涉及文件**：`crates/rsterm-fs/src/{local.rs,lib.rs}`、`crates/rsterm-session-core/src/transfer/execution.rs`、`crates/rsterm-connection/src/sftp_mux.rs`、`flutter/rust/src/api/engine/{file_text_editor.rs,file_editor.rs}`。
- **验收标准**：覆盖写入失败/取消保留原文件、编辑器本地+远端保存失败恢复、冲突内容校验、符号链接环终止、Windows 超长/保留名/ADS/盘符边界（平台条件测试）、跨平台路径校验一致性测试；不依赖真实 SSH/外网。

<a id="r4-4"></a>
### R4-4 凭据删除残留、临时权限与 Android 发布安全
- **状态**：进行中
- **优先级**：P0
- **来源**：独立架构与开源成熟度检视（v1.2.8）
- **关联**：补强 R2-3/R3-1
- **进展**：已启用 SQLite `secure_delete` 并验证删除凭据无明文残留，本地 `.rsterm-part` 使用 0600，Android 已关闭自动备份，打开/拖拽/远端复制临时目录改为 0700 私有目录，编辑器 IPC 拒绝空 configDir 相对路径回退；Windows argv、POSIX endpoint 创建窗口、shell rc 安全创建、Android 正式签名与 APK CI 检查待补。

- **2026-12-29 全量检视补充**：SSH 密钥导出先 truncate 私钥再写公钥且无临时文件/回滚，第二次写入失败可能损坏已有私钥（`crates/rsterm-connection/src/ssh_keys.rs:193-236,397-420`）；本地终端子进程继承 `RSTERM_WEB_TOKEN`/`RSTERM_DB_PASSWORD` 等进程环境（`main.rs:46-49`、`local.rs:138-146`）。
- **现状**：
  - SQLite 未设置 `secure_delete`/删除密钥后未 `VACUUM`，删除/更新的密码和私钥可能残留在数据库空闲页。
  - 本地 `.rsterm-part`、`rsterm-open-*`、`rsterm-drag-*` 等临时文件/目录使用默认权限（通常 0644/0755），本地/bash/zsh 临时 rc 使用可预测名称并通过 `fs::write` 写入；IPC endpoint 用外部 `chmod` 存在窗口，`configDir` 为空时 endpoint 回退相对路径；Windows 编辑器 IPC 通过命令行 argv 传递 token。
  - Android manifest 含 `MANAGE_EXTERNAL_STORAGE`、`REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` 等宽权限且未设置 `allowBackup`/数据提取规则；release 构建无签名配置时回退 debug 签名，APK btleplug 检查脚本未接入 CI。
- **目标**：
  1. 数据库启用 `secure_delete`（或迁移/删除时重建与 `VACUUM` 清理残留页），删除/轮换密钥后验证旧明文不残留在序列化数据库；加密状态文件切换保持原子/可恢复。
  2. 统一私密临时文件/目录助手（Unix 0700/0600、`create_new`/`O_EXCL`、避免可预测符号链接目标；启动/关闭清理过期临时目录）；IPC endpoint 直接以安全权限创建、移除相对路径回退；Windows IPC token 改继承管道而非 argv。
  3. Android 明确关闭/排除自动备份敏感数据，复核并说明敏感权限用途；release 无正式签名配置时失败或显式阻止发布，不使用 debug 签名冒充正式版；CI 运行 APK 内容/btleplug 检查脚本（依赖配置按用户确认）。
- **涉及文件**：`crates/rsterm-data/src/persist/**`、`crates/rsterm-fs/src/**`、`crates/rsterm-connection/src/local.rs`、`flutter/rust/src/api/engine/**`、`flutter/lib/src/app/editor_ipc_server.dart`、`flutter/android/**`、`.github/workflows/**`。
- **验收标准**：删除凭据后原始 db 字节无旧明文残留测试；临时文件权限/符号链接/O_EXCL/清理测试；IPC 权限与无相对路径回退测试；Android manifest/gradle/CI 配置检查；跨平台待验证项如实标注。

<a id="issue-008"></a>
### ISSUE-008 FRB 动态库加载名回退 `UNKNOWN` 导致桌面端/Android 启动无窗口
- **状态**：待验收
- **优先级**：P0
- **来源**：用户反馈（1.3.2/1.3.3 Windows 进程驻留无界面）
- **关联**：`R4-9`（CI/发布门禁）、`R4-10`（文档/发布流程）
- **进展（1.3.4）**：已定位并修复：1.3.1 的生成绑定 `stem: 'rust_lib_rsterm'` 正常；`805108a` 起 FRB codegen 在 `cargo metadata` 失败/离线缓存缺平台 crate 时静默回退 `stem: 'UNKNOWN'`（v1.3.2/v1.3.3 发布包 `app.so` 均包含 `UNKNOWN.dll`），`RustLib.init()` 在 `runApp()` 前抛出动态库加载失败，原生窗口保持隐藏且进程驻留。已重新运行 FRB codegen 恢复 `stem: 'rust_lib_rsterm'`，新增 `flutter/test/frb_loader_config_test.dart` 回归测试，并在 `docs/iteration-workflow.md`/工作流 skill 记录生成后的检查要求。待用户在 Windows/Linux 实际运行 1.3.4 验收；本地无 Windows 运行环境，已完成 Linux/Flutter 门禁验证。
- **现状**：
  - 事实：`flutter/lib/src/rust/frb_generated.dart` 的 `kDefaultExternalLibraryLoaderConfig.stem` 在 v1.3.2/v1.3.3 为 `UNKNOWN`；FRB 生成器 `compute_default_external_library_stem` 依赖 `cargo metadata` 推导 crate 名，失败时静默使用 `UNKNOWN`。`RustLib.init()` 据此加载 `UNKNOWN.dll`（Windows）/`libUNKNOWN.so`（Linux/Android），而包内实际为 `rust_lib_rsterm.dll`/`librust_lib_rsterm.so`。
  - 事实：Windows 1.3.2/1.3.3 release zip 的 `data/app.so` 含 `UNKNOWN.dll` 字符串且无 `rust_lib_rsterm.dll` 加载名；`main()` 在 `await RustLib.init()` 处异常退出 Dart isolate 后未执行 `runApp()`，原生 runner 的首次帧回调永不触发，窗口不显示而进程继续存在。
- **目标**：所有发布平台（Windows/Linux/Android）的 FRB 生成绑定加载正确动态库；后续 codegen 若再次回退 `UNKNOWN` 必须被自动化门禁阻止。
- **涉及文件**：`flutter/lib/src/rust/frb_generated.dart`、`flutter/rust/src/frb_generated.rs`、`flutter/test/frb_loader_config_test.dart`、`docs/iteration-workflow.md`、`.opencode/skills/rsterm-workflow/SKILL.md`。
- **验收标准**：`flutter/lib/src/rust/frb_generated.dart` 的 `stem` 为 `rust_lib_rsterm` 且 `ioDirectory` 非 `UNKNOWN`；`flutter test` 包含并通过 `frb_loader_config_test`；Rust/Flutter/Web 全量门禁通过；用户在 Windows（与 Linux/Android 桌面/移动产物）实际启动 1.3.4 显示窗口。

<a id="issue-009"></a>
### ISSUE-009 编辑器增量同步失败丢弃待同步队列并可能保存旧内容
- **状态**：待验收
- **优先级**：P0
- **来源**：2026-12-29 全量检视（v1.3.4）
- **进展（1.3.4）**：已实现并本地测试：`_flushPageEdits` 仅在后端确认成功后移除队列前缀，失败/异常保留未确认编辑并阻止保存，页面重载/切页时重置确认状态；补充多页/编辑同步失败回归测试。
- **关联**：`R4-3`、`R4-5`
- **现状**：
  - `text_editor_actions.dart:503-561` 在发送前清空 `_pendingPageEdits`，任一 `filesTextApplyEdit` 返回 `!ok` 或抛异常就丢弃失败及其后的排队编辑；`queued.isEmpty && _pageHasUnsyncedEdits` 分支还会直接把未同步状态清为 false。
  - `text_editor_highlight.dart:57-70` 的 160ms 自动同步会触发该 flush，`text_editor_actions.dart:621-748` 的保存只检查 flush 返回 true 就调用 `filesTextSave` 并清 dirty，可能把 Rust 侧旧内容当成功保存。
  - 现有测试假桥恒返回 `ok:true` 且主要覆盖单页，失败/异常/多页路径没有回归测试。
- **目标**：只有后端确认成功的编辑才出队；失败/超时/异常时保留未确认编辑并标记冲突或重新同步，保存必须 fail-closed；覆盖虚拟模式、普通模式、多页。
- **涉及文件**：`flutter/lib/src/features/files/{text_editor_actions.dart,text_editor_highlight.dart,text_editor_virtual.dart}`、`flutter/test/text_editor_virtual_test.dart`。
- **验收标准**：注入 `filesTextApplyEdit` 返回失败/异常/前成功后失败，断言 dirty 不清除、保存被阻止或重新同步后再保存，后端最终内容与本地一致。

<a id="issue-010"></a>
### ISSUE-010 关闭会话/退出应用/独立编辑器未保护未保存文档
- **状态**：待验收
- **优先级**：P0
- **来源**：2026-12-29 全量检视（v1.3.4）
- **进展（1.3.4）**：已实现：关闭会话/批量关闭/退出/独立编辑器 IPC 增加未保存文档确认握手（取消则中止关闭，不静默 kill），快照刷新不静默移除 dirty 文档；`requestCloseDocuments` 与编辑器回调已接通。后续补强：Android 通知栏退出 `exitFromNotification` 也先走统一未保存文档确认（取消保持运行），并增加 IPC 断连快速结束握手测试。
- **关联**：`R4-6`、`ISSUE-019`
- **现状**：
  - 主窗口关闭与系统退出直接 `EditorIpcServer.stop()`（`shell.dart:378-382`、`app.dart:132-149`）；Windows 连接 `process.kill()` 无保存确认（`editor_ipc_server.dart:65-72,151-158`），Linux/macOS 编辑器进程成为孤儿且未收到 `main_closed`。
  - `close_session`/`closeSessions` 不检查会话关联 dirty 文档（`app_controller_sessions.dart:105-128`）；Rust 侧销毁全部 text_edits（`sessions.rs:225-265`）；独立编辑器刷新 snapshot 时直接移除消失文档，不检查 `dirty`（`app_controller_editor.dart:347-359`）。
  - Android/同进程退出 `PopScope(canPop: controller.sessions.isEmpty)` 与退出确认只统计会话，不检查 `editorDocuments` dirty；已有 `closeAllEditorDocuments` 未接入退出路径。
- **目标**：会话关闭、应用退出、编辑器断连前执行统一未保存文档确认/保存/放弃/取消流程；取消则不关闭；超时不得静默 kill/丢编辑；保留恢复或备份路径。
- **涉及文件**：`flutter/lib/src/app/{app.dart,shell.dart,app_controller_sessions.dart,app_controller_editor.dart,editor_ipc_server.dart,editor_ipc_client.dart}`、`flutter/lib/main.dart`、`flutter/rust/src/api/engine/sessions.rs`。
- **验收标准**：覆盖 dirty 文档下关闭会话/退出/批量关闭/编辑器断连的取消、保存、放弃、超时路径；断言取消不销毁后端文档、放弃后才移除、无静默 kill。

<a id="issue-011"></a>
### ISSUE-011 SFTP READDIR 与拖拽名称路径遍历可任意写本地文件
- **状态**：待验收
- **优先级**：P0
- **来源**：2026-12-29 全量检视（v1.3.4）
- **进展（1.3.4）**：已实现并测试：SFTP READDIR 名称与 `files_prepare_drag` 统一单段名校验，拒绝绝对路径/分隔符/`.`/`..`/NUL；递归下载与目录大小遍历拒绝恶意名称。
- **关联**：`R3-1`、`R4-3`
- **现状**：
  - `crates/rsterm-connection/src/sftp_mux.rs:753-783` 递归下载直接 `local.join(entry.file_name())`，恶意 SFTP 服务端返回 `../../` 或绝对路径可逃逸目标目录。
  - `flutter/rust/src/api/engine/file_operations.rs:213-292` 的 `files_prepare_drag` 未校验 `names` 直接 join `temp_dir`/`cwd` 并下载；`terminal_files_prepare_drag` 已有校验但另一条路径遗漏。
- **目标**：所有远端条目名和拖拽名称只允许单段相对名，拒绝 `/`、`\\`、`.`、`..`、NUL、绝对路径；最终目标做边界校验确保位于根目录/临时目录内；失败清理临时文件。
- **涉及文件**：`crates/rsterm-connection/src/sftp_mux.rs`、`flutter/rust/src/api/engine/{file_operations.rs,sidebar_files.rs}`、相关测试。
- **验收标准**：伪 SFTP 注入恶意 READDIR 名和恶意拖拽参数，断言目标根外无文件创建/覆盖、操作返回错误并清理临时目录。

<a id="issue-012"></a>
### ISSUE-012 终端 CSI 超大数值参数导致 CPU 占用或溢出
- **状态**：待验收
- **优先级**：P0
- **来源**：2026-12-29 全量检视（v1.3.4）
- **进展（1.3.4）**：已实现并测试：CSI 计数参数按屏幕行列/区域上限 clamp，光标与擦除运算使用饱和算术；新增 `u64::MAX`、负数及超大 `L/M/P/@/S/T` 回归测试。
- **关联**：`R4-2`、`R4-5`
- **现状**：
  - `parser.rs:51-55,367-371` 只限制参数数量/缓冲区，不限制单个 CSI 数值；`screen/handler.rs:169-221` 多个光标运算直接与 `n` 相加，`handler.rs:293-336` 的 `L/M/P/@` 按参数值直接循环。
  - 远端输出 `CSI 999999999L` 等会在持有 Engine 锁的 tick 中执行海量循环；超大 `B/E` 等在 debug 还可能触发 usize 溢出 panic。
- **目标**：计数类 CSI 参数按屏幕尺寸/区域/缓冲区上限 clamp，光标运算使用饱和算术，批量操作改为有界切片或直接截断，禁止对固定尺寸行无限 insert/remove。
- **涉及文件**：`crates/rsterm-terminal/src/{parser.rs,screen/handler.rs,screen.rs}`、终端测试。
- **验收标准**：新增 `usize::MAX`/超大 `L/M/P/@S/T` 与光标移动测试，断言有限时间完成、无 panic、屏幕状态符合 clamp 规则；现有终端测试通过。

<a id="issue-013"></a>
### ISSUE-013 启动期异常无可见错误界面且 EditorIpcServer 失败阻断主界面
- **状态**：待验收
- **优先级**：P0
- **来源**：2026-12-29 全量检视（v1.3.4）
- **进展（1.3.4）**：已实现并测试：`main()` 顶层捕获启动异常并渲染最小 `StartupErrorApp`；`EditorIpcServer.start` 失败降级为主界面可用；新增隐藏 `--smoke-test` 启动检查。
- **关联**：`ISSUE-008`、`R4-1`
- **现状**：
  - `flutter/lib/main.dart:44-121` 在 `runApp()` 前依次 `await RustLib.init()`、`desktopWindow.init()`、`L10n.load()`、`createEngine()/bootstrap`、`EditorIpcServer.start()`，没有顶层 try/catch；Windows/Linux runner 只有首帧回调才显示窗口，任一异常会留下无窗口进程或空白界面。
  - `editor_ipc_server.dart:111-148` 在 `configDir` 为空、`ServerSocket.bind` 或写 endpoint 文件失败时抛出异常，`main.dart:115-121` 未捕获；编辑器 IPC 非主功能却可阻断主程序。
  - 错误处理在 `RustLib.init` 之后才安装；Android 启动期原生动态库加载异常也缺少可见降级路径。
- **目标**：尽早安装启动错误记录；将启动初始化放入可捕获门控或先 `runApp` 启动门/错误页；失败时显示可读错误、日志路径、重试/退出；`EditorIpcServer.start` 失败降级为独立编辑器不可用而非阻断主界面；清理半初始化资源/定时器。
- **涉及文件**：`flutter/lib/main.dart`、`flutter/lib/src/app/{editor_ipc_server.dart,app.dart}`、`flutter/lib/main_web.dart`（参考错误门）、桌面 runner。
- **验收标准**：注入 `RustLib.init`/bootstrap/`EditorIpcServer.start` 抛错，断言进入可重试错误页或主界面仍可用；只读配置目录/空 configDir 桌面启动不无窗口驻留。

<a id="issue-014"></a>
### ISSUE-014 发布产物缺 FRB/动态库/启动校验且下载入口仍指向坏版本
- **状态**：待验收
- **优先级**：P0
- **来源**：2026-12-29 全量检视（v1.3.4）
- **进展（1.3.4）**：已实现：`check-release-assets.sh` 绑定 VERSION 并校验 tar/zip/deb/APK 内动态库、FRB loader/UNKNOWN 字符串与 APK 内容；CI 抽取/检查发布资产；README/安装/排障/SUPPORT 已加 1.3.2/1.3.3 禁止下载提示与 1.3.4 说明。1.3.4 发布后补强：运行时冒烟仅在 Release 开启，覆盖 Linux bundle/tarball/AppImage/deb、Windows bundle/portable zip/静默安装、Web tarball/AppImage 的首次窗口帧/标记与 HTTP 登录/RPC 检查。
- **关联**：`ISSUE-008`、`R4-9`、`R4-11`
- **现状**：
  - 1.3.2/1.3.3 坏包通过全部质量/构建/发布门禁：`frb_loader_config_test` 只检查源码字符串；`check-release-assets.sh:24-80` 只校验文件名模式与存在；`reusable-build.yml:239-257` 只检查 APK btleplug 类；无产物内 `UNKNOWN.dll`/`libUNKNOWN.so`、动态库存在性、资产完整性或最小启动冒烟。
  - `README.md`/`README.zh-CN.md`、中英文安装与排障、`SUPPORT.md` 仍通用指向 GitHub Releases/Latest；`v1.3.3` 目前仍是 GitHub Latest（虽已在 Release body 标注警告），下载入口未拦截。
- **目标**：新增统一产物校验脚本（检查包内动态库、AOT snapshot 不含 `UNKNOWN`、第三方声明、版本/ABI、Android release 签名/versionName/versionCode 等）并在 Master CI 与 Release 共享执行；增加 Linux/Windows/Web 最小启动冒烟；Release 前评估调整 Latest 或明确固定到可用版本；同步 README/安装/排障/SUPPORT 的坏版本警告与修复版本链接。
- **涉及文件**：`.github/workflows/{reusable-build.yml,master-ci.yml,release.yml}`、`scripts/{check-release-assets.sh,新增产物校验脚本}`、`packaging/**`、`README*.md`、`docs/user-guide/**`、`SUPPORT.md`、`docs/release-process.md`。
- **验收标准**：构造坏产物/错误 stem 时脚本失败；正常 1.3.4 产物通过；README/安装入口明确提示 1.3.2/1.3.3 不可用；Linux/Web 冒烟在 CI 可运行、Windows 至少产物检查，平台限制如实记录。

### 4.2 P1 待办

<a id="r2-2"></a>
### R2-2 Engine 锁治理与 panic 中毒防护
- **状态**：进行中
- **优先级**：P1
- **来源**：第二轮检视（v1.2.7）
- **关联**：R3-7a、R4-5 继续扩展
- **进展**：Engine 147 处 `.lock().unwrap()` 已全部替换为可恢复 `lock_recover`（含中毒注入单测）；`Persist` 改为 `Arc`，连接/用户/配置/密钥等数据库落盘在全局状态锁外执行；SFTP 创建/重命名/删除与 `close_session` 临时目录清理移出锁；剩余 State 按域拆分与完整锁/延迟基准待补。

- **现状**：
  - `flutter/rust/src/api/engine.rs` 仍是 `OnceLock<Arc<Mutex<State>>>` 全局单锁；`flutter/rust` 中约 154 处 `.lock().unwrap()`，全仓库非测试路径约 195 处 `unwrap()/expect()`。
  - 持有全局锁期间若发生 panic 会导致锁中毒，后续所有 `.lock().unwrap()` 持续 panic。
- **目标**：
  1. 在入口层提供安全锁获取 helper：遇到中毒时记录日志并恢复（或返回可控错误），优先消除 Engine 侧 `.lock().unwrap()`；
  2. 将长耗时工作移出全局锁：大文本页读取/保存、搜索、高亮调度、文件枚举、SFTP/传输准备、数据库序列化等；
  3. 评估按领域拆分状态或改用 `RwLock`（会话/配置持久化/编辑器），减少 UI 轮询与后台任务互相阻塞；
  4. 用多会话 + 200 MiB 日志 + 高频高亮查询场景评估锁等待与帧延迟。
- **验收标准**：
  - 目标路径锁中毒后可恢复或返回错误，新增注入测试；
  - 非测试路径 `unwrap/expect` 明显减少，Clippy 无告警；
  - 行为与现有测试一致，提供锁持有时间/延迟的简单测量结果。

<a id="r2-3"></a>
### R2-3 凭据系统收尾（安全）
- **状态**：待办
- **优先级**：P1
- **来源**：第二轮检视（v1.2.7）
- **关联**：R3-7b、R4-1 继续扩展

- **现状**：
  - `crates/rsterm-data/src/persist/secret_backend.rs` 的 `SystemKeyringBackend` 仍为 stub；
  - 未开启数据库加密时，连接/用户/SSH 密钥凭据仍存于 `app.db` 明文；
  - 数据库加密自动解锁依赖与 `app.db` 同目录的 `db.key`；尚无关闭自动解锁的选项（`docs/architecture.md` 已标注为后续项）；
  - `known_hosts` 写入权限（0700/0600）、文件锁、锁内复查与 `sync_all` 已在 1.2.8 完成；剩余为系统 keyring 与关闭自动解锁。
- **目标**：
  1. 接入系统 keyring（Linux Secret Service、Windows Credential Manager、Android Keystore），实现保存口令/自动解锁密钥的迁移或降级策略；
  2. 设置中增加“关闭自动解锁密钥，每次启动输入口令”的选项；
  3. 保持 1.2.8 已完成的 `.ssh` / `known_hosts` 权限、文件锁与并发写入测试不回归；
  4. 文档更新加密与凭据威胁模型。
- **验收标准**：
  - keyring 不可用时安全降级并提示，不阻断启动；
  - 自动解锁关闭后重启需输入口令，开启后行为保持兼容；
  - 既有 `known_hosts` 权限/并发写入测试保持通过；加密/非加密数据库旧格式兼容。

<a id="r2-8"></a>
### R2-8 数据库写入去抖评估
- **状态**：待办
- **优先级**：P1
- **来源**：第二轮检视（v1.2.7）
- **关联**：R3-7c、R4-1

- **现状**：`Persist::batch` 已合并批量写入，但单次变更仍整体序列化（并可能加密）落盘，高频偏好/连接字段更新存在写放大。
- **目标**：评估脏标记 + 短延迟合并落盘，退出/关键变更强制 flush；保证崩溃一致性与现有加密格式兼容（或提供迁移）。
- **验收标准**：高频单条写入基准有明显改善；断电/异常退出语义明确并有测试；旧数据库正常打开。

<a id="r2-9"></a>
### R2-9 第二轮测试补齐
- **状态**：进行中
- **优先级**：P1
- **来源**：第二轮检视（v1.2.7）
- **关联**：汇总 R3/R4 回归测试
- **进展**：已建立 `docs/testing.md` 测试分层/集成用例矩阵与稳定性规范；新增 8 个 Web 黑盒用例（认证/Host、静态安全头/ETag/HTTP Range、Secure Cookie 开关、重启持久化、单写者进程锁、按域长轮询唤醒/editorOnly/限流）与 4 个 Engine 集成用例（目录 CRUD/密码保留、本地文件操作/临时目录清理、锁中毒恢复、并发写不丢更新）；仍待补多客户端 delta/事件游标完整覆盖、Flutter 端到端与覆盖率门禁。

- 新增/加强：
  - Web 增量轮询 delta 正确性（多客户端、会话关闭、事件游标、长轮询/keep-alive）；
  - 高亮队列合并/取消/截断；
  - 主机密钥 prompt 取消、超时与并发；
  - 更新检查开关与离线行为；
  - `known_hosts` 权限与并发写入；
  - Flutter 关键交互集成/ widget 测试（终端输入、分屏/布局、文件操作、快捷键）逐步补齐。
- **验收标准**：CI 稳定，无真实外网/真实 `~/.ssh` 依赖，无 flaky。

<a id="r3-3"></a>
### R3-3 高亮 `WorkSlot` 丢唤醒竞争
- **状态**：待验收
- **优先级**：P1
- **来源**：第三轮检视（v1.2.8）
- **关联**：R2-4 后续修复
- **进展**：`WorkSlot` 已改为 `pending`/`queued` 同锁协议；新增受控交错 `take`/`replace`、取消与截断时序测试。

- **现状**：`crates/rsterm-highlight/src/worker.rs` 中 `pending` 与 `queued` 分开同步：`replace()` 先改 `pending` 再 `queued.swap(true)`，`take()` 先释放 `pending` 锁再 `queued.store(false)`。两者交错时新任务可能留在槽位中且永远不会再次入队。
- **目标**：
  1. 将 `pending` 与 `queued` 状态放入同一锁/同步协议，保证 `replace()` 与 `take()` 的原子性：要么新任务被本次入队，要么明确发现队列已存在并保证后续唤醒，不丢失调度。
  2. 明确 `clear`/取消/`truncated` 与 worker 退出的时序，避免取消后残留任务被重新入队。
- **涉及文件**：`crates/rsterm-highlight/src/worker.rs` 及相关测试。
- **验收标准**：
  - 增加可控制交错的并发回归测试（例如通过同步屏障/测试钩子固定 `take` 与 `replace` 顺序），证明不丢唤醒。
  - 补 `truncated`、取消、连续 revision 替换时序测试；现有高亮与编辑器测试通过。

<a id="r3-4"></a>
### R3-4 共享 SSH 会话 SFTP `JoinSet` 累积
- **状态**：待验收
- **优先级**：P1
- **来源**：第三轮检视（v1.2.8）
- **关联**：新增
- **进展**：主循环入口调用 `reap_finished_sftp_tasks`，新增 JoinSet 完成后回收测试；Shutdown 语义不变。

- **现状**：`crates/rsterm-connection/src/ssh.rs` 的 `sftp_tasks: JoinSet<()>` 只在 Shutdown/会话退出时 `join_next` 回收，长会话持续处理 SFTP 请求会使已完成任务在集合中累积。
- **目标**：
  1. 在处理新请求前或主循环中持续用 `try_join_next()` 回收已完成任务（或使用不保留结果的有界任务跟踪方式）；控制同时在途任务数量。
  2. 保持 Shutdown 时等待/清理在途任务的语义，避免取消路径泄漏。
- **涉及文件**：`crates/rsterm-connection/src/ssh.rs`。
- **验收标准**：
  - 新增长会话多请求测试，验证任务完成后从跟踪集合移除且不在会话期间累积。
  - 验证 Shutdown 仍等待或按约定终止在途任务，无 panic/资源泄漏。

<a id="r3-5"></a>
### R3-5 Web 长轮询资源模型与按数据域唤醒
- **状态**：待验收
- **优先级**：P1
- **来源**：第三轮检视（v1.2.8）
- **关联**：扩展 R2-1
- **进展**：`WebCache` 改为按会话/帧/文件/监视/传输/文本事件/主机密钥分域 generation；等待使用客户端可见域 `WaitKey`，`editorOnly` 忽略终端帧/监视/传输等无关变化；新增长轮询专用 `LongPollLimiter`、`--max-long-polls`/`--max-poll-wait-ms` 配置与超限 503，补按域唤醒与限流单测；仍有每连接 OS 线程模型待后续迁移。

- **现状**：
  - `rsterm-server` 每个连接仍占一个 OS 线程，长轮询默认等待 25 秒；当前只有全局 `max_connections`，没有单独的长轮询数量/等待限流，超限时无法区分返回 503。
  - `WebCache::generation` 在每次刷新时递增并 `notify_all()`；即使只有编辑器事件或无关会话变化也会唤醒所有等待者；`editorOnly` 客户端仍等待全局 generation。
- **目标**：
  1. 对长轮询数量、连接数、单次等待时间分别做有界限流，超限返回明确 503 并释放资源；中期/必要时迁移到有界异步或事件驱动模型，避免每个空闲长轮询长期占用独立 OS 线程（可分阶段交付，但需明确阶段边界与资源上限）。
  2. 将唤醒/版本改为按客户端可见数据域或游标差异通知：只有当前客户端关心的会话帧、文件列表、监视数据、文本事件或主机密钥提示变化时才唤醒，`editorOnly` 客户端不被无关终端/监视变化反复唤醒。
  3. 保留现有增量 delta 语义与 `webPoll` 契约，兼容已有客户端游标。
- **涉及文件**：`crates/rsterm-server/src/{main.rs,rpc.rs,state.rs,http.rs}`、`flutter/lib/src/app/bridge_web.dart` 及相关测试。
- **验收标准**：
  - 新增多客户端长轮询、keep-alive 复用、游标增量、长轮询/连接超限 503、无关变化不唤醒（含 `editorOnly`）测试。
  - 若采用异步/事件驱动阶段方案，需验证空闲等待不占独立线程或不产生忙轮询，并提供资源上限与行为兼容证明。

<a id="r3-6"></a>
### R3-6 主机密钥确认取消、生命周期绑定与并发去重
- **状态**：进行中
- **优先级**：P1
- **来源**：第三轮检视（v1.2.8）
- **关联**：原 R2-5 扩展
- **进展**：prompt handler 改为可替换/可清除；增加相同 `host:port+fingerprint` 并发去重（leader 只弹一次，等待者共享结果，leader panic 也收敛为拒绝）；保留 known_hosts 权限/锁/fsync；剩余待补连接取消/关闭与 pending prompt 生命周期绑定及可配置超时测试。

- **现状**（扩展 R2-5）：
  - `flutter/rust/src/api/engine.rs` 的 prompt 回调在 SSH 工作线程阻塞等待最长 120 秒；关闭会话/取消连接不会移除 pending prompt 或唤醒等待线程。
  - `crates/rsterm-connection/src/host_keys.rs` 的 `PROMPT_HANDLER` 为进程级 `OnceLock`，首个 Engine 注册后不可替换/隔离，测试与多 Engine 场景受限。
  - 并发的相同未知主机连接可能各自弹出相同指纹确认，缺少按 `host:port + fingerprint` 去重。
- **目标**：
  1. 为每次连接尝试建立可取消的 prompt handle；连接取消/关闭/超时时移除对应 pending prompt 并唤醒等待线程，保证资源清理。
  2. 主机密钥 prompt handler 可注入/按连接传递或可重置，不依赖进程级一次性 `OnceLock`；保留已知测试兼容路径。
  3. 并发相同未知主机（同 host/port/fingerprint）合并为单个待确认请求，等待者共享结果；不同指纹/主机不误合并，拒绝/超时正确传播。
  4. 保持既有 `known_hosts` 安全行为：`.ssh` 0700、`known_hosts` 0600、独占文件锁、锁内复查、`sync_all` 与 Shell 变更拒绝。
- **涉及文件**：`flutter/rust/src/api/engine.rs`、`flutter/rust/src/api/engine/sessions.rs`、`crates/rsterm-connection/src/host_keys.rs`、`crates/rsterm-connection/src/ssh.rs`。
- **验收标准**：
  - 使用临时 `known_hosts` 路径和本地 mock，不触碰真实 `~/.ssh`。
  - 覆盖接受、拒绝、超时、连接取消唤醒、并发相同主机去重、不同指纹不合并、关闭后无残留 prompt。
  - 现有 known_hosts 权限/并发写入测试继续通过。

<a id="r3-7"></a>
### R3-7 遗留架构项分阶段推进（R2-2 / R2-3 / R2-8）
- **状态**：进行中
- **优先级**：P1
- **来源**：第三轮检视（v1.2.8）
- **关联**：伞形跟踪 R2-2/R2-3/R2-8
- **进展**：`R3-7a`（Engine 锁与重活移出）和 `R3-7c`（批量/错误处理基础）已有实质性进展，详见 `R2-2`/`R4-5` 与 `R4-1`；`R2-3` keyring/关闭自动解锁与 R2-8 去抖仍待继续。

- **现状**：沿用第 6 节 R2-2、R2-3、R2-8 的问题描述；第三轮确认这些仍是 1.2.8 的主要长期架构风险，需避免一次性半成品大改。
- **目标（可按独立可交付单元拆批，每批单独验证/提交）**：
  1. **R3-7a（R2-2）**：先落地安全锁 helper 与中毒恢复、清理 Engine 非测试路径 `.lock().unwrap()`；再将搜索/高亮/文件枚举/传输准备/数据库序列化等长耗时工作移出全局锁；在保持 API 兼容前提下按领域拆分状态或采用更细粒度锁，并补充锁竞争/延迟测量。
  2. **R3-7b（R2-3）**：实现系统 keyring backend 或明确安全降级策略（不可用不阻断启动并提示）；增加“关闭数据库自动解锁、启动时输入口令”设置与持久化/迁移；更新凭据威胁模型文档。
  3. **R3-7c（R2-8）**：为高频单条偏好/连接更新增加脏标记与短延迟合并落盘，关键变更/退出强制 flush；保持崩溃一致性、加密格式与旧数据库兼容，补批量/失败回滚与写放大改善测试。
- **涉及文件**：`flutter/rust/src/api/engine.rs` 及 `engine/**`、`crates/rsterm-data/src/persist/**`、`crates/rsterm-session-core/**`、相关 Flutter 设置/状态投影。
- **验收标准**：每个子项独立满足 R2-2/R2-3/R2-8 原验收标准；未完成全部阶段前如实标注阶段进度，不将整项标记为已验收。

<a id="r4-5"></a>
### R4-5 Engine 同步 FFI 与锁内重 I/O
- **状态**：进行中
- **优先级**：P1
- **来源**：独立架构与开源成熟度检视（v1.2.8）
- **关联**：扩展 R2-2/R3-7a
- **进展**：23 个数据库/SFTP/清理相关 FFI 方法改为异步生成绑定（不再 `#[frb(sync)]` 阻塞 UI isolate）；`tick` 的本地监控采样移出全局状态锁；连接/配置/密钥持久化及 SFTP 文件操作在锁外执行；Engine 全部锁改为中毒恢复 helper；剩余完整 State 分域/actor 化、帧构建移出锁及慢操作基准待补。

- **现状**（扩展 R2-2/R3-7a）：
  - `flutter/rust/src/api/engine.rs` 全局 `OnceLock<Arc<Mutex<State>>>`，`engine/**` 约 154 处 `.lock().unwrap()`；约 66 个 `frb(sync)` 方法在 UI isolate 同步阻塞。
  - `save_connection`/`delete_connection`/`save_profile` 等在全局锁内执行整库序列化/加密/fsync；`files_create_dir`/`rename`/`delete` 在锁内同步操作 SFTP（单操作超时 120s）；`close_session` 锁内递归删除；`tick` 在锁内调用 `sample_local_status`（`/proc`、挂载点 statvfs）、目录枚举、终端解析；`terminal_frame` 锁内重建克隆整帧。
- **目标**：
  1. 将数据库写、SFTP/本地文件操作、递归清理、监控采样/目录枚举、完整帧构建等移出 Engine 全局锁与 UI 线程；重操作提供异步/后台任务 API 与加载/完成状态，兼容并同步更新 FRB/Web/bridge 契约。
  2. 引入统一安全锁 helper（中毒恢复或可控错误），清除 Engine 非测试路径 `.lock().unwrap()`；按会话/配置/编辑/监控/持久化拆分状态或采用 actor/命令队列，减少跨域阻塞并提供锁等待/持有时间测量。
  3. 保持公开 API/兼容层渐进迁移，不半成品切换；补中毒注入、慢操作 mock（假 SFTP/慢挂载/慢存储）与 UI/tick 不阻塞测试。
- **涉及文件**：`flutter/rust/src/api/engine.rs`、`flutter/rust/src/api/engine/**`、`flutter/lib/src/app/{bridge_*,app_controller*}.dart`、`crates/rsterm-session-core/**`、`crates/rsterm-data/src/persist/**`。
- **验收标准**：锁中毒恢复测试；模拟慢 SFTP/数据库写入/挂载点时异步接口不阻塞其他会话与 tick；API 契约与现有 Flutter/Web 测试通过；提供锁等待/帧延迟前后测量。

<a id="r4-6"></a>
### R4-6 资源上限与后台任务生命周期
- **状态**：进行中
- **优先级**：P1
- **来源**：独立架构与开源成熟度检视（v1.2.8）
- **关联**：扩展 R3-6/R4-5
- **进展**：远程文件的内部/外部打开路径新增 512 MiB 外部临时下载上限与边界测试；`rsterm-open-*`/`rsterm-drag-*`/`rsterm-copy-*` 临时目录统一使用 0700 私有目录助手；剩余会话/打开任务队列总上限、SSH/SFTP 复用与 200 MiB 基准待补。

- **2026-12-29 全量检视补充**：`files_navigate`/`tick`/`terminal_files_info` 等在全局 `state` 锁内执行 `list_dir`/`statvfs`/SFTP stat（`file_manager.rs:145-184`、`sessions.rs:354-405`、`sidebar_files.rs:319-329`）；`files_text_save` 持 `TextEditInner` 锁做远端写入，`editor_snapshot` 持 `State` 锁等待该锁（`file_text_editor.rs:282-308`、`open_files.rs:10-28`）；PTY resize 阻塞锁见 `ISSUE-016`。
- **2026-12-29 全量检视补充**：本地打开任务仅用 `metadata.len()` 判断 200 MiB 上限，读取循环无 `Take` 字节上限（`open_jobs.rs:363-396`）；取消已完成 external 打开任务未清理临时目录（`open_files.rs:273-285`）；Web 打开任务未取结果导致 `has_open_jobs` 忙轮询见 `ISSUE-020`。
- **现状**：
  - 无全局会话/连接/打开任务上限；每个 SSH 连接有独立 tokio runtime/线程；独立 SSH 文件管理器通过 `FileManagerSession::open_ssh` 另建 SFTP/SSH 连接，不复用终端连接。
  - `open_jobs.rs` 每次打开文件 `thread::spawn`；`edit_monitor` 每次检查也 spawn；远程文件 `>200 MiB` 走下载到临时文件路径但下载大小无上限；多个 200 MiB 文件并开会放大内存；高亮线程池默认占满可用 CPU；缺少持续内存/延迟基准。
- **目标**：
  1. 为会话/连接、打开任务、传输、监控任务、高亮工作线程设置可配置/合理默认上限，统一取消令牌与生命周期回收；限制远程大文件下载大小并在超限时先提示/拒绝。
  2. 统一临时文件清理（取消/失败/启动恢复）；评估 SSH 终端与文件管理器共享连接/认证提示或明确独立连接限制；补充 R3-6 prompt 取消和 R3-4 任务回收资源语义。
  3. 增加并发打开/切换大文件、传输/监控的资源预算与清理测试，输出 200 MiB 场景内存/延迟基线。
- **涉及文件**：`flutter/rust/src/api/engine/{open_jobs.rs,edit_monitor.rs,sessions.rs,file_operations.rs}`、`crates/rsterm-session-core/src/file_manager.rs`、`crates/rsterm-fs/src/sftp.rs`、`crates/rsterm-highlight/src/worker.rs`。
- **验收标准**：超限/取消/关闭后线程与临时文件被回收；远程超限下载拒绝并提示；并发大文件/多会话基准记录在案；现有传输/打开/编辑器测试通过。

<a id="r4-7"></a>
### R4-7 Web 可用性、安全头与部署边界
- **状态**：进行中
- **优先级**：P1
- **来源**：独立架构与开源成熟度检视（v1.2.8）
- **关联**：扩展 R3-5/R3-8
- **进展**：所有响应新增 `X-Content-Type-Options`/`Referrer-Policy`/`X-Frame-Options`/`Permissions-Policy`，HTML 响应增加 CSP；新增 `/healthz` 只读探针；请求解析增加 30 秒总读取截止时间防慢速占线；静态资源改为 64 KiB 分块流式发送并支持单段 Range/206/416/HEAD/Accept-Ranges（保留 ETag/304）；新增 `docs/web-deployment.md`（HTTPS 反向代理 Caddy/Nginx、systemd、容器、`Secure` Cookie、长轮询超时与安全边界）；剩余有界异步/事件驱动线程模型、压缩/认证限速/轮换与多标签提示隔离待补。

- **现状**（扩展 R3-5/R3-8）：
  - 已具备安全响应头/CSP、`/healthz`、请求总读取截止时间、静态流式响应与单段 Range、ETag/304、HTTPS 部署文档和常量时间 token 校验。
  - 尚未实现每连接线程模型替换、响应压缩、认证失败限速/审计/注销轮换以及多标签主机密钥提示隔离；明文公网部署仍应被文档明确禁止。
- **目标**：
  1. 为连接/请求设置总生命周期截止时间并检测慢读/限制每 IP 或全局请求速率；结合 R3-5 采用有界异步/事件驱动模型；静态资源流式发送、支持压缩/Range，控制并发内存。
  2. 增加合理安全响应头；token 长度/随机性检查与生成提示；提供注销/轮换与认证失败日志/限速（按部署需求），补健康检查端点；明确多标签/多客户端焦点与主机密钥提示隔离或去重协议。
  3. 文档明确“不要明文暴露公网”，补充反向代理 HTTPS/TLS、systemd/容器部署示例与 header 配置。
- **涉及文件**：`crates/rsterm-server/src/{main.rs,http.rs,rpc.rs,state.rs,static_files.rs}`、`flutter/lib/src/app/bridge_web.dart`、`flutter/lib/src/app/shell.dart`、Web 部署文档。
- **验收标准**：slowloris/慢读超时、静态大文件内存/流式/Range、安全头、健康检查、多标签提示去重、认证限速/审计测试；Web/Flutter 契约测试通过。

<a id="r4-8"></a>
### R4-8 依赖清理、headless Engine、协议版本与 codec 门禁
- **状态**：待办
- **优先级**：P1
- **来源**：独立架构与开源成熟度检视（v1.2.8）
- **关联**：扩展 P1-4/R3-7

- **2026-12-29 全量检视补充**：30 秒总读截止在 read 返回后才检查可被慢连接拖到约两倍（`http.rs:241-263,309-322`）；写侧仅单次 write 超时无总生命周期；HTTP 解析接受 `HTTP/1.10`、重复 Content-Length/Transfer-Encoding 覆盖、无 Expect 处理；未知 `/api/*` GET/HEAD 落入 SPA HTML 200；`/api/frame` 缺失 rev 默认 `u64::MAX`；token 未校验字符集/长度可直接拼入 Cookie（`main.rs:46-49`、`http.rs:73-76`）；Origin 端口问题见 `ISSUE-017`。
- **现状**：
  - `crates/rsterm-config/Cargo.toml` 依赖 `rsterm-connection` 仅为复用 SSH prompt 常量，配置层反向依赖连接层；`rsterm-server` 依赖 `rust_lib_rsterm`（`flutter/rust`），后者无条件编译 `frb_generated` 并链接 FRB 依赖。
  - `flutter/rust/src/api/engine/*` 约 8,600 行包含分页/搜索/打开任务/监控/文件编排业务，超出“薄 API/DTO”边界；Web/编辑器 IPC/FRB 无协议版本/能力协商；`web_json_codec.dart` 约 1,431 行、bridge_io/web 手写映射重复。
  - `scripts/generate_web_codec.py --check` 依赖外部 `dart` formatter；本机无 `dart` 时直接失败，formatter 版本变化也可能造成不可复现门禁。
- **目标**：
  1. 移除 `rsterm-config → rsterm-connection` 反向依赖（常量迁到 config/核心）；规划并分阶段将 Engine 运行时/业务迁至独立 headless crate 或 `rsterm-session-core`，让 `flutter/rust` 与 `rsterm-server` 只做薄适配并通过 feature 隔离 FRB 生成代码；不破坏现有 API，按阶段验证。
  2. 为 Web RPC/编辑器 IPC/bootstrap 增加协议版本/能力字段与兼容/降级策略，补 golden/字段集合契约测试防止 DTO 漂移。
  3. 将 Web codec 校验改为 hermetic：固定 Dart/格式化版本或在 Python 内产生确定性规范格式，容器/CI 与主机结果一致；补“无 dart 环境/不同格式”回归说明。
  4. 评估拆分仍超大的文件和重复桥接实现（如 bridge_web/codec/ssh_key_manager 等），设置维护边界，不混入功能改动。
- **涉及文件**：`crates/rsterm-config/Cargo.toml`、`crates/rsterm-server/Cargo.toml`、`flutter/rust/{Cargo.toml,src/lib.rs,src/api/engine/**}`、`scripts/generate_web_codec.py`、`flutter/lib/src/app/bridge_*.dart`、`crates/rsterm-session-core/**`、相关测试。
- **验收标准**：`cargo tree` 验证依赖方向；headless 目标可在不依赖 FRB/Flutter 胶水的条件构建/测试（按阶段）；协议版本兼容/golden 测试；codec 校验在无 dart 的干净环境可复现通过或给出明确固定环境前置。

<a id="r4-9"></a>
### R4-9 CI、发布、供应链与许可证合规
- **状态**：进行中
- **优先级**：P1
- **来源**：独立架构与开源成熟度检视（v1.2.8）
- **关联**：扩展 CI-1
- **进展（本轮第一批）**：
  - 所有质量/构建/平台 CI workflow 保持最小 `contents: read`；`check-version.sh` 校验 CHANGELOG，质量任务加入 `check-third-party-notices.sh`。
  - **Android 发布签名 fail-closed**：移除仓库内公开 keystore/`signing.properties` 并加入 `.gitignore`；`build.gradle.kts` 仅从 `RSTERM_ANDROID_*` 环境变量或未跟踪 `signing.properties` 读取签名，release 构建缺配置直接失败；`Release` workflow 通过 Secrets（`ANDROID_KEYSTORE_BASE64` 等）注入并在缺失时报错；develop/master/RC CI 改为构建明确命名的 `app-*-debug.apk` 冒烟包，`check-release-assets.sh` 默认只允许 release APK，`RSTERM_ALLOW_DEBUG_APK=1` 仅用于 CI 检查。
  - **工具链策略**：按维护者决定 Rust 使用滚动最新 `stable`（不固定版本/MSRV）；已从计划目标中移除工具链固定要求，CI 显式使用 `stable`，本地通过 `rustup update stable` 升级。
  - **供应链基础**：新增 `.github/dependabot.yml`（Cargo/pub/GitHub Actions 周更新分组）；AppImage 打包脚本固定 `appimagetool` `1.9.1` 与 `type2-runtime` `20251108` 并校验 SHA256；GPG 未配置时 release 显式 warning + step summary，不再静默跳过。
  - **许可证合规**：新增 `THIRD_PARTY_NOTICES.md`、`third_party/licenses/*` 字体/许可证文本与 `flutter/assets/licenses/**` 资产（关于页许可证查看器离线可读）；字体、7zSFX、btleplug 与 `LICENSE` 通过 `scripts/copy-notices.sh` 进入 Linux/Windows/Web 发行包；`scripts/check-third-party-notices.sh` 校验副本同步。
  - **待后续批次**：Windows Authenticode/代码签名证书（当前明确未签名）、GPG 密钥与强制签名策略、Release tag 来源（master 历史）自动校验、SBOM/artifact attestation、Windows 运行时测试、覆盖率/E2E/fuzz 基准流水线。

- **现状**：
  - 已解决（上述）；仍未配置 Windows 签名/GPG 私钥（需维护者生成或购买后接入），尚无 SBOM/attestation、tag 祖先校验与 Windows/Android 运行时测试；CI 覆盖率/fuzz/benchmark 仍未接入。
  - 合规已覆盖仓库内非 Cargo 资产与字体；Rust/Flutter 依赖许可仍由 `cargo deny`/Flutter NOTICES 与依赖更新流程跟踪。
- **目标**：
  1. 保持 Rust 滚动最新 stable 与最小权限；将 Windows 运行时测试/关键 Flutter 测试、APK 内容检查纳入 CI；增加覆盖率报告（先非阻塞）与关键 fuzz/benchmark（可定时运行）。
  2. 发布门禁强化：校验 tag 来自受保护 `master` 历史；配置并验证 Windows 签名、GPG 强制签名策略；保持 AppImage 固定版本校验；生成 SBOM 与 artifact attestation。
  3. 维护第三方许可证/字体/7zS/btleplug 清单与发行包同步；把非 Cargo 资产纳入合规检查；Dependabot 依赖更新流程持续运行。
- **涉及文件**：`.github/workflows/**`、`.github/dependabot.yml`、`packaging/**`、`scripts/{check-release-assets,check-third-party-notices,copy-notices}.sh`、`deny.toml`、`third_party/**`、`flutter/assets/{fonts,licenses}/**`、`flutter/web/fonts/**`、`flutter/android/**`、`docs/release-process.md`。
- **验收标准**：workflow 语法/最小权限检查；本地可模拟的脚本测试；release 缺 Android Secrets 时失败、debug APK 不进入 Release；GPG/Windows 未签名状态明确；许可证清单覆盖全部发行资产；后续 tag/SBOM/覆盖率项按各自验收补充。

<a id="r4-11"></a>
### R4-11 测试矩阵、基准与可观测性
- **状态**：进行中
- **优先级**：P1
- **来源**：独立架构与开源成熟度检视（v1.2.8）
- **关联**：扩展 R2-9
- **进展**：已补 Web 黑盒与 Engine 组件集成测试（12 个用例）及夹具/文档规范（见 `docs/testing.md`）；关于页新增脱敏诊断信息复制/导出（含日志摘录与隐私提示）及单元测试；覆盖率、慢 I/O 注入与锁等待基准、fuzz/benchmark 流水线、Windows/Android 运行时验证仍待补。

- **现状**：Rust 测试集中于终端解析等模块，`rsterm-highlight`/`rsterm-session-core`/`rsterm-platform` 部分覆盖较少；Flutter 无端到端/集成/golden 测试；无覆盖率/基准/模糊测试；日志是文本行，缺结构化字段/请求或会话 ID，缺健康/就绪指标、诊断包导出、认证失败审计与崩溃报告；部分测试依赖真实 `/proc`/挂载环境。
- **目标**：
  1. 按风险补测试：解析器 fuzz/超长序列、持久化损坏/迁移/解锁/多实例、Web 慢连接/静态资源、传输并发/源变更/取消、锁中毒/慢操作、200 MiB 内存/帧延迟基准；环境敏感测试使用 mock/临时目录或显式跳过说明。
  2. 增加覆盖率采集（先报告后设渐进门槛）、Windows 关键路径运行时测试、Android 构建/instrumentation（环境允许时）；CI 定时跑 fuzz/benchmark。
  3. 日志补充请求/会话/任务关联 ID（敏感信息脱敏），提供健康/就绪检查与脱敏诊断包导出入口；补认证失败/升级迁移等关键审计日志。
- **涉及文件**：`crates/**` 测试与日志、`flutter/test/**`、`scripts/**`、`.github/workflows/**`、`docs/development.md`、`docs/iteration-workflow.md`。
- **验收标准**：新增测试/基准可重复运行且不依赖外网/真实 SSH/~/.ssh；覆盖率与基准报告可产出；诊断包不包含明文密码/私钥/token。

<a id="r4-12"></a>
### R4-12 修正文档与实现不一致
- **状态**：待办
- **优先级**：P1
- **来源**：独立架构与开源成熟度检视（v1.2.8）
- **关联**：扩展 D-1
- **进展**：已补齐 `en.yml` 缺失的 `connection_mgmt` key，并在 Flutter `l10n_test.dart` 增加中英文 locale key 集合一致性断言；本轮同步更新了更新检查 opt-in 默认值（ADR-0008/use-cases/README）、Rust 滚动 stable 工具链策略、Android release 签名/GPG 未签名现状与诊断导出文档；其余文档与实现不一致项继续按 R4-1/R4-3/R4-6/R4-8 修复后同步。

- **进展（本轮深度检视）**：已同步修正 `docs/architecture.md` 中终端帧缓存/诊断集中化/§2.4 编辑器“所有耗时路径在 Rust”等过度声明，更新 Web 诊断用户说明（Web 现可经认证 RPC 获取脱敏服务端日志摘录）、`docs/testing.md` 缺失的 ENGINE-TERMINAL/Flutter 帧线协议矩阵与覆盖缺口、`docs/feature-roadmap.md` 版本标注；实现与性能/治理剩余差距分别登记为 `ISSUE-001`～`ISSUE-007`。
- **现状与对应修正项**：
  - `docs/architecture.md`/`docs/use-cases.md` 声称编辑器“原子写盘/冲突检测”，实际 `files_text_save`/`file_editor` 直接 `std::fs::write` 或 `write_bytes` 截断，冲突仅大小+mtime → 实现修复见 R4-3，未修复前文档明确标注限制。
  - `docs/iteration-history.md` 曾把 `P1-1` 记为锁中毒恢复完成，但 `engine/**` 仍有大量 `.lock().unwrap()` → 已改为部分完成，剩余跟踪 `R2-2`/`R3-7`/`R4-1`/`R4-5`；其余状态以实际验收为准。
  - `docs/architecture.md` 称 `write_atomic` 跨平台原子，但 Windows 在 rename 前删除目标且临时文件名固定 → 修复见 R4-1，并在实现前注明 Windows 限制。
  - 架构图/分层描述把 `flutter/rust` 称为薄 Engine API/DTO、业务在领域 crate，但 `flutter/rust/src/api/engine/**` 含大量业务逻辑，且 `rsterm-config → rsterm-connection`、`rsterm-server → rust_lib_rsterm` 存在依赖倒置 → 修正实现/依赖见 R4-8，文档分阶段更新。
  - `docs/use-cases.md`/ADR-0005 对覆盖 `overwrite` 的安全描述不足，实际会提前删除目标；续传只按 part 大小且本地复制无 partial/回滚 → 以 R3-1/R4-3 实际修复后重写 ADR/用例与限制说明。
  - `docs/architecture.md` 称所有 SSH/SFTP 单连接复用，实际独立文件管理器会另建 SSH/SFTP 连接；`docs/use-cases.md`/ADR 对加密库自动解锁、Web 服务启动、迁移可靠性描述高于现状 → 由 R4-1/R4-6/R4-8 修复后同步。
  - `en.yml` 缺 `connection_mgmt`（`zh-CN.yml` 已有）；`docs/architecture.md` 描述 Web codec 检查已可靠门禁但脚本依赖外部 Dart formatter → locale 同步与 R4-8 门禁修复。
- **目标**：凡实现先行修复的，按修复结果更新 architecture/use-cases/ADR/README/locales；暂未修复的已知限制必须在相关文档显式注明，不能保留超额承诺；每次同步执行文档相对链接检查与中英文 locale 对齐检查；同步 CHANGELOG/计划/历史归档状态时区分“实现完成”和“验收通过”。
- **涉及文件**：`docs/{architecture.md,use-cases.md,iteration-plan.md,iteration-history.md,adr/**}`、`README.md`、`flutter/assets/locales/{en,zh-CN}.yml`、相关 CHANGELOG。
- **验收标准**：文档声明与代码行为逐项对应；无断链/个人路径；locale key 集合一致；不把未验证行为写成已完成。

<a id="issue-001"></a>
### ISSUE-001 终端帧 revision 失效粒度过粗与重复整帧克隆
- **状态**：待验收
- **优先级**：P1
- **来源**：本轮深度检视（v1.3.2），基线 `eda8020`
- **关联**：`R4-5`（锁内/帧构建重活）、`R4-11`（基准与可观测性）
- **进展（1.3.3）**：已实现并本地测试：`drain_connection` 的 metrics 事件只更新监控域，不再标记终端变化；`save_prefs` 仅在实际切换 `terminal_auto_highlight` 时推进全部终端，profile 保存/删除/默认切换只失效解析后 theme/bold 设置变化的会话（移除冗余全局 `config_revision`）；Engine 帧缓存改为 `Arc<TerminalFrame>` 并通过 `server_support::terminal_frame_if_changed` 供 Web 按 revision 跳过未变会话；`wire.rs` 直接序列化为 `Arc<RawValue>`，`webPoll` 以共享引用返回且按客户端不再深拷贝/重建；Flutter 帧刷新只处理有变化会话。验证：`ENGINE-TERMINAL-03/04/05`、server `cached_terminal_frame_is_reused_without_reencode_when_revision_matches`、`cargo test --workspace`、Flutter 全量测试通过。剩余：尚未做多终端/多浏览器真实长跑基准（归入 `R4-11`）。
- **2026-12-29 全量检视补充**：`architecture.md:146` 称编辑器保存原子写盘但远端仍直接 `write_bytes`；`architecture.md:168` 称 DB 原子写但 Windows 回退为先备份再替换；`architecture.md:104`/`use-cases.md:189` 的“原子重命名”未覆盖覆盖失败恢复限制；`docs/testing.md`/`development.md` 的 CI 门禁清单落后于 reusable-quality；`docs/release-process.md` 对 Release 说明校验能力的描述高于脚本实现；`development.md:73` 示例版本仍为 `0.7.2`；`update_checker.dart` 白名单大小写与文档 URL 不一致。
- **现状**：
  - 事实：`crates/rsterm-session-core/src/drain.rs:98-109` 对每个 metrics 事件（含 `MetricsEvent::Status`）置 `updated=true`。`crates/rsterm-remote/src/status.rs:271-280` 在 `status_brief` 变化时入队 Status，而 `status_brief` 包含两位小数 `load1`、0.1G 精度内存、磁盘首项与 cwd（`status.rs:448-467`）；本地采样间隔约 900ms（`crates/rsterm-remote/src/local.rs:13,35-55`），远端 agent 约每秒上报。`flutter/rust/src/api/engine/sessions.rs:357-361,387-389,420-424` 在 tick 中应用本地状态并 drain 连接，只要 `drain_connection` 返回 true 就递增 `frame_revision`、写入 `changed_ids` 并令 `sessions_dirty=true`，即使终端像素/视口/标题均未变化。结果是约每秒一次的全会话列表操作与帧 revision 变化；Flutter `AppController._tick` 据此更新 `terminalRevisions`/`terminalPulse` 并重建会话列表，Web 后台 tick 对 `changed_ids` 取帧并唤醒/推送变化帧。本地与远端 Status 均走同一路径。
  - 事实：`flutter/rust/src/api/engine/catalog.rs:11-19` 的 `save_prefs` 无条件调用 `st.bump_terminal_frame_revisions()`；`flutter/rust/src/api/engine.rs:129-139` 同时递增全局 `config_revision` 并推进所有终端 `frame_revision`。语言、文件视图/拖拽模式、更新检查提示、编辑器设置等不影响终端帧的偏好（甚至值未变化的保存）也会使所有终端缓存失效。
  - 事实：`flutter/rust/src/api/engine/terminal.rs:31-33` 缓存命中仍 `cached.frame.clone()` 克隆整帧（含 `rows*cols` 个 `TerminalCellData`）；`crates/rsterm-server/src/state.rs:239-240,280-297,299-310` 的 `refresh_cache`/`refresh_frame_cache` 遍历所有终端调用 `engine.terminal_frame()` 再按 revision 丢弃相同帧；`crates/rsterm-server/src/rpc.rs:541-551` 在 `filesNavigate`/`savePrefs`/`saveProfile`/`scroll`/`resize`/`switchPort` 等 RPC 后触发这些刷新；`crates/rsterm-server/src/main.rs:293-299` 对 `changed_ids` 同样先取整帧；`crates/rsterm-server/src/wire.rs:30-94` 只要 revision 变化就重建整帧列式 JSON。
  - 推测：多终端、Web 多客户端或低端设备上，metrics/无关偏好变化会周期性放大 CPU、锁持有时间、整帧 JSON 重传与 GC；具体开销需按 `R4-11` 补测量。
- **目标**：
  1. 分离“终端内容/视口/主题/自动着色开关”与“metrics/会话摘要/无关偏好”的失效源；只有真正影响 `TerminalFrame` 的变化才推进对应会话的 `frame_revision`/`config_revision`。
  2. metrics `Status` 事件只更新监控/侧栏/状态摘要，不驱动 `frame_revision`、`changed_ids` 或 `sessions_dirty`；若会话标题/状态摘要确实变化，只更新摘要域。
  3. `save_prefs` 比较新旧值，仅当实际影响帧的偏好（如 `terminal_auto_highlight`）变化时才失效帧缓存；profile 变更按受影响 profile 的会话或明确规则失效，未变化保存不失效。
  4. 重复取帧与 Web 缓存刷新在 revision 未变时避免克隆/编码整帧（内部投影返回共享引用/回调更新或直接按需构建），Web 只刷新实际变化会话。
- **涉及文件**：`crates/rsterm-session-core/src/drain.rs`、`crates/rsterm-remote/src/status.rs`、`flutter/rust/src/api/engine.rs`、`flutter/rust/src/api/engine/{sessions.rs,catalog.rs,terminal.rs}`、`crates/rsterm-server/src/{state.rs,main.rs,rpc.rs,wire.rs}`、`flutter/lib/src/app/app_controller.dart`。
- **验收标准**：
  - 新增 Engine 集成测试：注入本地/远端 Status 事件（load/mem/cwd 变化）并 tick 后，未变化的终端 `revision` 不推进、不产生 `changed_ids`，Web 缓存不产生新帧/唤醒；而真实输出、滚动、resize、切换端口、主题/profile 与 `terminal_auto_highlight` 变化仍使受影响终端 revision 推进且投影正确。
  - `save_prefs` 保存无关偏好（语言、文件视图模式、更新检查提示等）或相同值不改变终端 revision；切换 `terminal_auto_highlight` 或保存 profile 后受影响终端 revision 变化并重算颜色。
  - Web 缓存测试/RPC 计数断言：`refresh_cache`/`filesNavigate` 等未使帧 revision 变化时不触发整帧编码与客户端帧推送；不依赖真实外网/SSH。
  - 更新 `docs/architecture.md` 中对当前失效与克隆行为的描述，并记录测量结果或后续基准项。

<a id="issue-003"></a>
### ISSUE-003 分支保护规则集、DCO、Required Checks 与文档/发布流程不一致
- **状态**：待办
- **优先级**：P1
- **来源**：本轮深度检视（v1.3.2），基线 `eda8020`
- **关联**：`R4-9`（CI/发布/供应链）、`R4-10`（治理）、`R4-12`（文档一致性）
- **现状**：
  - 仓库事实：`.github/workflows/develop-ci.yml` 在 `develop` push/PR 运行；`rc-ci.yml` 仅在 `RC` `pull_request` 运行；`master-ci.yml` 在 `master` push/PR 运行并有 `gate` job，但文件头注释写明“Configure this workflow's `gate` job as a Required Status Check on master”；`release.yml` 在 `v*` tag push 运行 `check-version`/quality/build/publish，未校验 tag 祖先来自 `master`；`security.yml` 在 `develop`/`RC`/`master` 的 push/PR 与定时运行，无 DCO/Signed-off-by 检查。
  - 文档事实：`docs/development.md:13-17,51-67,149-151`、`CONTRIBUTING.md:132-145`、`GOVERNANCE.md:41-42` 要求 `RC`/`master` 仅 PR、等待对应 CI 通过、优先 squash/线性历史、每个 commit 带 `Signed-off-by`（DCO）；`docs/release-process.md:7-15,67` 描述 PR 晋升与发布流程。
  - 外部平台观察（本轮只读查询 GitHub API，ruleset 属平台设置、可能后续变化）：Develop Protection 仅含 deletion/non_fast_forward/creation/update 规则（无 PR 规则、无 required status checks，管理员角色可 always bypass）；RC Protection 含 pull_request（1 个 approving review、要求 review thread 解决、允许 merge/squash/rebase）但**无 required_status_checks**、无 linear history；Master Protection 含 pull_request（1 个 approving review、需 code owner review、thread 解决）与 `required_linear_history`，但**无 required_status_checks**，bypass 为 pull_request；Release Tag Protection 目标 `~ALL` tags，含 deletion/non_fast_forward/creation/update/`required_linear_history`，管理员 always bypass。仓库分支保护 API 无额外 classic protection。
  - 仓库历史事实：`d637b1b..eda8020` 及多数既有功能提交没有 `Signed-off-by` trailer（仅 Dependabot 提交通常带）；合并历史包含 merge commit（如 `ecad9aa`、`v1.3.2` 指向的 `841a8d4` Merge pull request #58），而 Master/Release Tag ruleset 启用 `required_linear_history`，与现有 merge-commit 晋升/发布流程冲突，只能依赖管理员绕过。
  - 结论：平台规则集未强制文档宣称的 CI 门禁与 DCO，Master/Tag 线性历史要求与仓库实际发布历史不一致；`master-ci.yml`/`release-process.md`/`development.md` 对 required check 的表述与实际设置不符。`R4-9` 仍负责 tag 来源自动校验、签名与供应链等实现项，本条目聚焦规则集/DCO/CI 门禁与流程文档的对齐。
- **目标**：
  1. 由维护者拍板唯一发布历史策略并同时落到规则集与文档：要么统一采用 squash/rebase 的线性晋升/发布流程并清理/接受历史，要么移除或调整 Master/Tag 的 `required_linear_history` 并在文档明确允许的 merge-commit 发布路径与管理员绕过条件；避免规则与流程相互依赖绕过。
  2. 将真实门禁配置为 required status checks（至少 Develop/RC 的 quality、Master 的 `Master CI / gate`，并明确 Release tag 需要的检查），或在平台确认暂不强制时在文档中显式标注为人工门禁而非已自动强制；同步 `.github/workflows` 注释、`docs/development.md`、`docs/release-process.md`、`CONTRIBUTING.md`、`GOVERNANCE.md`。
  3. 为 DCO 增加自动校验（CI 或仓库检查）并在 PR 模板/贡献文档说明；对历史缺少 Signed-off-by 的提交由维护者决定是否仅对新增提交生效或批量重写，避免文档声称与实际提交长期背离。
  4. 记录可复核的配置清单（ruleset 名称/规则/必需检查、tag 模式与来源校验），不把易变的 GitHub 设置写成永久事实；tag 祖先校验实现与 `R4-9` 衔接。
- **涉及文件**：`.github/workflows/{develop-ci.yml,rc-ci.yml,master-ci.yml,release.yml,security.yml}`、`.github/PULL_REQUEST_TEMPLATE.md`、`docs/development.md`、`docs/release-process.md`、`CONTRIBUTING.md`、`GOVERNANCE.md`、`docs/iteration-plan.md`、`docs/iteration-history.md`；GitHub 仓库 ruleset 设置（平台侧，非仓库文件）。
- **验收标准**：
  - 维护者确认历史策略与 risks；规则集/分支保护与文档表格逐项一致；required checks 使用实际 job 名称且缺失时阻止合并；Master/Release tag 线性历史或 merge 例外与真实历史/流程一致。
  - 新增/模拟 DCO 检查：缺少 `Signed-off-by` 的提交失败、带签署通过；文档、PR 模板与检查结果一致；历史处理决定有记录。
  - 发布前检查可验证 tag 来源（或明确衔接 `R4-9` 的自动校验），相关文档中不再有“已建议/若已配置”与现状矛盾的模糊表述；本轮只做检视与文档记录，不改 workflow 或 GitHub 设置。

<a id="issue-015"></a>
### ISSUE-015 Windows 路径含 Editor 误判编辑器模式且独立编辑器入口不可用
- **状态**：待验收
- **优先级**：P1
- **来源**：2026-12-29 全量检视（v1.3.4）
- **进展（1.3.4）**：已实现：Windows runner 改为 basename 精确匹配编辑器可执行名；移除不可用的 Windows 独立编辑器快捷方式与复制 exe，文档同步；Linux 独立编辑器入口保留。
- **关联**：`ISSUE-010`
- **现状**：
  - `flutter/windows/runner/main.cpp:26-33` 对完整可执行路径做 `Editor`/`editor` 子串匹配，路径如 `C:\Users\editor\...\rsterm.exe` 会强制加 `--editor` 进入连接失败页，无法打开主界面；Dart `editor_launch.dart` 只匹配 basename。
  - `editor_ipc_server.dart:125-129` Windows 上不监听端口/不写 endpoint；`packaging/windows/rsTerminal.iss:50` 的开始菜单 `RsTerminal Editor` 直接运行 `rsTerminalEditor.exe --editor`，非 stdio 连接永远找不到主程序（仅主程序 `Process.start` 派生的 stdio 编辑器可用）。
- **目标**：runner 只按 basename 精确匹配编辑器可执行名（与 Dart 一致）；Windows 独立编辑器要么提供安全发现机制（命名管道/用户隔离端点），要么快捷方式改为主程序命令并通过 stdio 派生，或明确不发布该入口。
- **涉及文件**：`flutter/windows/runner/main.cpp`、`flutter/lib/src/app/{editor_launch.dart,editor_ipc_server.dart,editor_ipc_client.dart}`、`packaging/windows/{rsTerminal.iss,build-windows.ps1}`。
- **验收标准**：路径含 `editor` 的主程序仍进入主界面；`rsTerminalEditor.exe` 仍进入编辑器模式；Windows 主程序运行/未运行时从快捷方式打开编辑器有明确可用路径，测试覆盖 basename 判定与派生态。

<a id="issue-016"></a>
### ISSUE-016 PTY resize 持锁阻塞与 rows/cols 无上限
- **状态**：待验收
- **优先级**：P1
- **来源**：2026-12-29 全量检视（v1.3.4）
- **进展（1.3.4）**：已实现：PTY resize 改为非阻塞最新值槽，不再在 Engine 锁内等待 writer；rows/cols 限制 1..=1000，Web RPC 超限返回错误；新增连接层非阻塞测试与引擎 clamp 测试。
- **关联**：`R4-5`、`R4-6`
- **现状**：
  - `crates/rsterm-connection/src/lib.rs:118,280-289` 用 `sync_channel(0)`，`resize()` 阻塞发送；`local.rs:250-287` writer 线程在 `write_all` 阻塞时无法消费 resize；`engine/terminal.rs:121-144` 持全局 `state` 锁调用，可能冻结整个 Engine/Web server。
  - `resize` 不限制 `rows/cols`，`engine/terminal.rs:121-143` 直接按尺寸分配屏幕且 `as u16` 截断 PTY 尺寸；Web RPC `rpc.rs:241-248` 直接透传任意 `u32`，可 OOM/尺寸不一致。
- **目标**：resize 改为非阻塞合并最新值（latest-value slot）并与 PTY 写解耦；在入口校验并限制 rows/cols 到合理范围/u16，超限返回错误；禁止持全局锁等待 writer。
- **涉及文件**：`crates/rsterm-connection/src/{lib.rs,local.rs}`、`flutter/rust/src/api/engine/terminal.rs`、`crates/rsterm-server/src/rpc.rs`、`crates/rsterm-terminal/src/screen.rs`。
- **验收标准**：子进程不读 stdin 填满 PTY 后 resize 立刻返回且 Engine 可响应；`rows/cols=0/65537/1e6` 不崩溃/不 OOM 且返回明确错误。

<a id="issue-017"></a>
### ISSUE-017 Origin 校验忽略端口/协议且 RPC 缺 Content-Type 校验
- **状态**：待验收
- **优先级**：P1
- **来源**：2026-12-29 全量检视（v1.3.4）
- **进展（1.3.4）**：已实现并测试：Origin 按 scheme+主机+端口与 Host authority 精确比较（拒绝同主机跨端口/跨协议/缺失 Origin 的异常），`/api/rpc`/`/api/login` 要求 `application/json` Content-Type；新增黑盒测试。
- **关联**：`R3-8`、`R4-7`
- **现状**：
  - `crates/rsterm-server/src/http.rs:127-176` `request_host` 剥离端口，`origin_host` 复用该逻辑；`HostPolicy::allows_request` 只比较主机名。`SameSite=Strict` Cookie 不区分端口，`/api/rpc` 不校验 `Content-Type`（`main.rs:750-786`）。
  - 恶意本机页面（如 `http://localhost:9999`）用 `text/plain` 跨源 POST 到 `http://localhost:7337/api/rpc`，Origin 归一化为 `localhost` 通过，可携带同站 Cookie 或默认无 token 模式执行 savePrefs/saveConnection/exportSshKey 等状态变更。
- **目标**：按 scheme+host+port 完整比较 Origin 与请求 Host/显式允许 origin（处理默认端口/IPv6）；状态变更 API 要求 JSON Content-Type 或自定义头；拒绝 `Origin: null`/跨端口/跨协议；不放行 CORS。
- **涉及文件**：`crates/rsterm-server/src/{http.rs,main.rs,rpc.rs}`、Web 黑盒测试与部署文档。
- **验收标准**：新增同主机不同端口/协议、默认端口、IPv6、`Origin: null`、缺失/文本 Content-Type 请求测试；恶意跨端口请求拒绝且合法同源部署通过。

<a id="issue-018"></a>
### ISSUE-018 Web 输入/滚动/resize fire-and-forget 乱序与静默丢失
- **状态**：待验收
- **优先级**：P1
- **来源**：2026-12-29 全量检视（v1.3.4）
- **进展（1.3.4）**：已实现：Web bridge 按会话串行化 `_fire` RPC（FIFO 队列），失败通过 `onTransportError` 上报到控制器 toast；runCommand/IME/resize/scroll 顺序得到保证。
- **关联**：`R3-5`、`ISSUE-004`
- **现状**：
  - `flutter/lib/src/app/bridge_web.dart:114-129` `_fire` 直接 `unawaited(_rpc(...))`，`432-505` 的 sendBytes/sendText/paste/resize/scroll/sendMouse/sendWheel 各自并发 HTTP 请求，无队列/序号/背压。
  - 服务端每个连接独立线程执行，顺序不保证；`app_controller.dart:550-568` runCommand 的 sendText 与 Enter 分开、IME 退格与新文本分开，可能乱序/回车先到；请求失败只写日志，用户输入静默丢失。
- **目标**：按会话串行化输入类 RPC（FIFO/合并连续字节或批量命令+回车），保证服务端按序应用；失败上抛/提示或明确重试策略；可选请求序号/批次号。
- **涉及文件**：`flutter/lib/src/app/bridge_web.dart`、`flutter/lib/src/app/app_controller.dart`、`flutter/lib/src/features/terminal/terminal_surface.dart`、`crates/rsterm-server/src/{rpc.rs,main.rs}`。
- **验收标准**：可控乱序传输测试中连续 sendBytes/sendText/resize 实际发送顺序严格等于调用顺序；runCommand 与 IME 替换顺序正确；失败可见。

<a id="issue-019"></a>
### ISSUE-019 /editor 窗口复用两次导航丢编辑且关闭不清理文档
- **状态**：待验收
- **优先级**：P1
- **来源**：2026-12-29 全量检视（v1.3.4）
- **进展（1.3.4）**：已实现：Web `/editor` 复用已有窗口不再导航重载，改用 localStorage/storage 事件传递焦点；页面 `pagehide` 尽力释放文档，popup 拦截给出提示，关闭清理。
- **关联**：`ISSUE-010`、`R4-6`
- **现状**：
  - `standalone_editor_page_web.dart:7-9` 固定 `window.open(..., 'rsterm-editor')` 复用同名窗口导致导航/重载，且忽略返回值；`sidebar_files_view.dart:109-116`/`files_page_actions.dart:446-458` 先同步打开一次，`app_controller_editor.dart:12-19` 任务完成后带 `editId` 再打开一次，造成两次导航。
  - 待同步编辑有 160ms 延迟（`text_editor_highlight.dart:57-62`），导航前无 flush/`beforeunload` 保护，可能丢弃最近编辑；WebEditorPage 无 popup 拦截/关闭清理。
  - Web 编辑器标签关闭不触发 `filesTextClose`（`open_files.rs:117-158` 保留最多 200 MiB 页面），反复打开大文件累积内存。
- **目标**：只用同步点击打开一次窗口，后续通过服务端事件/BroadcastChannel/postMessage 更新编辑器标签而非重载；导航前 flush 未同步编辑；处理 popup 拦截提示；关闭页面 best-effort `filesTextClose` 或 TTL 清理文档。
- **涉及文件**：`flutter/lib/src/app/{standalone_editor_page_web.dart,editor_page.dart,main_web.dart,app_controller_editor.dart}`、`flutter/lib/src/features/files/{sidebar_files_view.dart,files_page_actions.dart}`、`flutter/rust/src/api/engine/open_files.rs`。
- **验收标准**：模拟已打开 `/editor` 标签再打开新文件不重载、不丢未 flush 编辑；popup 被拦截有提示；关闭标签/超时后 Engine 文档会话释放。

<a id="issue-020"></a>
### ISSUE-020 长轮询限流绕过、打开任务忙轮询、投影陈旧与缓存竞态
- **状态**：待验收
- **优先级**：P1
- **来源**：2026-12-29 全量检视（v1.3.4）
- **进展（1.3.4）**：已实现：waitMs 在入口与 RPC 共用严格解析，字符串/浮点/溢出不可绕过限流；打开任务按签名变化唤醒并支持 TTL/关闭/取消清理；SessionInfo 全字段比较与 focusedSessionId 增量；缓存更新加互斥锁、锁中毒恢复、客户端游标上限。
- **关联**：`R3-5`、`R4-6`、`R4-7`
- **现状**：
  - `main.rs:769-785` 用 `Value::as_u64` 判断 waitMs 是否占用 LongPollLimiter，而 `rpc.rs:43-55` 的 `p_u64` 接受字符串/浮点；`waitMs:"25000"` 可绕过限流进入长等待。
  - `rpc.rs:643-645,744-754` 只要 `open_jobs` 非空就把 `changed` 置真，所有客户端（含 editorOnly）每次 webPoll 立即返回形成 16-60Hz 忙轮询；`clients` 按任意 clientId 无上限增长（`state.rs:72`、`rpc.rs:639-647`），仅约 5 分钟清理。
  - `state.rs:212-239` 的 `sessions_metadata_changed` 只比较 id/state/title/label，遗漏 cwd/unread/ports/focused 等字段变化；`refresh_cache`（`state.rs:220-260`）与后台 tick（`main.rs:264-303`）并发可覆盖新状态、复活关闭会话；缓存锁中毒处理与 tick/`/healthz` 不一致。
- **目标**：统一解析并严格校验 waitMs；任务状态变化才置 changed 且按 editorOnly 过滤；文件打开任务 TTL/LRU 与关闭/取消清理；客户端游标表有界淘汰；SessionInfo 全字段比较及焦点增量广播；版本化缓存刷新防竞态；统一锁中毒策略并让 `/healthz` 反映。
- **涉及文件**：`crates/rsterm-server/src/{main.rs,rpc.rs,state.rs}`、`flutter/rust/src/api/engine/open_files.rs`、`flutter/lib/src/app/app_controller.dart`、Web 黑盒测试。
- **验收标准**：字符串/浮点 waitMs 超限返回 503；有未取任务时 webPoll 不立即忙返回；随机大量 clientId 不无界增长；cwd/unread/ports/focus 变化可被跨客户端收到；并发 refresh/close 不产生幽灵会话。

<a id="issue-021"></a>
### ISSUE-021 同一 editId 多客户端编辑无 revision 冲突保护
- **状态**：待验收
- **优先级**：P1
- **来源**：2026-12-29 全量检视（v1.3.4）
- **进展（1.3.4）**：已实现：`files_text_page` 返回页面 revision，`files_text_apply_edit` 增加 expectedRevision 校验；Flutter 保存/同步期望 revision，冲突保持 dirty 并阻止保存；Rust 回归测试覆盖过期 revision 拒绝。后续补强：`FileOpenData.pageRevision` 贯穿打开/快照/重连/重载，`replace_pages` 保持 revision 单调递增；Web RPC/编辑器 IPC/Engine 要求正整数 expectedRevision 并拒绝缺省/非法值，移除旧 `filesTextUpdatePage` 入口；新增批量 `files_text_apply_edits` 原子应用并单次扫描/启动高亮，新增 Web 黑盒与 Engine/Flutter 回归测试。
- **关联**：`ISSUE-009`、`ISSUE-019`
- **现状**：
  - 多个 `/editor` 标签或 IPC 客户端可打开同一 `editId`（`editor_snapshot` 全局返回文档，`editor_ipc_server.dart:426-430` 广播），`files_text_apply_edit` 不接收期望 revision（`file_text_editor.rs:64-116`），Flutter 只按本地旧文本计算偏移。
  - 客户端 A 编辑改变行/长度后，客户端 B 按旧偏移提交会静默写入错误位置并最终保存错乱内容。
- **目标**：`files_text_apply_edit`/`files_text_update_page` 增加 expected_revision，冲突返回当前 revision/页面并拒绝写入；或对 editId 做单写者租约；客户端收到冲突重新加载/提示，不得继续按旧偏移追加。
- **涉及文件**：`flutter/rust/src/api/engine/{file_text_editor.rs,file_text.rs,open_files.rs}`、`flutter/lib/src/features/files/text_editor_actions.dart`、FRB/IPC/Web RPC 契约与测试。
- **验收标准**：Engine 测试同 editId 两客户端基于同一 revision 交错编辑，第二个过期 revision 返回冲突且页面不变；Flutter 冲突后保持 dirty 并重新同步/提示。

<a id="issue-022"></a>
### ISSUE-022 ConnectionData/UserData copyWith 无法清空 nullable 字段
- **状态**：待验收
- **优先级**：P1
- **来源**：2026-12-29 全量检视（v1.3.4）
- **进展（1.3.4）**：已实现并测试：ConnectionData/UserData copyWith 对 nullable 字段使用未设置 sentinel，显式 `null` 可清空；新增模型回归测试。
- **关联**：`R2-3`
- **现状**：`flutter/lib/src/app/models.dart:20-65,166-184` 的 `copyWith` 对 nullable 字段使用 `value ?? this.value`；`connection_editor.dart:514-522,954-970` 选择认证用户“无”或清空 Shell/WorkingDir/SSH User/BLE 设备时传入 null 无效，保存仍保留旧值，可能继续使用错误认证凭据。
- **目标**：为 nullable 字段提供显式 sentinel/清除标记，或在编辑器收集草稿时直接构造完整对象；同步检查 UserData；保存后刷新本地列表并验证 payload 与表单一致。
- **涉及文件**：`flutter/lib/src/app/models.dart`、`flutter/lib/src/features/connections/connection_editor.dart`、相关 widget/单元测试。
- **验收标准**：`copyWith(authUserId: null)`、`shell: null` 等可清空；widget 测试选择“无”/清空后保存 payload 对应字段为 null，连接编辑行为一致。

<a id="issue-023"></a>
### ISSUE-023 Release notes/tag 来源/生成物/锁文件门禁缺失
- **状态**：待验收
- **优先级**：P1
- **来源**：2026-12-29 全量检视（v1.3.4）
- **进展（1.3.4）**：已实现：新增 `extract-changelog.sh`、FRB 生成物校验、lockfile 同步/校验脚本；Release workflow 校验稳定 tag 与 master 祖先、生成 CHANGELOG 发布说明、创建 draft Release；质量/构建门禁加 `--locked`/`--enforce-lockfile`。
- **关联**：`R4-9`、`ISSUE-003`、`R4-8`
- **现状**：
  - `.github/workflows/release.yml:89-93` 仅用 `generate_release_notes: true` 自动 PR 列表，未从 `CHANGELOG.md` 提取当前版本说明；`check-version.sh:51-55` 只查标题存在不查非空/内容。
  - `release.yml` 未 `fetch-depth: 0`、未校验 tag 是 `master` 祖先、无 draft/受保护 Environment 审批、无 concurrency；v* 匹配过宽，坏版本会立即公开。
  - FRB codegen 版本未固定、无生成物漂移检查；Rust/Flutter 构建及 cargo-deny 未统一 `--locked`/enforce-lockfile；`set-version.sh` 不更新 `Cargo.lock`/`flutter/pubspec.lock`，`check-version.sh` 也不校验 lock；`generate_web_codec.py --check` 依赖外部 dart formatter。
- **目标**：提取/校验 CHANGELOG 作为 Release body；tag 来源/版本格式校验 + draft/Environment 审批；固定 Flutter/FRB codegen 版本并检查生成物漂移；`--locked` 与 lockfile 版本校验；`set-version.sh` 自动同步锁文件或明确两步流程；清晰错误提示无 dart 环境。
- **涉及文件**：`.github/workflows/{release.yml,reusable-quality.yml,reusable-build.yml}`、`scripts/{check-version.sh,set-version.sh,generate_web_codec.py,新增提取/生成物检查脚本}`、`docs/release-process.md`、`docs/development.md`。
- **验收标准**：非 master 祖先 tag 被拒；空 CHANGELOG/异常生成物/滞后锁/锁未跟随构建会失败；合法 1.3.4 流程通过；Release 使用当前版本 CHANGELOG 说明或草稿人工确认。

<a id="issue-024"></a>
### ISSUE-024 主题颜色/HTTP 解码/RPC 截断/选区超大范围 panic 或空转
- **状态**：待验收
- **优先级**：P1
- **来源**：2026-12-29 全量检视（v1.3.4）
- **进展（1.3.4）**：已实现并测试：主题颜色仅接受 ASCII 十六进制；HTTP URL 解码按字节解析并区分路径 `+`；RPC 整数参数严格校验溢出/浮点/负值；超大选区范围按屏幕虚拟行 clamp。
- **关联**：`R4-2`、`R4-7`、`ISSUE-006`
- **现状**：
  - `crates/rsterm-config/src/theme_import.rs:49-75` 对颜色字符串按字节切片前仅检查长度，非 ASCII 主题颜色可 panic；`readTerminalTheme` 可经 Web RPC 读取任意上传/本地主题。
  - `crates/rsterm-server/src/http.rs:348-374` `url_decode` 对 `&str` 按字节切片，`%` 后接多字节 UTF-8 会 panic，且路径中 `+` 被误转空格；鉴权前即可触发。
  - `crates/rsterm-server/src/rpc.rs:39-63` `p_u32` 对 u64 截断、接受字符串/浮点，`mode=4294967296` 可变 0；`selectionText` 的 `endLine` 无上限，`selection_state.rs:75-96` 在持 Engine 锁时逐行空转到极大行号。
- **目标**：按 bytes/ASCII 校验解析颜色与 URL 百分号编码，路径/查询分开处理；RPC 整数参数用 `try_from` 严格拒绝溢出/负数/非整数并明确兼容规则；选区行范围按屏幕最大虚拟行 clamp/校验。
- **涉及文件**：`crates/rsterm-config/src/theme_import.rs`、`crates/rsterm-server/src/{http.rs,rpc.rs}`、`crates/rsterm-session-core/src/view/selection_state.rs`、`flutter/rust/src/api/engine/terminal.rs`、相关测试。
- **验收标准**：非 ASCII 颜色、`%` 后多字节/残缺编码、u32 溢出/浮点/字符串参数、超大 endLine 均不 panic、不长时间占用，返回明确错误/空选区；现有正常语义测试通过。

### 4.3 P2 待办

<a id="r3-8"></a>
### R3-8 Web Cookie、RPC 凭据来源与 IP 字面量收紧
- **状态**：待验收
- **优先级**：P2
- **来源**：第三轮检视（v1.2.8）
- **关联**：扩展 R2-7
- **进展**：Cookie 解析逐片段容错；RPC/常规 API 仅接受 header 或 Cookie，query token 仅保留登录兼容；非回环 `HostPolicy` 不再放行任意 IP 字面量；新增 `--secure-cookie` / `RSTERM_WEB_SECURE_COOKIE` 接线，HTTPS 部署登录 Cookie 可带 `Secure`，并补 Web 黑盒用例 `WEB-AUTH-03`（默认无 Secure、flag/env 两种开启方式）；剩余真实 HTTPS 反向代理部署验收。

- **现状**：
  - Cookie 片段容错、登录后 RPC 查询参数 token 拒绝、HostPolicy IP 字面量收紧与 `Secure` Cookie 配置均已完成并有测试覆盖。
  - 旧版部署若需保持明文回环调试可不开启 Secure；生产 HTTPS 需显式配置 `--secure-cookie`/`RSTERM_WEB_SECURE_COOKIE=1` 并参考部署文档。
- **目标**：
  1. Cookie 解析逐片段容错，跳过无效片段并继续查找有效键值；支持按部署配置 `Secure` Cookie（HTTPS 场景）。
  2. 登录后的 RPC 仅接受 `X-Rsterm-Token` 或 Cookie；query/body token 仅保留给初始登录兼容（明确兼容窗口/限制）。
  3. 非回环绑定时 `allow_ip_literals` 仅允许实际绑定 IP/显式 `--allow-host` 列表，不因“请求 Host 是任意 IP 字面量”而放行；补 Host/Origin 拒绝测试。
- **涉及文件**：`crates/rsterm-server/src/{http.rs,main.rs,rpc.rs}`、Web 文档与相关测试。
- **验收标准**：新增 Cookie 片段容错、Secure Cookie、RPC query token 拒绝、允许列表外 IP 字面量拒绝、合法部署配置通过测试。

<a id="r3-9"></a>
### R3-9 更新检查 URL 白名单、响应上限与默认联网策略
- **状态**：待验收
- **优先级**：P2
- **来源**：第三轮检视（v1.2.8）
- **关联**：扩展 R2-6
- **进展**：`html_url` 仅接受 `https://github.com/DingWH03/rsTerminal/releases/...`；GitHub 响应改为流式读取并限制 512 KiB；补 URL/超大响应测试；**已按维护者决定改为首次启动询问 opt-in**：`check_updates`/`update_check_prompted` 默认 `false`（旧配置若已保存 `check_updates=true` 保留选择），RootShell 首次启动弹窗询问启用/保持关闭，设置页切换会标记已询问；隐私说明、用户手册与关于页更新说明同步，补充 consent helper/Preference/编解码测试。

- **现状**：
  - 默认关闭且首次启动询问；用户启用后才在启动后访问 GitHub API；手动检查仍可用；更新请求仅设置 `Accept`/`User-Agent: RsTerminal`，无遥测/账号。待验收：真实桌面/移动端首次启动流程人工确认、仓库发布页行为检查。
- **目标**：
  1. 保持 `html_url` 白名单、流式 512 KiB 上限与信任 URL 测试。
  2. 保持首次启动 opt-in 提示与显式设置开关；关闭/未同意时启动阶段不发起请求，手动检查行为保留。
  3. 维护者如需调整默认策略，同步测试、locale 与隐私/用户文档。
- **涉及文件**：`flutter/lib/src/app/{update_checker.dart,shell.dart,app_controller*.dart,models.dart}`、`crates/rsterm-data/src/prefs/**`、`flutter/rust/src/api/**`、locale、文档与相关测试。
- **验收标准**：恶意/非 GitHub URL 拒绝、超大响应失败、首次启动提示/关闭不请求、开关与偏好持久化测试通过；PRIVACY/README/用户手册与 CHANGELOG 描述一致。

<a id="r3-10"></a>
### R3-10 端口转发路由键、失败可见性与 SOCKS5 边界
- **状态**：进行中
- **优先级**：P2
- **来源**：第三轮检视（v1.2.8）
- **关联**：端口转发/SOCKS5 后续
- **进展**：逆向转发路由键改为 `(bind_host, port)` 并校验 `connected_address`（支持通配绑定回退），SOCKS5 要求客户端提供 method 0 且非回环绑定输出警告；失败警告接入 UI 与连接/空闲限流待补。

- **现状**：
  - `crates/rsterm-connection/src/ssh.rs` 的 `ReverseRoutes = HashMap<u32, ...>` 只用端口作 key，且 `server_channel_open_forwarded_tcpip` 忽略 `connected_address`；同端口不同绑定地址会互相覆盖或误路由。
  - `-L/-R/-D` 启动失败、服务器拒绝或绑定失败目前只写日志，不向会话/UI 暴露警告。
  - `forward.rs` 的 SOCKS5 未检查客户端是否确实提供方法 0，就回复选择无认证；非回环绑定无明确警告，缺少连接数/空闲超时等限制。
- **目标**：
  1. `ReverseRoutes` 使用 `(bind_host, bind_port)` 作为键，并在入站 forwarded-tcpip 时校验 `connected_address` 与注册绑定匹配（处理通配绑定与实际地址的规范化规则）。
  2. 收集转发启动/运行失败并通过会话状态/UI 至少显示可见警告（不伪造成功）；保留清理任务。
  3. SOCKS5 握手仅在客户端 `methods` 包含 0 时选择无认证，否则回复 `0xFF` 拒绝；非回环绑定时明确警告并考虑来源/认证限制、连接数上限与空闲超时。
- **涉及文件**：`crates/rsterm-connection/src/{ssh.rs,forward.rs,params.rs}`、`flutter/rust/src/api/engine/**` 与连接/会话状态 UI。
- **验收标准**：新增逆向转发同端口不同绑定不覆盖/地址校验测试、转发启动失败上报测试、SOCKS5 方法协商与限流/超时测试；现有解析/转发默认测试通过。

<a id="r3-11"></a>
### R3-11 监视口径、磁盘上限与空闲主机标题收紧
- **状态**：进行中
- **优先级**：P2
- **来源**：第三轮检视（v1.2.8）
- **关联**：监控与标题识别后续
- **进展**：`title_is_idle_host` 收紧为合法用户名 + hostname/IP 形态并补边界测试；本地与 SSH agent 网络统计优先读取默认路由接口，避免容器 bridge/veth 重复计数；磁盘 64 项上限与状态帧影响仍待评估。

- **现状**：
  - `crates/rsterm-remote/src/local.rs` 的 `parse_proc_net_dev` 与 `crates/rsterm-remote/src/agent.sh` 的 `read_net_totals` 汇总所有非 loopback 接口；容器 bridge/veth/tun/bond 下会重复计数，口径不明确。
  - 本地与 SSH agent 最多上报 64 个挂载点，状态帧还有 64 KiB 上限；挂载点很多时可能截断或导致 UI/协议压力，需要评估裁剪/提示策略。
  - `crates/rsterm-platform/src/process.rs` 的 `title_is_idle_host` 对任意 `x@y` 前缀（非已知主机）都判为空闲主机，可能把自定义程序标题误判为宿主标题。
- **目标**：
  1. 明确网络统计口径（例如默认路由网卡，或过滤虚拟接口/按接口去重）并让 Rust 本地采集与 shell agent 保持一致；补 bridge/veth/tun/bond 混合场景解析测试。
  2. 评估磁盘 64 项上限与 64 KiB 帧大小的影响，明确截断/分页/提示或优先级策略并补 UI/协议测试。
  3. 收紧 `title_is_idle_host`：优先匹配已知连接主机/用户维度，或限制 host 为合法 hostname/IP 形态，避免任意 `x@y` 误判；补程序标题与主机标题边界测试。
- **涉及文件**：`crates/rsterm-remote/src/{local.rs,agent.sh,protocol.rs}`、`crates/rsterm-platform/src/process.rs`、`flutter/lib/src/features/{monitor,terminal}/**`、`flutter/rust/src/api/engine/**`。
- **验收标准**：Rust/shell 解析测试、磁盘上限与帧边界测试、标题匹配边界测试；不改动无关标题优先级行为。

<a id="issue-004"></a>
### ISSUE-004 Web 终端帧紧凑编码与 webPoll 仍有逐 cell 分配与整值深拷贝
- **状态**：待验收
- **优先级**：P2
- **来源**：本轮深度检视（v1.3.2），基线 `eda8020`
- **关联**：`ISSUE-001`、`R4-8`、`R4-11`
- **进展（1.3.3）**：已实现并本地测试：服务端终端帧缓存为 `Arc<RawValue>` 预序列化列式 JSON，自定义 `Serialize` 直接遍历 cells 输出 `codes/fgs/bgs/flags`，不构造逐 cell `serde_json::Value`；`webPoll` 共享 `SharedRaw` 引用、锁外序列化响应，客户端不再克隆整棵 `Value` 树；`/api/frame` 同样直接输出 raw frame。Flutter Web 以 `ColumnarTerminalCells`（`Uint32List`）保存四列，绘制/手势/任务卡片绘制器通过 `cellCodeAt/cellFgAt/cellBgAt/cellFlagsAt` 读取，仅兼容性 `cells[index]` 按需物化 `TerminalCellData`，旧对象格式仍回退兼容。验证：`terminal_frame_wire_test` 覆盖紧凑/旧格式/缺列短数组/80x200，wire/state 单测通过；本机 debug 记录 80x200 服务端编码约 20.5ms、464398 bytes，Dart VM 列式解码约 1.4~1.9ms（非正式 release 基准，后续固定到 `R4-11`）。
- **现状**：
  - 事实：`crates/rsterm-server/src/wire.rs:30-93` 的 `encode_terminal_frame` 虽改为 `codes/fgs/bgs/flags` 四个并行数组以减少重复键，但仍为每格 push 四个 `serde_json::Value` 到四个 `Value::Array`；缓存 `CachedTerminalFrame.value` 是自有 `serde_json::Value`。这只减少 JSON 文本大小，未消除逐格 Value/数组分配。
  - 事实：`crates/rsterm-server/src/rpc.rs:620-625` 在 `web_poll_once` 中对每个变化会话执行 `frame_values.insert(id, frame.value.clone())`，即按客户端对整棵 `Value` 树（含全部 cell 数组与 links）深拷贝，且持有 `WebCache` 锁期间完成（`rpc.rs:588` 起至函数结束）；多客户端同时变化时克隆成本随客户端数线性增长。提交说明/CHANGELOG 1.3.2 中“RPC 轮询避免整帧克隆”的表述与实现不符：实际只是缓存了预编码 `Value`、避免每轮 `to_value(frame)`，并未避免每客户端克隆。
  - 事实：`flutter/lib/src/app/terminal_frame_wire.dart:13-35` 的 `decodeWebTerminalFrame` 对每个 cell 使用 `List<TerminalCellData>.generate` 构造 Dart 对象；`bridge_web.dart:365-380` 的 `tick` 先对整段 HTTP 响应 `jsonDecode`，再逐 cell 分配。例如 50x200 终端为 10,000 个 cell/帧对象。
  - 推测：在活跃输出（约每 16-80ms 一帧）或多客户端 Web 场景，全帧序列化/深拷贝/逐 cell 解码会造成明显 GC 与 CPU 压力；需用基准量化。
- **目标**：
  1. Web 缓存以共享不可变形式保存帧（如 `Arc<Value>`/预序列化字节片段/自定义 Write 序列化），按客户端输出时不再深拷贝整棵 `Value`；避免在 `WebCache` 锁内做与客户端数线性相关的克隆/序列化，或提供可证明的有界路径。
  2. 减少/消除 Flutter Web 逐 cell `TerminalCellData` 对象分配：按列式数据直接持有扁平数值数组/TypedData 视图，或仅在绘制/必要时惰性物化 cell；保留旧格式兼容与 BridgeContract 语义。
  3. 同步修正提交说明/CHANGELOG 与架构文档中对“避免整帧克隆”的过度表述，并记录帧大小/编解码耗时基准（衔接 `R4-11`）。
- **涉及文件**：`crates/rsterm-server/src/{wire.rs,rpc.rs,state.rs}`、`flutter/lib/src/app/{terminal_frame_wire.dart,bridge_web.dart}`、`flutter/lib/src/rust/api/types.dart`（如需契约调整需重新生成绑定）、`docs/architecture.md`、`CHANGELOG.md`（后续实现轮同步）。
- **验收标准**：
  - 服务端单测/基准证明：同一帧对 N 个客户端输出时不再进行 N 次整棵 `Value` 深拷贝（或锁内分配有明确上界），`webPoll` 增量/游标语义与现有 Web 黑盒测试保持通过。
  - Flutter decode 测试覆盖紧凑格式、旧对象格式与字段缺失/长度边界；记录 80x200 左右帧的 Rust 编码/克隆与 Dart 解码基准对比。
  - `docs/architecture.md` 与后续 CHANGELOG 对“紧凑编码减少重复键、仍存在 O(cells) 工作”的描述准确。

<a id="issue-005"></a>
### ISSUE-005 诊断日志下沉后 Dart 仍保留重复路径/脱敏/读取实现且缺集成覆盖
- **状态**：待验收
- **优先级**：P2
- **来源**：本轮深度检视（v1.3.2），基线 `eda8020`
- **关联**：`R4-11`、`R4-12`
- **进展（1.3.3）**：已实现并本地测试：Engine 新增 `diagnostics_log_path`（复用 `rsterm_logging::active_log_path`），Bridge/Web RPC/编辑器 IPC 增加 `diagnosticsLogPath` 往返；删除 Dart 侧 `diagnostics_path.dart`、`diagnostics_format.dart` 中重复脱敏逻辑、`diagnostics_log_io/web.dart` 与 `diagnostics_log.dart`，关于页与诊断导出统一使用 RPC 返回路径与 Rust 已脱敏 tail（去掉二次脱敏），`PRIVACY.md` 同步 Web 含服务端脱敏摘录说明。验证：`ENGINE-DIAG-01`、`WEB-DIAG-01`、Flutter `diagnostics_test`（含编辑器 IPC 往返）、全量测试通过；`PRIVACY.md` 与历史 `CHANGELOG` 描述已同步修正，1.3.3 版本条目待升级版本号时写入。
- **现状**：
  - 事实（Rust 已下沉）：`crates/rsterm-logging/src/lib.rs:612-683` 提供 `active_log_path`/`redact_diagnostic_secrets`/`read_redacted_log_tail`；`flutter/rust/src/api/engine.rs:327-335` 的 `diagnostics_log_tail` 调用它；`BridgeContract.diagnosticsLogTail` 经 `bridge_io.dart:40-50`、`bridge_web.dart:135-145`（RPC `diagnosticsLogTail`，服务端 `crates/rsterm-server/src/rpc.rs:109-118`）与编辑器 IPC（`editor_ipc_client.dart:242-251`、`editor_ipc_server.dart:309-314`）暴露。
  - 事实（Dart 仍重复）：`flutter/lib/src/app/diagnostics_path.dart:7-26` 仍实现 `RSTERM_LOG_DIR`/`<config>/logs` 路径规则，被 `flutter/lib/src/features/settings/tabs/about.dart:20` 与 `diagnostics.dart:38` 使用；`diagnostics_format.dart:2-40` 仍实现与 Rust 相同含义的三条脱敏正则，`diagnostics.dart:62` 对已由 Rust 脱敏的 tail 再次调用（双重脱敏），`flutter/test/diagnostics_test.dart:86,134` 只测试这份 Dart 实现；`diagnostics_log_io.dart:8-41` 与 `diagnostics_log_web.dart:1-8` 仍提供本地读取/脱敏与 Web 恒返回 null 的实现，生产代码未调用（仅导出文件和测试使用），其中 Web 文件注释仍称浏览器不能读取服务端日志，与新增 RPC 不一致。
  - 事实（路径展示漂移）：Web 端 `platform_info_web.dart:8` 的 `appEnvironment` 恒为 `null`，而服务端 `rsterm-logging` 的 `active_log_path` 会读取服务端 `RSTERM_LOG_DIR`；因此 Web 关于页/诊断中 `Log file:` 显示的是 `<configDir>/logs/rsterm.log`，在服务端设置 `RSTERM_LOG_DIR` 时与实际日志路径不一致。诊断 tail 本身经 RPC 读取服务端日志（Web 现可包含服务端脱敏摘录）；原用户文档写“Web 诊断不含服务端日志摘录”已失实，本轮已同步修正 `docs/user-guide/{troubleshooting,data-and-backup,zh-CN/troubleshooting,zh-CN/data-and-backup}.md` 与 `docs/web-deployment.md`，但根目录 `PRIVACY.md:92-94` 与 `CHANGELOG.md` 1.3.1 仍有旧描述（本轮仅允许改 docs，需后续同步）。
  - 事实（测试缺口）：`flutter/test/diagnostics_test.dart` 只覆盖 Dart 重复的脱敏/路径/读取辅助与导出；`flutter/rust/src/api/engine/integration_tests/` 与 `crates/rsterm-server/tests/web_server/` 没有 `diagnosticsLogTail` 的 Engine/Web/编辑器 IPC 测试；Rust 仅在 `rsterm-logging` 有 `read_redacted_log_tail` 单测。
  - 文档冲突：`docs/architecture.md:170` 曾称“避免前端重复实现路径与密钥规则”，与上述 Dart 留存实现不符（本轮已改为如实描述并关联本条目）。
- **目标**：
  1. 单一事实源：路径解析/尾部截断/脱敏只在 Rust 维护；Flutter 仅保留展示/导出/文件命名逻辑，删除或收敛 `diagnostics_path.dart`、`diagnostics_format.dart` 与未使用的 `diagnostics_log_io/web.dart`，去掉对已脱敏 tail 的二次脱敏；通过 Bootstrap 或 RPC 返回服务端解析后的日志路径，使 Web/桌面关于页与诊断输出一致。
  2. 明确 Web 诊断隐私行为：默认继续通过认证 RPC 包含服务端脱敏日志摘录（需同步更新 `PRIVACY.md`/CHANGELOG/用户文档与 UI 文案），或由维护者决定改回不含服务端摘录并同步接口与文档；无论哪种都保证页面/导出一致。
  3. 补集成测试：Engine `diagnostics_log_tail`（临时目录 + `RSTERM_LOG_DIR` 覆盖、maxLines/maxBytes 截断、空/缺失文件返回 None、PEM/token 等脱敏）；Web 黑盒 `diagnosticsLogTail`（认证、参数上限、返回脱敏 tail）；编辑器 IPC `diagnostics_log_tail` 往返；Flutter 诊断文案/导出测试。
- **涉及文件**：`flutter/lib/src/app/{diagnostics.dart,diagnostics_path.dart,diagnostics_format.dart,diagnostics_log_io.dart,diagnostics_log_web.dart,bridge_*.dart,editor_ipc_*.dart}`、`flutter/lib/src/features/settings/tabs/about.dart`、`flutter/rust/src/api/engine.rs`、`crates/rsterm-logging/src/lib.rs`、`crates/rsterm-server/src/rpc.rs`、`flutter/test/diagnostics_test.dart`、`crates/rsterm-server/tests/web_server/**`、`flutter/rust/src/api/engine/integration_tests/**`、`docs/architecture.md`、`docs/user-guide/**`、`docs/web-deployment.md`、`PRIVACY.md`、`CHANGELOG.md`（后续同步）。
- **验收标准**：
  - 检索生产代码无重复路径/脱敏/日志文件读取实现（仅保留导出文件名/格式化等非业务逻辑）；Web 在服务端设置 `RSTERM_LOG_DIR` 时关于页与诊断显示的日志路径与 Rust `active_log_path` 一致，含/不含服务端摘录的行为与文档/隐私说明一致。
  - 新增 Engine/Web/editor IPC 集成测试与 Flutter 测试通过，明确覆盖脱敏与截断边界；现有诊断导出权限/唯一命名测试不回归。

<a id="issue-006"></a>
### ISSUE-006 Web bridge 在 Dart 重写 selectionText，与 Rust 选区语义漂移
- **状态**：待验收
- **优先级**：P2
- **来源**：本轮深度检视（v1.3.2），基线 `eda8020`
- **关联**：`R4-8`（协议/契约）、Web bridge 与 Rust 语义一致性
- **进展（1.3.3）**：已实现并本地测试：`selectionText` 契约改为异步；`bridge_web` 不再维护本地选区算法，改为调用服务端既有 `selectionText` RPC（Rust `extract_range_text` 单一实现）；选区刷新带请求序号丢弃过期结果，复制时按当前范围重新请求并等待返回，失败清空选区并显示新增 `terminal_copy_failed` 提示（中英文 locale 已同步）。验证：`terminal_surface_test` 异步复制路径、Rust `selection_state` 软换行/滚动缓冲/尾随空白单测、Rust/Flutter 全量测试通过。剩余：尚未增加真实浏览器 E2E 逐字对比（契约+Rust 单测覆盖同一实现）。
- **现状**：
  - 事实：`flutter/lib/src/app/bridge_web.dart:447-483` 在 Dart 中基于本地缓存 `_frames[id]` 同步实现 `selectionText`：按 `viewportStart` 从当前帧取 cell，`if (line > startLine) out.write('\n')` 无条件在行间插入换行，跳过 `flags & 0x80` 的宽字符续位但每列固定 `col += 1`，逐行 `\s+$` 去尾空白后拼接。Rust 实现 `crates/rsterm-session-core/src/view/selection_state.rs:75-121` 从 `Screen::line_at_virtual` 读取完整虚拟行（含滚动缓冲），仅在 `!screen.virtual_line_wrapped(line)` 时插入换行，并用 `cell_display_width(...).max(1)` 前进。
  - 事实：因此 Web 端软换行选区会多出换行；选区跨越当前 `frame` 视口/滚动缓冲之外或帧尚未随最新输出/滚动更新时，Web 只能跳过或复制旧帧文本；宽字符在边界/续位处的处理与 Rust 不完全一致。服务端已提供 `rpc.rs:235-241` 的 `selectionText` 方法调用 `engine.selection_text`（`flutter/rust/src/api/engine/terminal.rs:155-180`），但 `bridge_web.dart` 因其同步契约未调用而另行实现。
  - 事实：现有 `flutter/test/terminal_surface_test.dart` 使用测试假桥实现，没有 Web bridge 与 Rust 选区逐字一致性测试。
- **目标**：
  1. Web 选区文本改为由 Rust 单一实现产生：可让复制路径异步调用既有 `selectionText` RPC（更新 `BridgeContract`/UI 流程，复制工具条等待返回并显示失败回退），或由帧线协议携带换行/软换行与滚动缓冲信息后按同一算法生成；优先收敛到 Rust，不在 Dart 维护第二套算法。
  2. 桌面/Web 复制语义统一：软换行不插入额外换行、宽字符/CJK/续位不拆分、尾部空白裁剪一致、滚动缓冲与视口外选区按 Rust 规则处理；帧/选区过期有明确行为（重新请求或提示）而非静默复制旧文本。
  3. 补 Web bridge/Rust 选区一致性测试与 widget 测试（含选区工具条异步结果路径）。
- **涉及文件**：`flutter/lib/src/app/{bridge_web.dart,bridge_contract.dart,bridge_io.dart}`、`flutter/lib/src/features/terminal/terminal_surface_gestures.dart`、`flutter/rust/src/api/engine/terminal.rs`、`crates/rsterm-session-core/src/view/selection_state.rs`、`crates/rsterm-server/src/rpc.rs`、`flutter/test/{terminal_surface_test.dart,web_bridge_contract_test.dart}`。
- **验收标准**：
  - 新增测试用同一组屏幕/选区（软换行、多行、CJK 宽字符、尾随空白、滚动缓冲/视口外、帧过期）断言 Web 与 Rust 输出逐字一致；Web 复制路径调用后端或等价的单一语义实现，契约测试通过。
  - 不回归桌面选区/复制工具条与终端输入测试；不依赖真实浏览器外网。

<a id="issue-007"></a>
### ISSUE-007 文件管理器网格预览预取最多 12 次目录枚举，远端 SFTP N+1 放大
- **状态**：待验收
- **优先级**：P2
- **来源**：本轮深度检视（v1.3.2），基线 `eda8020`
- **关联**：`R4-6`（资源上限/后台任务）、`R3-1`（SFTP 传输/并发）
- **进展（1.3.3）**：已实现并本地测试：新增 Rust `files_preview_children` 批量预览（单批最多 12 路径、每目录最多 1~8 名称与准确总数、错误按路径返回；远端 SFTP 最多 2 路并发），经 Web RPC/Bridge 暴露；Flutter 网格移除“构建时扫描前 12 个目录”的旧预取，只在 `GridView.builder` 实际构建的目录项上排队，本地 6/远端 2 预算、单批一次批量请求、远端延迟 120ms，导航/刷新/切换目录递增 epoch 取消定时器并忽略过期结果，失败写占位/错误状态不阻塞主列表。验证：`ENGINE-FILES-02`、`file_preview_policy_test`、全量测试通过。剩余：真实/伪 SFTP 故障注入与 Widget 请求计数测试待补。
- **现状**：
  - 事实：`flutter/lib/src/features/files/files_page_render.dart:603-613` 的 `_entriesGrid` 每次构建调用 `_schedulePreviewPrefetch`；`files_page_render.dart:799-819` 在网格视图下遍历目录项，为前最多 12 个尚未预取的目录各排一个 post-frame 回调调用 `_loadChildren(pane, e.name)`，不判断目录是否处于可见视口，也未批量/取消。
  - 事实：`files_page_drag.dart:411-444` 的 `_loadChildren` 对每个目录单独 await `bridge.filesListChildren(sessionId, pane, fullPath)` 并两次 `setState`；Rust `flutter/rust/src/api/engine/file_manager.rs:349+` 的 `files_list_children` 每次执行一个目录的本地或 SFTP readdir。Web 端每个调用对应一次 HTTP JSON-RPC；远端 SFTP 面板上意味着进入/刷新网格视图会突发最多 12 个独立目录枚举往返（双栏/切换目录可叠加），高延迟链路下延迟、带宽与会话/队列压力成倍放大。
  - 推测：`ui.previewRequested` 仅避免同一目录重复请求，不会限制跨目录/跨导航累计；对大量子目录的远端目录，首屏可能先触发与可见区域无关的 12 次 SFTP 列表。
- **目标**：
  1. 提供按需/批量的后端预览接口（例如一次 RPC 返回若干目录的有限条目与计数，带总条目/字节上限、并发上限、超时与取消），或由 Rust 根据前端可见/邻近目录优先级按需提供；前端只请求当前可见/邻近目录，限制数量与并发，离开/切换面板取消在途请求。
  2. 本地与远端使用统一缓存/失效策略；预览失败/超时显示占位或提示，不阻塞主列表；远端默认限制更小或延迟触发。
  3. 补性能/契约测试，验证进入网格/翻页/搜索/双栏不会发出无界独立 `filesListChildren`。
- **涉及文件**：`flutter/lib/src/features/files/{files_page_render.dart,files_page_drag.dart,files_page_models.dart,files_page_actions.dart}`、`flutter/lib/src/app/{bridge_contract.dart,bridge_io.dart,bridge_web.dart}`、`flutter/rust/src/api/engine/file_manager.rs`、`crates/rsterm-server/src/rpc.rs`、`flutter/test/**`。
- **验收标准**：
  - 新增契约/Widget 或集成测试（可注入伪造慢目录/SFTP）：网格预览只为可见/邻近目录发起有界请求，单次进入面板的目录枚举请求数/往返数有明确上限且支持取消；远端 SFTP 场景不再默认触发 12 次独立 readdir。
  - 预览条目数/总数据量/并发受上限控制，失败/取消清理状态；现有列表/网格/搜索/拖放与文件测试不回归。

<a id="issue-025"></a>
### ISSUE-025 编辑器 IPC 清理竞态、断连超时、未认证连接与 remote 桥缺口
- **状态**：待办
- **优先级**：P2
- **来源**：2026-12-29 全量检视（v1.3.4）
- **关联**：`R4-4`、`R4-6`、`R4-8`
- **现状**：
  - `editor_ipc_server.dart:189-215,263` 的 600ms 孤儿文档清理在重连时取消定时器但丢弃 pending 集合，或异步清理在新连接后仍关闭文档；`_stdioOutput` 断开后未清空，`editor_ipc_client.dart:222-240` 请求会挂 120 秒；未认证连接无行长上限/握手超时/连接数限制（`editor_ipc_server.dart:170-249`）。
  - `bridge_io.dart:73-85` 的 `Bridge.remote.openExternalUrl` 直接调用 null `engine`，独立编辑器关于页链接抛异常；`editor_ipc_server.dart:417-421` 的 `save_prefs` 恒返回成功，主端保存失败也不透传。
  - `editor_endpoint_path('')` 仍返回相对 `editor-ipc.json`（`editor_ipc_io.dart:18-23`）。
- **目标**：按连接代次管理待清理文档并在重连/新连接时中止旧清理；断连使所有在途请求立即失败；握手前限制行长、超时与连接数；补齐 remote openExternalUrl/save_prefs 结果透传与空 configDir 拒绝；补 IPC 集成测试。
- **涉及文件**：`flutter/lib/src/app/{editor_ipc_server.dart,editor_ipc_client.dart,editor_ipc_io.dart,bridge_io.dart,editor_ipc_codec.dart}`、`flutter/test/**`。
- **验收标准**：重连竞态测试不误关新文档/不漏清理；stdio 断开请求立即失败；超长行/未认证连接/握手超时被拒；remote About 链接与 save_prefs 失败处理有测试。

<a id="issue-026"></a>
### ISSUE-026 Web 多标签偏好不同步与并发 savePrefs 旧快照覆盖
- **状态**：待办
- **优先级**：P2
- **来源**：2026-12-29 全量检视（v1.3.4）
- **关联**：`R4-8`、`R4-12`
- **现状**：
  - `main_web.dart:72-90` 与 `editor_page.dart` 各自 bootstrap 一份 `PrefsData`，`RuntimeDelta`/webPoll 不推送 prefs；主标签与 `/editor` 改设置互不同步。
  - `app_controller_prefs.dart:7-20,29-88,120-144` 的 `savePrefs` 基于旧 `prefs` 构造整对象并并发发送，快速连续修改时后写覆盖先写导致设置丢失。
  - 原生 IPC `EditorIpcServer` 的 `save_prefs` 恒返回成功（同时归入 `ISSUE-025`）。
- **目标**：Web 协议增加 prefs revision/事件同步（避免回写循环）；前端保存串行化/合并脏字段或使用 revision CAS，失败回滚；增加双标签/并发写入测试。
- **涉及文件**：`flutter/lib/src/app/{app_controller_prefs.dart,bridge_web.dart,main_web.dart,web_json_codec.dart}`、`crates/rsterm-server/src/{rpc.rs,state.rs}`、FRB/Web codec 生成流程。
- **验收标准**：一个 Web 客户端保存偏好后另一客户端收到更新；并发两个 setter 最终 payload 同时包含两项修改或明确冲突重试；失败不静默丢设置。

<a id="issue-027"></a>
### ISSUE-027 noopener 误报、Web 字体导入无效/首帧阻塞、目录拖拽与多页 dirty
- **状态**：待办
- **优先级**：P2
- **来源**：2026-12-29 全量检视（v1.3.4）
- **关联**：`R4-9`、`R3-9`
- **现状**：
  - `bridge_web.dart:166-180` 用 `'noopener,noreferrer'` 打开链接却以返回 null 判定被拦截，正常打开也弹错误提示。
  - `terminal_fonts_web.dart` 恒回退 `RsTerminalMono`，Web 导入字体显示成功但不生效；`main_web.dart:16-21` 在 `runApp` 前无超时等待 7.9 MiB `RsCjkFallback.ttf`，弱网/挂起时白屏。
  - `files_page_render.dart:382-392` 列表视图目录分支丢弃 `_wrapDraggable`，目录无法拖出；`text_editor_virtual.dart:347-355`/`text_editor_actions.dart:734-742` 多页文件保存成功后 dirty 永不清除。
- **目标**：修正外链成功判定并保留安全属性；Web 端隐藏/明确禁用不支持的自定义字体或实现受控字体端点，首帧不阻塞字体加载；列表视图目录恢复拖拽；多页保存后清除文档 dirty 并保留再编辑置脏。
- **涉及文件**：`flutter/lib/src/app/{bridge_web.dart,main_web.dart}`、`flutter/lib/src/features/{settings/profile_editor.dart,terminal/terminal_fonts_web.dart,terminal/terminal_surface.dart,files/files_page_render.dart,files/text_editor_virtual.dart,files/text_editor_actions.dart}`、相关测试。
- **验收标准**：外链 helper 单测区分成功/拦截；Web 字体导入无假成功；字体加载挂起不阻塞启动门；列表目录可拖拽；多页保存后 dirty=false 且再次编辑可重新置脏。

<a id="issue-028"></a>
### ISSUE-028 locale 重复 key/占位符与全仓文档链接门禁
- **状态**：待办
- **优先级**：P2
- **来源**：2026-12-29 全量检视（v1.3.4）
- **关联**：`R4-12`
- **现状**：
  - `flutter/assets/locales/en.yml` 与 `zh-CN.yml` 各存在约 25 个重复 key、11 处值冲突（如 `cursor_bar_blink`/`settings_bell`/`settings_auto_wrap`）；`l10n.dart:48-65` 后者覆盖前者，中文界面出现 `Bar/Block/Underline` 等英文标签。
  - `flutter/test/l10n_test.dart:8-22` 只用 Set 比较 key 集合，无法发现重复项、占位符 `%{...}` 不一致或空值；quality workflow 无全仓 docs 相对链接检查。
- **目标**：清理重复 locale key 并统一中英文文案；l10n 测试/脚本增加重复 key、占位符集合、空值检查；新增 docs 相对链接检查脚本并接入 quality；保留合法外部链接/代码块例外。
- **涉及文件**：`flutter/assets/locales/{en.yml,zh-CN.yml}`、`flutter/lib/src/app/l10n.dart`、`flutter/test/l10n_test.dart`、`.github/workflows/reusable-quality.yml`、新增 `scripts/check-docs-links.sh`。
- **验收标准**：当前重复 key 测试先失败后修复通过；占位符不一致/空值/断链用例失败；正常全仓文档链接通过。

<a id="issue-029"></a>
### ISSUE-029 重复 deb 构建、Android versionCode、发行包依赖/入口与供应链细节
- **状态**：待办
- **优先级**：P2
- **来源**：2026-12-29 全量检视（v1.3.4）
- **关联**：`R4-4`、`R4-9`、`R4-11`
- **进展（1.3.4 后）**：已修复 Linux job 重复构建 deb（仅保留独立 `deb` job）、tarball 增加 `rsTerminal` 符号链接与桌面入口、RPM/DEB 依赖补齐、Windows MSVC runtime 缺失 fail-closed、Gradle 插件镜像顺序与 Gradle Dependabot、GPG passphrase-file 安全传参。
- **现状**：
  - `flutter/pubspec.yaml` 自 1.3.0 起 versionCode 恒为 `+1`，`set-version.sh` 不递增，`build.gradle.kts` 直接使用 Flutter versionCode，侧载升级元数据不递增。
  - `security.yml:29-33` `cargo install cargo-audit --locked` 仍未固定版本；DEB/RPM 依赖与桌面入口尚未在目标发行版最小环境做安装验证；仍缺少 actionlint/shellcheck 等 workflow/脚本静态检查。
  - `build-rpm.sh` 仍关闭 `AutoReqProv`，依赖列表维护成本较高，需要后续按目标发行版验证或收敛。
- **目标**：统一 deb 构建路径并同步文档；发布版本自动递增/校验 Android build number；修正 tarball desktop/AppImage/deb/rpm/Windows 依赖与 MSVC redist fail-closed 并在最小环境冒烟；固定 cargo-audit/镜像信任边界，补 gradle 更新与静态检查，GPG 改安全传参。
- **涉及文件**：`.github/workflows/{reusable-build.yml,security.yml}`、`scripts/set-version.sh`、`flutter/pubspec.yaml`、`flutter/android/app/build.gradle.kts`、`packaging/linux/{build-tarball.sh,build-rpm.sh,build-deb.sh}`、`packaging/common/rsTerminal.desktop`、`packaging/windows/build-windows.ps1`、`packaging/android/gradle-init.gradle`、`.github/dependabot.yml`。
- **验收标准**：工作流只构建一次 deb 且 artifact 不冲突；连续版本 APK versionCode 严格递增；tarball 桌面入口可启动、RPM/DEB 在目标发行版依赖解析通过、Windows 缺 CRT 时明确失败而非静默跳过；供应链/静态检查任务通过。
