# Changelog

所有重要变更记录在此文件。版本号以根目录 `VERSION` 为唯一来源。

## 1.2.7

- 修复终端滚轮滚动：全屏 TUI 鼠标滚轮按指针单元格发送 SGR 滚轮事件，备用屏幕上下方向修正，确保 `opencode` 等分栏界面滚轮作用于正确窗格。
- 大文件编辑器改为彻底虚拟化大文件视图：未开启自动换行且页面超过 64 KiB 时仅挂载可视窗口附近的行，编辑、滚动、搜索定位、全选/复制/剪切、IME 与保存均作用于完整页内容，避免整页 `TextField` 布局与高亮开销。
- 新增独立可扩展的 `rsterm-highlight` Rust crate：语法高亮由后台工作线程异步分词并增量缓存 UTF-16 token，前端只按可见范围显示；滚动时已高亮内容不会被清空，局部编辑仅替换受影响范围，后续可扩展更多语言/LSP 提供者；同类耗时处理继续下沉到 Rust 后端。
- 修复 Windows 输入法体验：预输入文本浮层与 IME 候选窗优先跟踪终端光标，光标不可定位时回退到终端中央（`setComposingRect`/`setCaretRect` 随光标、尺寸与缩放更新）。
- 新增 GitHub 最新稳定版更新检查：启动后非侵入式提示，关于页支持手动检查并打开发布页，不自动下载或安装。
- 优化会话标题：空闲时优先显示保存的连接名称/主机名而非通用 `user@host`，运行命令或终端标题仍保持更高优先级。
- 任务切换器打开时自动将当前会话卡片居中显示；新增多任务切换器快捷键（默认 `Ctrl+Shift+P`），支持在设置中修改或清空。
- 修复 Windows cmd/PowerShell 标签补全显示错位：本地 Windows 终端关闭 zsh 专用行编辑兼容逻辑，恢复标准 CR/LF 与回车覆盖语义。

## 1.2.6

- 修复 Windows 终端退格键无法删除输入：直接发送 DEL 并重置隐藏 IME 缓冲。
- 修复 Delete 等控制字符被误当作可打印文本路由到隐藏输入法缓冲的问题；修复 Delete 删除中文宽字符时显示多删字符/误删提示符：CUB/CUF 按显示列精确移动，DEL 完整擦除宽字符，擦除区间不再残留半个宽字符。
- 修复 Android 无法定位 `known_hosts` 的问题：Android 使用应用数据目录下的 `.ssh` 目录并自动创建父目录。
- 重构终端输入路由：将平台差异、硬件按键、虚拟键盘特殊键/文本、IME 文本同步与隐藏缓冲重置统一到 `TerminalInputController`，并补充 Windows/Web/Android 及虚拟键盘输入路径的单元测试。

## 1.2.5

- 修复发布构建：解决 Clippy `manual_range_patterns`/`single_match`/`collapsible_if` 告警、`cargo-deny` 清单兼容与工具链问题，并修正 Master CI 发布包匹配。
- 修复 Windows 终端普通按键在按键处理阶段被拦截、未进入平台文本输入的问题。
- 统一修复基础快捷键与输入行为：快捷键连发不再重复触发或泄漏控制字节，终端支持 AltGr、数字键盘、Shift 字符与带修饰键的导航/功能键，虚拟键盘修饰键作用于特殊键；完善任务切换器按键隔离、终端搜索框 Esc/Shift+Enter、文件管理与编辑器焦点恢复，以及集成编辑器快捷键作用域。
- 完整包含 1.2.4 的安全加固、稳定性改进与新功能。

## 1.2.4

- 加固 Web 服务认证与请求边界：非回环绑定强制要求可选 `--token` 密钥，Host/Origin 校验、请求体/并发限制、静态文件符号链接越界防护，并支持 token 换取 HttpOnly/SameSite=Strict Cookie 会话。
- 加固文件路径边界与独立编辑器 IPC 来源校验。
- SSH 终端与 SFTP 启用 `known_hosts` 主机密钥校验：首次连接弹窗确认 SHA256 指纹，已知主机密钥变更直接拒绝。
- 收敛凭据 DTO 与日志：bootstrap 不再下发 SSH/用户明文密码，新增独立密码设置接口，敏感类型脱敏 `Debug` 与 `zeroize` 清理。
- 收敛生产路径锁中毒/静默失败；Web 服务空闲轮询退避；数据库批量 savepoint 与 fsync 原子写盘；Web codec 生成与 Bridge 统一契约；拆分大文件；CI Actions 固定 SHA、Rust 缓存与 `cargo deny`。
- 新功能：SSH agent 认证与 `~/.ssh/config` 导入、终端滚动缓冲搜索与高亮、OSC 8 链接安全打开、OSC 52 与多行粘贴确认、iTerm2/Windows Terminal 主题导入与字体导入。
- 补充当前架构文档并清理失效文档引用与个人绝对路径。

## 1.2.3

- 优化大文本编辑：512 KiB 分页、搜索引擎结果缓存、超长行保护、视口级语法/搜索绘制层。
- 修复文件拖放数据读取时序、Windows 系统文件剪贴板与 Web 终端中文输入。
- Web 端内置本地 CJK 字体回退，修复部分中文字符缺字。
- Linux/macOS 终端接入系统 TextInput/IME，支持 fcitx 中文输入。
