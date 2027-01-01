# rsTerminal 文档索引

本目录是 rsTerminal 的工程与用户文档入口。公开文档以英文为主，用户手册提供简体中文镜像；内部架构、功能/路线图与工程文档保持中文。文档随代码同步维护；涉及架构、流程或安全边界的改动，应在同一轮迭代中更新对应文档。

## 推荐阅读路径

| 目标 | 先读 |
|------|------|
| 安装、升级、日常使用、配置、数据备份、权限与排障 | [用户手册（英文）](user-guide/README.md) / [用户手册（中文）](user-guide/zh-CN/README.md) |
| 查看已实现功能 | [features.md](features.md) |
| 查看计划功能与问题修复计划 | [roadmap.md](roadmap.md) |
| 查看历史检视/验收归档 | [archive/README.md](archive/README.md) |
| 隐私、联网行为与更新检查 | [PRIVACY.md](../PRIVACY.md) |
| 参与开发、提交 PR、DCO 与社区规范 | [CONTRIBUTING.md](../CONTRIBUTING.md) → [development.md](development.md) |
| 报告安全问题 / 安全模型 / 发布签名现状 | [SECURITY.md](../SECURITY.md) / [security-model.md](security-model.md) / [release-process.md](release-process.md) |
| 社区治理、支持平台与版本策略 | [GOVERNANCE.md](../GOVERNANCE.md) / [SUPPORT.md](../SUPPORT.md) / [平台支持](user-guide/platform-support.md) |
| 编写或运行测试、查看集成测试用例矩阵 | [testing.md](testing.md) |
| 查看 Flutter UI 组件与交互规范 | [ui-guidelines.md](ui-guidelines.md) |
| 部署 Web 服务、配置 HTTPS 反向代理/systemd/容器 | [web-deployment.md](web-deployment.md) |
| 理解产品能力与主要场景 | [use-cases.md](use-cases.md) → [architecture.md](architecture.md) |
| 查看当前系统架构 | [architecture.md](architecture.md) → 终端/连接/编辑器/Web/内存/运行时专题 |
| 理解关键设计取舍 | [adr/README.md](adr/README.md) |
| 查看性能目标与基准 | [performance.md](performance.md) |
| 查看协议/IPC 接口索引 | [protocols.md](protocols.md) |
| 查阅统一术语 | [glossary.md](glossary.md) |
| 内部每轮迭代协作与交付流程 | [iteration-workflow.md](iteration-workflow.md) |

## 文档清单

### 用户与公开文档

- [../README.md](../README.md) / [../README.zh-CN.md](../README.zh-CN.md)：项目首页、平台矩阵、下载安装入口、文档导航。
- [user-guide/README.md](user-guide/README.md)：用户手册索引（安装、快速开始、配置参考、数据备份、权限、快捷键、FAQ、已知限制、平台支持、排障、无障碍/翻译）；中文镜像见 [user-guide/zh-CN/README.md](user-guide/zh-CN/README.md)。
- [../PRIVACY.md](../PRIVACY.md)：本地数据、更新检查 opt-in、网络访问与诊断信息隐私说明。
- [web-deployment.md](web-deployment.md)：Web 服务安全边界、HTTPS 反向代理（Caddy/Nginx）、systemd 与容器部署示例、Cookie 与长轮询配置。
- [../SUPPORT.md](../SUPPORT.md)：支持渠道、平台支持矩阵与版本支持政策。
- [../CHANGELOG.md](../CHANGELOG.md)：按版本记录用户可见变更。
- [../VERSION](../VERSION)：当前版本号唯一来源。

### 产品、路线与历史

- [features.md](features.md)：已实现功能清单，按大特性 → 子特性组织，标注引入版本；不保留过程日志。
- [roadmap.md](roadmap.md)：计划功能、活跃缺陷与工程修复计划；含优先级、状态与目标摘要。
- [archive/README.md](archive/README.md)：按版本/类别压缩的旧检视、验收与发布归档（只读追溯）。
- [use-cases.md](use-cases.md)：参与者、用例图、核心交互时序图、会话与高亮状态图、异常/验收场景。
- [iteration-workflow.md](iteration-workflow.md)：维护者/AI 每轮需求评估、实现、验证、提交、打包与汇报的协作规范（流程规范，不存进度日志）。

### 工程、架构与治理

