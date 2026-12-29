# ADR-0009: 迭代协作规范与文档治理

- 状态：Superseded in part by [ADR-0010](0010-documentation-information-architecture.md)
- 日期：2026-12-27
- 相关文档：`docs/README.md`、`docs/development.md`、`docs/iteration-workflow.md`、`docs/features.md`、`docs/roadmap.md`、`docs/archive/`、`CHANGELOG.md`

> 说明：本 ADR 的迭代协作规范仍然有效；其中旧迭代文档结构（`iteration-plan.md`/`iteration-history.md`/`feature-roadmap.md`）已由 ADR-0010 取代并归档。

## 背景

本项目由维护者与 AI 多轮协作迭代。历史经验表明：评估轮偷改代码、未确认就提交/打包、特性提交混在一起、文档/CHANGELOG 版本写错、生成绑定未同步、只在单平台验证却声称全平台通过，都会造成返工与回滚困难。同时 docs 目录缺少索引、用例、ADR 与统一迭代规范，新贡献者难以快速理解架构与工作方式。

## 决策

1. **文档目录分层**：
   - `docs/README.md` 作为文档入口与维护规则。
   - `architecture.md` 记录当前实现结构与安全/性能约束；`use-cases.md` 记录参与者、用例、时序与状态图。
   - `development.md` 管理分支模型、Commit 类型、CI 门禁；`iteration-workflow.md` 固化每轮评估→拍板→实现→验证→提交→打包→汇报流程。
   - `adr/` 收录重大设计取舍及模板/索引；`iteration-plan.md` 只维护活跃问题登记（优先级/状态/编号/模板/总表/详情），`iteration-history.md` 归档已完成与转移记录，`feature-roadmap.md` 收录新功能候选；`ble-terminal-profiles.md` 保留 BLE 细节。
2. **迭代协作规范**（详见 `iteration-workflow.md`）：
   - 评估轮只分析不改代码；用户拍板后实现。
   - 用户说“先别提交/看完文档再提交”时，改动保持未提交；不自行 push/tag。
   - 提交必须分特性、Conventional Commits；生成绑定/共享模型与各特性提交按依赖组织；用户指出 changelog/文档位置错误时用 amend/rebase 修正本地提交。
   - 打包仅在用户要求时执行；“仅打包 AppImage”只产 AppImage，未特别限定则生成当前环境可用的标准 Linux/Web 产物；缺工具须说明，不伪造。
   - 每轮完整验证 Rust/Flutter/Web/版本检查并如实报告跨平台待验证项。
3. **文档与代码同步责任**：行为/结构/安全决策变化更新对应文档和 `CHANGELOG.md`；用户要求审阅文档时文档修改同样保持未提交，直至确认。

## 后果

### 正面

- 每轮协作行为有明确规范与检查清单，减少误提交、漏测试、错版本和沟通误差。
- 新成员可从文档索引按角色快速进入架构/用例/开发/迭代流程/ADR。
- 重大决策有固定格式和历史记录，便于回顾设计原因和回滚评估。

### 代价/风险

- 文档数量增加，需要持续维护同步；规范本身也可能随实践演进。
- 部分平台/环境无法在当前机器验证，需要维持“待验证项”透明汇报。

### 缓解

- 文档维护规则（docs/README.md）要求同步更新与 Mermaid 图表，新增 ADR 必须更新索引。
- 迭代计划与 ADR 均标注状态，定期清理/更新已过时条目；每次迭代按检查清单执行。

## 备选方案

| 方案 | 放弃原因 |
|------|----------|
| 只保留 README + 代码 | 决策上下文与协作规范丢失，重复踩坑 |
| 只写一份超大文档 | 难检索、职责混杂，难以逐类维护 |
| 只依赖聊天记录约定 | 不可持久化、对后来者不可见 |

## 验证

- 文档审查：检查所有 `docs/**` 相对链接可解析、无个人绝对路径（示例命令使用环境变量/约定路径）。
- 本次文档变更保持未提交，等待用户审阅确认后再提交。
