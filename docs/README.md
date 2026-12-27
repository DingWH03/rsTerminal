# rsTerminal 文档索引

本目录是 rsTerminal 的工程与用户文档入口。公开文档以英文为主，用户手册提供简体中文镜像；内部迭代/架构文档保持中文。文档随代码同步维护；涉及架构、流程或安全边界的改动，应在同一轮迭代中更新对应文档。

## 推荐阅读路径

| 目标 | 先读 |
|------|------|
| 安装、升级、日常使用、数据备份、权限与排障 | [用户手册（英文）](user-guide/README.md) / [用户手册（中文）](user-guide/zh-CN/README.md) |
| 隐私、网络访问与更新检查行为 | [PRIVACY.md](../PRIVACY.md) |
| 参与开发、提交 PR、DCO 与社区规范 | [CONTRIBUTING.md](../CONTRIBUTING.md) → [development.md](development.md) |
| 报告安全问题 / 发布签名现状 | [SECURITY.md](../SECURITY.md) / [release-process.md](release-process.md) |
| 社区治理、支持平台与版本策略 | [GOVERNANCE.md](../GOVERNANCE.md) / [SUPPORT.md](../SUPPORT.md) |
| 编写或运行测试、查看集成测试用例矩阵 | [testing.md](testing.md) |
| 查看 Flutter UI 组件与交互规范 | [ui-guidelines.md](ui-guidelines.md) |
| 部署 Web 服务、配置 HTTPS 反向代理/systemd/容器 | [web-deployment.md](web-deployment.md) |
| 理解产品能力与主要场景 | [use-cases.md](use-cases.md) → [architecture.md](architecture.md) |
| 理解关键设计取舍 | [adr/README.md](adr/README.md) |
| 查看活跃问题或登记新问题 | [iteration-plan.md](iteration-plan.md) |
| 查看已完成历史 / 新功能路线 | [iteration-history.md](iteration-history.md) / [feature-roadmap.md](feature-roadmap.md) |
| BLE 终端协议细节 | [ble-terminal-profiles.md](ble-terminal-profiles.md) |
| 内部每轮迭代协作与交付流程 | [iteration-workflow.md](iteration-workflow.md) |

## 文档清单

### 用户与公开文档

- [../README.md](../README.md) / [../README.zh-CN.md](../README.zh-CN.md)：项目首页、平台矩阵、下载安装入口、文档导航。
- [user-guide/README.md](user-guide/README.md)：用户手册索引（安装、快速开始、数据与备份、权限、快捷键、排障、无障碍/翻译）；中文镜像见 [user-guide/zh-CN/README.md](user-guide/zh-CN/README.md)。
- [../PRIVACY.md](../PRIVACY.md)：本地数据、更新检查 opt-in、网络访问与诊断信息隐私说明。
- [web-deployment.md](web-deployment.md)：Web 服务安全边界、HTTPS 反向代理（Caddy/Nginx）、systemd 与容器部署示例、Cookie 与长轮询配置。
- [../SUPPORT.md](../SUPPORT.md)：支持渠道、平台支持矩阵与版本支持政策。
- [../CHANGELOG.md](../CHANGELOG.md)：按版本记录用户可见变更。
- [../VERSION](../VERSION)：当前版本号唯一来源。

### 社区与发布治理

- [../CONTRIBUTING.md](../CONTRIBUTING.md)：外部贡献入口、开发环境、检查命令、PR 流程与 DCO。
- [../CODE_OF_CONDUCT.md](../CODE_OF_CONDUCT.md)：Contributor Covenant 2.1 行为准则与举报渠道。
- [../GOVERNANCE.md](../GOVERNANCE.md)：维护者、决策、评审、发布权限与成为维护者。
- [../SECURITY.md](../SECURITY.md)：版本支持、私密漏洞披露与范围。
- [release-process.md](release-process.md)：版本/tag 流程、Android 签名 Secrets、GPG/Windows 签名现状、AppImage 工具固定与第三方声明打包。
- [../THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md)：字体、7-Zip SFX、btleplug 等第三方组件许可见证。
- [../.github/ISSUE_TEMPLATE/](../.github/ISSUE_TEMPLATE/) / [../.github/PULL_REQUEST_TEMPLATE.md](../.github/PULL_REQUEST_TEMPLATE.md)：Issue/PR 模板与安全私密报告入口。

