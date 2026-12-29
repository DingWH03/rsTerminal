# ADR-0010: 文档信息架构：功能清单、路线图与历史归档

- 状态：Accepted
- 日期：2026-12-29
- 相关文档：`docs/README.md`、`docs/features.md`、`docs/roadmap.md`、`docs/archive/README.md`、`docs/iteration-workflow.md`、`docs/adr/0009-iteration-docs-governance.md`

## 背景

旧版 `docs/iteration-plan.md`（约 1000 行）同时承载活跃问题、历史进展、验收证据、旧轮次顺序与已完成条目；`docs/iteration-history.md` 与 `docs/feature-roadmap.md` 也存在内容交叉。随着版本迭代，文档难以查找、难以判断当前事实，且缺少配置参考、FAQ、已知限制、平台支持、安全模型、性能、协议与术语等常见开源项目文档。

## 决策

1. **功能与计划分离**：
   - `docs/features.md` 只记录已实现能力，按大特性 → 子特性组织并标注首次版本；不保留测试函数/提交/验收过程日志。
   - `docs/roadmap.md` 只维护未完成的计划功能与活跃问题修复/工程任务，保留优先级、状态、目标与验收摘要；完成并验收后从 roadmap 移除，压缩进 features。
2. **历史压缩归档**：
   - 旧 `iteration-plan.md`、`iteration-history.md`、`feature-roadmap.md` 的详细过程记录不再作为活跃文档维护。
   - `docs/archive/` 按版本/类别压缩保存检视、验收与发布摘要（`v1.2-review.md`、`v1.3-review.md`）；需要审计时可再查 Git 历史。
3. **补齐文档类型**：
   - 用户/公开文档（英文为主 + `zh-CN` 镜像）：`user-guide/configuration.md`、`faq.md`、`known-limitations.md`、`platform-support.md`。
   - 内部工程文档（中文）：`security-model.md`、`performance.md`、`protocols.md`、`glossary.md`。
   - 暂不能完整填写的文档保留页面与待办说明，避免链接失效和信息缺口。
4. **维护规则**：新缺陷/工程任务写入 roadmap，新功能候选进入 roadmap 的计划功能区；完成后只保留功能压缩摘要；`iteration-workflow.md` 只定义协作流程，不保存版本进度；文档索引与维护规则统一放在 `docs/README.md`。

## 后果

### 正面

- 当前事实入口清晰：`features.md` 回答“有什么”，`roadmap.md` 回答“接下来做什么”，`archive/` 回答“以前为什么这样做”。
- 减少重复与长日志，新贡献者更容易定位用户文档、架构约束与开发流程。
- 文档类型覆盖用户配置/FAQ/限制/平台支持与工程安全/性能/协议/术语。

### 代价/风险

- 归档压缩后不再保留逐条进展证据，需要时需查 Git 历史。
- 新旧文档链接需一次性全仓更新，后续需保持索引与链接同步。

## 备选方案

| 方案 | 放弃原因 |
|------|----------|
| 继续维护单一 `iteration-plan.md` | 功能、计划、验收日志混杂，随版本膨胀 |
| 只拆分文件不压缩历史 | 旧日志继续占用维护面并造成事实冲突 |
| 仅保留 README + 代码 | 缺少配置参考、FAQ、安全模型与协议索引，降低可用性 |

## 验证

- 全仓旧路径引用清理，文档相对链接检查通过。
- `docs/README.md` 与用户手册索引覆盖全部新增文档；中英文 locale 文档对应。
