# rsTerminal UI 组件与交互规范

本文约定 Flutter 界面的基础视觉 token、共享组件与交互规则。新页面优先使用 `flutter/lib/src/shared/ui.dart` 中的组件，保持紧凑密度，不改变终端渲染区域。

## 1. 设计原则

1. **紧凑但不拥挤**：保持 `AppSizes` 的 28–32px 控件高度，分组间距以 10–12px 为主，不使用大面积留白。
2. **统一语义层级**：一张面板只表达一个主题（`AppSection`），普通说明放 subtitle/hint，校验错误用 `AppMessageBanner` 或 `LabeledField.error`。
3. **少用嵌套卡片**：列表项使用 `AppEntityTile`/`AppSettingRow`，默认轻量平铺并用选中底色强调（`AppEntityTile.flat`），仅监视区块、命令块、文件传输状态条使用轻边框容器，不要在大卡片里继续嵌套 Card。
4. **图标统一网格**：侧边栏使用 `app_nav_icons.dart` 的自绘矢量图标（24×24 网格、统一线帽/圆角/光学盒）；其他位置继续使用 `AppIcons`/Material 图标。
5. **动效短促**：沿用 `shared/motion.dart` 的 `kMotionFast/Normal/Slow`；只做淡入和小幅位移/旋转，不做夸张缩放。
6. **终端渲染隔离**：UI 框架组件不得包裹或重建终端画面；提示浮层通过全局 Overlay 独立显示。

## 2. 组件清单

| 组件 | 位置 | 用途 |
|------|------|------|
| `AppDialogFrame` | `shared/ui.dart` | 统一对话框标题/关闭/正文滚动/底部操作栏，支持自定义最大宽高与固定高度 |
| `AppSection` | `shared/ui.dart` | 设置、表单分组容器，统一标题、说明、图标与边框 |
| `LabeledField` | `shared/widgets.dart` | 统一字段标签、提示与错误文本；`SectionCard` 兼容包装 `AppSection` |
| `AppSettingRow` | `shared/ui.dart` | 统一“标题 + 说明 + 尾部控件”的紧凑设置/跳转行 |
| `AppSwitchRow` / `AppCheckboxRow` | `shared/ui.dart` | 设置开关与复选行，统一点击行为与紧凑密度 |
| `AppDisclosureSection` | `shared/ui.dart` | 默认折叠的高级设置分组（连接编辑中的环境变量/端口转发） |
| `AppEntityTile` | `shared/ui.dart` | 连接、用户、Profile、SSH Key 等实体列表项；支持 `flat` 侧栏平铺风格 |
| `SidebarSectionHeader` | `shared/ui.dart` | 侧边栏列表分区标题、计数与右侧紧凑操作按钮 |
| `AppSearchField` / `AppFilterChip` | `shared/ui.dart` | 侧栏搜索与筛选标签 |
| `AppIconBadge` / `AppCompactIconButton` | `shared/ui.dart` | 紧凑图标容器与工具栏按钮 |
| `AppMessageBanner` | `shared/ui.dart` | 表单/对话框错误与提示条 |
| `AppInfoRow` | `shared/ui.dart` | 关于页等键值信息对齐展示 |
| `showAppToast` | `shared/app_toast.dart` | 屏幕顶部居中半透明毛玻璃 Toast（替代 SnackBar） |
| `AppNavGlyphIcon` | `app_nav_icons.dart` | 侧边栏自绘矢量图标（normal/active 两态） |

## 3. 交互约定

- **侧边栏**：图标固定 20px 光学盒；切换标签使用 `AnimatedSwitcher` 淡入 + 2px 位移，时长复用任务切换器（进入 190ms / 退出 140ms）；系统启用“减少动画”时关闭动效。六个页面统一采用 4–6px 边距、26px 顶栏图标按钮、8px 圆角与 12/10.5px 标题/副标题层级；活动、全部连接、命令、文件使用轻量平铺行与选中着色，监视区块和命令块使用轻边框容器。首页为工作台：2×2 快捷入口、当前会话卡片、最多 4 条最近/收藏连接（完整列表留在“全部”），底部固定全宽“设置”入口。侧栏文件面板路径栏为 32px（上级 + 可双击编辑的路径胶囊 + 更多菜单），文件行保持 38px 紧凑双行，底部存储条约 22px，仅传输时展开轻边框进度卡。
- **工作区首页**：快速开始三个入口放在同一圆角面板内，共用统一主色图标、内部分隔线与悬停反馈；宽屏三列横排，窄屏改为纵排。
- **连接编辑**：基础信息、连接参数、高级选项分组；环境变量与端口转发默认折叠；窄屏字段自动单列排布；所有现有校验/密钥/ProxyJump 行为不变。
- **设置页**：保留桌面左栏与移动端底部导航结构；各 tab 统一使用 `AppSection` 与设置行，不再混用裸 Card/ListTile/SwitchListTile。
- **提示 Toast**：只显示在屏幕顶部居中（AppBar/标题栏上方区域），半透明毛玻璃 + 轻阴影，带图标与可选操作按钮；新提示立即替换旧提示，默认 1.5s 自动淡出（错误/警告 2.4s），不遮挡终端底部输入/状态区。
- **对话框**：统一圆角 `AppRadii.large`、边框、标题行与固定底部操作栏；窄屏内容可滚动且底部按钮始终可见。

## 4. 测试与回归要求

- 修改 UI 组件或侧边栏/设置/连接页面时运行 `flutter analyze` 与 `flutter test`。
- 组件/交互测试覆盖：图标固定尺寸、侧边栏切换动画与减少动画、Toast 顶部位置与操作按钮、连接高级项默认折叠与窄屏无溢出、设置各 tab 无溢出。
- 不新增依赖、不修改生成文件；不触碰 `terminal_surface*` 等终端渲染代码。
