# 无障碍与翻译

## 无障碍

RsTerminal 关注键盘、触摸与辅助设置下的可用性，但尚未经过正式 WCAG 审计。目前包括：

- 全局/终端/编辑器/文件管理器快捷键，可在“设置 → 快捷键”中自定义或禁用。
- 对话框与设置使用标准 Material 语义，紧凑设置行和导航项提供语义标签/选中状态。
- 界面文字缩放限制在 0.8–2.0，避免布局过度挤压；终端字体与字宽可在 Profile 中调整。
- 侧边栏/任务切换器自定义动效遵循系统“减少动画”设置；支持系统浅色/深色主题。
- 使用顶部居中 Toast 替代 SnackBar，避免提示遮挡终端输入/状态区。

已知不足：暂无独立高对比度主题、尚未对所有面板完成读屏审查、终端画布未暴露为完整无障碍文本树。遇到无障碍问题请提供平台、辅助技术与复现步骤提 issue。

## 语言

界面提供 English 与简体中文，可在“设置 → 通用 → 语言”选择跟随系统/English/中文。文案文件位于：

- `flutter/assets/locales/en.yml`
- `flutter/assets/locales/zh-CN.yml`

两份文件的 key 集合必须一致，`flutter test` 会校验。

## 参与翻译

1. 提 issue 或 PR 说明要新增/修改的语言或文案。
2. 从 `en.yml` 复制 key，保留 `%{name}` 占位符，不在 Dart 中写死可见文本。
3. 新增 key 时同步更新 `en.yml` 与 `zh-CN.yml`（在接入更多语言前两份现有文案必须同时存在）。
4. 运行 `flutter analyze` 与 `flutter test`，布局长度变化较大时附截图。
5. 文档以英文为主，简体中文用户手册位于 `docs/user-guide/zh-CN/`。提交规则（DCO/PR）见 [CONTRIBUTING.md](../../../CONTRIBUTING.md)。