- [architecture.md](architecture.md)：系统分层、核心数据流与架构专题索引。
- [architecture/terminal.md](architecture/terminal.md)：终端核心、帧/行缓存、输入、自动着色、搜索、BiDi 与图形。
- [architecture/connection.md](architecture/connection.md)：本地/SSH/SFTP/串口/BLE、Shell 集成、监视与文件/传输。
- [architecture/editor.md](architecture/editor.md)：页式编辑器、虚拟窗口、搜索/高亮与独立编辑器 IPC。
- [architecture/web.md](architecture/web.md)：Web 服务端认证/HTTP、投影缓存、长轮询与浏览器桥。
- [architecture/memory.md](architecture/memory.md)：滚动历史、帧/图像/字体/Web/连接缓存预算与内存诊断。
- [architecture/runtime.md](architecture/runtime.md)：Engine 锁域与调度、Flutter 应用结构、持久化/日志、构建测试与演进约束。
- [security-model.md](security-model.md)：资产、信任边界、Web/IPC/SSH/存储安全约束与已知边界。
- [protocols.md](protocols.md)：FRB、Web JSON-RPC、编辑器 IPC、SSH agent 协议索引与演进注意事项。
- [performance.md](performance.md)：性能目标、已有基线、测量方法与待补基准。
- [glossary.md](glossary.md)：统一术语表。
- [development.md](development.md)：分支模型（Develop → RC → Master → Release）、Commit 规范、质量门禁、DCO 与 CI 对照。
- [testing.md](testing.md)：测试分层、集成测试目录与夹具、用例矩阵、隔离/稳定性约定与运行方式。
- [ui-guidelines.md](ui-guidelines.md)：Flutter 共享 UI 组件、侧边栏自绘图标与动效、顶部 Toast 提示及页面重构规范。
- [release-process.md](release-process.md)：版本/tag 流程、Android 签名 Secrets、GPG/Windows 签名现状、AppImage 工具固定与第三方声明打包。
- [../CONTRIBUTING.md](../CONTRIBUTING.md) / [../CODE_OF_CONDUCT.md](../CODE_OF_CONDUCT.md) / [../GOVERNANCE.md](../GOVERNANCE.md) / [../SECURITY.md](../SECURITY.md)：贡献、行为准则、治理与安全披露。
- [../THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md)：字体、7-Zip SFX、btleplug 等第三方组件许可见证。
- [../.github/ISSUE_TEMPLATE/](../.github/ISSUE_TEMPLATE/) / [../.github/PULL_REQUEST_TEMPLATE.md](../.github/PULL_REQUEST_TEMPLATE.md)：Issue/PR 模板与安全私密报告入口。
- [adr/README.md](adr/README.md)：架构决策记录（ADR）索引、模板与状态约定；具体决策见 `adr/NNNN-*.md`。
- [ble-terminal-profiles.md](ble-terminal-profiles.md)：BLE 终端 profile 与连接配置说明。
- [../flutter/README.md](../flutter/README.md)：Flutter 子工程布局与构建/绑定再生成说明。

## 文档维护规则

1. **行为与文档同步**：功能、协议、默认值、配置文件或用户交互发生变化时，更新相关文档；用户可见变更必须同步 `CHANGELOG.md`。
2. **功能与计划分离**：已完成能力压缩写入 `features.md`（大特性/子特性 + 引入版本）；未完成功能、活跃缺陷与工程任务只放在 `roadmap.md`；验收通过后从 roadmap 移除，不在这里保留长篇进度日志。`features.md` 顶部必须声明当前 `VERSION` 并在版本摘要表包含当前行；`roadmap.md` 不写固定日期快照。
3. **历史归档只读**：旧轮次过程、验收证据与制定决策保留在 `archive/`（按版本/主题压缩）或 Git 历史中，不作为当前事实源；当前事实看代码、`features.md`、`roadmap.md` 与 `architecture/*.md`。
4. **架构决策进入 ADR**：涉及跨模块边界、存储格式、安全默认值、并发/性能策略等难以回退的决策，新增 `docs/adr/NNNN-*.md`，并更新 `docs/adr/README.md` 索引。
5. **用例与架构保持分层**：`use-cases.md` 写角色、业务场景和交互流程；`architecture.md` 总览与 `architecture/*.md` 专题只写当前模块职责、数据流和实现约束，不写历史进度日志；安全边界写 `security-model.md`；接口协议写 `protocols.md`；不要把实现细节堆进用例文档。
6. **迭代流程以规范为准**：评估、实现、验证、提交粒度、打包门禁和用户确认规则统一写在 `iteration-workflow.md`，其他文档只引用不重复。
7. **图表使用 Mermaid**：流程图、时序图、状态图尽量使用 GitHub/GitLab 可直接渲染的 `mermaid` 代码块，避免依赖个人绘图工具。
8. **不写死个人绝对路径与环境**：文档中的路径使用仓库相对路径；容器/缓存路径通过环境变量或脚本说明。
9. **语言分工**：根目录公开入口/治理/用户手册以英文为主，用户手册核心章节维护中文镜像（`user-guide/zh-CN/`）；内部架构/功能/路线图/工程文档以中文为主。标识符、命令与文件名保持代码原样；中英文 locale 文案必须同步更新。
10. **文档变更也需评审**：用户明确要求先审阅文档时，文档修改保持未提交状态，待确认后再提交。
11. **自动校验**：`python3 scripts/check-docs.py` 校验当前 `VERSION` 与 `features.md`/`roadmap.md` 版本状态、全仓 Markdown 相对链接、架构专题链接以及 `en.yml`/`zh-CN.yml` 的 key/占位符一致性；CI 质量门禁必须运行。
12. **问题与路线分流**：新缺陷/架构风险/工程治理任务登记到 `roadmap.md`（新编号用 `ISSUE-NNN`，历史编号不复用）；新功能候选也进入 `roadmap.md` 的计划功能；不要在其他文档复制第二份活跃问题表。
