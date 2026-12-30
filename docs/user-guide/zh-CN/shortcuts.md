# 快捷键

快捷键按作用域生效：先检查全局，再检查当前工作区（终端/编辑器/文件）；自动重复事件会消费但不重复触发。可在“设置 → 快捷键”中查看、修改、禁用（清空组合键）、单项/全部重置；覆盖值保存在 `prefs.json`。

## 全局

| 操作 | 默认 |
|------|------|
| 打开设置 | `Ctrl+,` |
| 新建本地终端 | `Ctrl+Shift+T` |
| 切换任务切换器 | `Ctrl+Shift+P` |
| 下一个会话 | `Ctrl+Tab` 或 `Ctrl+PageDown` |
| 上一个会话 | `Ctrl+Shift+Tab` 或 `Ctrl+PageUp` |
| 切换侧边栏 | `Ctrl+Shift+B` |
| 切换终端全屏 | `F11` |

## 终端

| 操作 | 默认 |
|------|------|
| 复制选中文本 | `Ctrl+Shift+C` |
| 粘贴 | `Ctrl+Shift+V` |
| 全选 | `Ctrl+Shift+A` |
| 终端内搜索 | `Ctrl+Shift+F` |
| 下一个/上一个搜索结果 | `F3` / `Shift+F3`（搜索栏打开时） |
| 终端向上/向下翻页 | `Shift+PageUp` / `Shift+PageDown` |
| 放大 | `Ctrl+=` 或 `Ctrl+Shift+=` |
| 缩小 | `Ctrl+-` |
| 重置缩放 | `Ctrl+0` |

虚拟键盘开关与搜索控件也可在终端界面操作。OSC 8 链接、OSC 52 剪贴板请求与多行粘贴可能弹出确认框；复制与粘贴确认可在“设置 → 终端 → 终端行为”中分别关闭。

## 内置文本编辑器

| 操作 | 默认 |
|------|------|
| 保存当前文件 | `Ctrl+S` |
| 全部保存 | `Ctrl+Shift+S` |
| 关闭当前文件 | `Ctrl+W` |
| 全部关闭 | `Ctrl+Shift+W` |
| 打开搜索侧边栏 | `Ctrl+F` |
| 下一个/上一个匹配 | `F3` / `Shift+F3` |

## 文件管理器

| 操作 | 默认 |
|------|------|
| 复制文件 | `Ctrl+C` |
| 剪切文件 | `Ctrl+X` |
| 粘贴文件 | `Ctrl+V` |
| 全选文件 | `Ctrl+A` |
| 搜索/过滤 | `Ctrl+F` |
| 编辑路径 | `Ctrl+L` |
| 显示隐藏文件 | `Ctrl+H` |
| 新建文件夹 | `Ctrl+Shift+N` |
| 重命名 | `F2` |
| 删除 | `Delete` |
| 刷新 | `F5` |
| 上级目录 | `Backspace` 或 `Alt+Up` |
| 打开选中项 | `Enter` |
| 清除选择/搜索 | `Escape` |

默认定义位于 `flutter/lib/src/app/app_shortcuts.dart`，实际生效值以设置页为准。