### 工程与架构文档

- [architecture.md](architecture.md)：系统分层、Rust/Flutter/Web/独立编辑器运行架构、模块边界、数据流、大文本编辑器与安全约束。
- [use-cases.md](use-cases.md)：参与者、用例图、核心交互时序图、会话与高亮状态图、异常/验收场景。
- [development.md](development.md)：分支模型（Develop → RC → Master → Release）、Commit 规范、质量门禁、DCO 与 CI 对照。
- [testing.md](testing.md)：测试分层、集成测试目录与夹具、用例矩阵、隔离/稳定性约定、运行方式与新增用例清单。
- [ui-guidelines.md](ui-guidelines.md)：Flutter 共享 UI 组件、侧边栏自绘图标与动效、顶部 Toast 提示及页面重构规范。
- [iteration-workflow.md](iteration-workflow.md)：维护者/AI 每轮需求评估、实现、验证、提交、打包与汇报的完整协作规范。
- [iteration-plan.md](iteration-plan.md)：活跃问题唯一登记入口，包含优先级/状态/编号规则、新问题模板、问题总表与详细验收。
- [iteration-history.md](iteration-history.md)：已完成或已转移任务的历史归档、提交线索与旧轮次详细记录。
- [feature-roadmap.md](feature-roadmap.md)：新功能候选池、已交付功能摘要与产品路线想法（不混入活跃缺陷表）。
- [adr/README.md](adr/README.md)：架构决策记录（ADR）索引、模板与状态约定；具体决策见 `adr/NNNN-*.md`。
- [ble-terminal-profiles.md](ble-terminal-profiles.md)：BLE 终端 profile 与连接配置说明。
- [../flutter/README.md](../flutter/README.md)：Flutter 子工程布局与构建/绑定再生成说明。

## 文档维护规则

1. **行为与文档同步**：功能、协议、默认值、配置文件或用户交互发生变化时，更新相关文档；用户可见变更必须同步 `CHANGELOG.md`。
2. **架构决策进入 ADR**：涉及跨模块边界、存储格式、安全默认值、并发/性能策略等难以回退的决策，新增 `docs/adr/NNNN-*.md`，并更新 `docs/adr/README.md` 索引。
3. **用例与架构保持分层**：`use-cases.md` 写角色、业务场景和交互流程；`architecture.md` 写模块职责、数据流和实现约束；不要把实现细节堆进用例文档。
4. **迭代流程以规范为准**：评估、实现、验证、提交粒度、打包门禁和用户确认规则统一写在 `iteration-workflow.md`，其他文档只引用不重复。
5. **图表使用 Mermaid**：流程图、时序图、状态图尽量使用 GitHub/GitLab 可直接渲染的 `mermaid` 代码块，避免依赖个人绘图工具。
6. **不写死个人绝对路径与环境**：文档中的路径使用仓库相对路径；容器/缓存路径通过环境变量或脚本说明。
7. **语言分工**：根目录公开入口/治理/用户手册以英文为主，用户手册核心章节提供中文镜像；内部架构/迭代文档以中文为主。标识符、命令与文件名保持代码原样；中英文 locale 文案必须同步更新。
8. **文档变更也需评审**：用户明确要求先审阅文档时，文档修改保持未提交状态，待确认后再提交。
9. **问题与路线分流**：缺陷/架构风险/工程治理任务登记到 `iteration-plan.md`（新编号用 `ISSUE-NNN`，历史编号不复用）；验收通过后归档到 `iteration-history.md`；新功能想法放入 `feature-roadmap.md`，不混入活跃问题表。
