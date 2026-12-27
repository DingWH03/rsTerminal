# rsTerminal 文档索引

本目录是 rsTerminal 的工程文档入口。文档随代码同步维护；涉及架构、流程或安全边界的改动，应在同一轮迭代中更新对应文档，而不是事后补记。

## 推荐阅读路径

| 目标 | 先读 |
|------|------|
| 了解产品能力与主要场景 | [use-cases.md](use-cases.md) → [architecture.md](architecture.md) |
| 参与开发、分支管理与提交 | [development.md](development.md) → [iteration-workflow.md](iteration-workflow.md) |
| 编写或运行测试、查看集成测试用例矩阵 | [testing.md](testing.md) |
| 查看 Flutter UI 组件与交互规范 | [ui-guidelines.md](ui-guidelines.md) |
| 部署 Web 服务、配置 HTTPS 反向代理/systemd/容器 | [web-deployment.md](web-deployment.md) |
| 理解关键设计取舍 | [adr/README.md](adr/README.md) |
| 查看活跃问题或登记新问题 | [iteration-plan.md](iteration-plan.md) |
| 查看已完成历史 / 新功能路线 | [iteration-history.md](iteration-history.md) / [feature-roadmap.md](feature-roadmap.md) |
| BLE 终端协议细节 | [ble-terminal-profiles.md](ble-terminal-profiles.md) |

## 文档清单

- [architecture.md](architecture.md)：系统分层、Rust/Flutter/Web/独立编辑器运行架构、模块边界、数据流、大文本编辑器与安全约束。
- [use-cases.md](use-cases.md)：参与者、用例图、核心交互时序图、会话与高亮状态图、异常/验收场景。
- [development.md](development.md)：分支模型（Develop → RC → Master → Release）、Commit 规范、质量门禁与 CI 对照。
- [testing.md](testing.md)：测试分层、集成测试目录与夹具、用例矩阵、隔离/稳定性约定、运行方式与新增用例清单。
- [ui-guidelines.md](ui-guidelines.md)：Flutter 共享 UI 组件、侧边栏自绘图标与动效、顶部 Toast 提示及页面重构规范。
- [web-deployment.md](web-deployment.md)：Web 服务安全边界、HTTPS 反向代理（Caddy/Nginx）、systemd 与容器部署示例、Cookie 与长轮询配置。
- [iteration-workflow.md](iteration-workflow.md)：每一轮需求评估、实现、验证、提交、打包与汇报的完整协作规范。
- [iteration-plan.md](iteration-plan.md)：活跃问题唯一登记入口，包含优先级/状态/编号规则、新问题模板、问题总表、推荐执行顺序与详细验收。
- [iteration-history.md](iteration-history.md)：已完成或已转移任务的历史归档、提交线索与旧轮次详细记录。
- [feature-roadmap.md](feature-roadmap.md)：新功能候选池、已交付功能摘要与产品路线想法（不混入活跃缺陷表）。
- [adr/README.md](adr/README.md)：架构决策记录（ADR）索引、模板与状态约定；具体决策见 `adr/NNNN-*.md`。
- [ble-terminal-profiles.md](ble-terminal-profiles.md)：BLE 终端 profile 与连接配置说明。
- [../README.md](../README.md)：项目概览、构建运行、Web 服务安全提示与打包入口。
- [../CHANGELOG.md](../CHANGELOG.md)：按版本记录用户可见变更。
- [../VERSION](../VERSION)：当前版本号唯一来源。

## 文档维护规则

1. **行为与文档同步**：功能、协议、默认值、配置文件或用户交互发生变化时，更新相关文档；用户可见变更必须同步 `CHANGELOG.md`。
2. **架构决策进入 ADR**：涉及跨模块边界、存储格式、安全默认值、并发/性能策略等难以回退的决策，新增 `docs/adr/NNNN-*.md`，并更新 `docs/adr/README.md` 索引。
3. **用例与架构保持分层**：`use-cases.md` 写角色、业务场景和交互流程；`architecture.md` 写模块职责、数据流和实现约束；不要把实现细节堆进用例文档。
4. **迭代流程以规范为准**：评估、实现、验证、提交粒度、打包门禁和用户确认规则统一写在 `iteration-workflow.md`，其他文档只引用不重复。
5. **图表使用 Mermaid**：流程图、时序图、状态图尽量使用 GitHub/GitLab 可直接渲染的 `mermaid` 代码块，避免依赖个人绘图工具。
6. **不写死个人绝对路径与环境**：文档中的路径使用仓库相对路径；容器/缓存路径通过环境变量或脚本说明。
7. **中文为主，标识符保持原文**：说明使用中文，crate、API、命令与文件名保持代码原样；中英文 locale 文案必须同步更新。
8. **文档变更也需评审**：用户明确要求先审阅文档时，文档修改保持未提交状态，待确认后再提交。
9. **问题与路线分流**：缺陷/架构风险/工程治理任务登记到 `iteration-plan.md`（新编号用 `ISSUE-NNN`，历史编号不复用）；验收通过后归档到 `iteration-history.md`；新功能想法放入 `feature-roadmap.md`，不混入活跃问题表。
