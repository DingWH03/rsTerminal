# Changelog

所有重要变更记录在此文件。版本号以根目录 `VERSION` 为唯一来源。

## 1.3.6

- 构建与发布：修复 Android 调试包内容校验误报，使 CI 调试包与正式发布包分别按对应产物结构校验。
- 会话信息说明：明确 SSH 会话显示的主机/IP 来自连接配置，不读取操作系统主机名。
- 文档体系：拆分已实现功能与路线图/修复计划，按版本归档旧迭代记录，并补充配置、FAQ、已知限制、平台支持、安全模型、性能、协议与术语文档。

## 1.3.5

- 会话列表与任务切换器：保存连接时名称可留空，未命名 SSH 默认显示 `用户名@主机`，命名连接会话显示 `名称(IP)`；第二行空闲显示工作路径、运行命令时显示活动名称，减少切换时的识别干扰。
- 编辑器与数据安全：Android 通知栏退出会先确认未保存文档；独立编辑器与 Web 编辑器重连/重载使用正确且单调递增的页面 revision，过期编辑返回冲突；同步队列改为批量原子提交，提升连续输入与大文件编辑流畅度。
- 体验与文案：终端中文等宽字符保持自然字形比例并在单元格内居中，仅压缩超宽字形，修复文字被横向拉扁的问题；精简设置页与提示文案，去除实现细节；编辑器 IPC 关闭握手在编辑器异常断开时立即结束，不再长时间等待。
- 发布质量：仅 Release 执行打包产物运行时冒烟（Linux/Windows 安装包与 Web 服务端），冒烟启动真实应用壳；完善 CHANGELOG/FRB/锁文件/发布资产校验。

## 1.3.4

- 修复 1.3.2/1.3.3 桌面端（Windows/Linux）与 Android 启动失败、进程驻留但无窗口/界面的问题：重新生成 FRB 绑定，将动态库加载 stem 从 `cargo metadata` 失败时的 `UNKNOWN` 回退恢复为 `rust_lib_rsterm`（1.3.2 起 `RustLib.init()` 因而查找 `UNKNOWN.dll`/`libUNKNOWN.so`，在 `runApp()` 前抛错留下无窗口进程）；新增生成绑定回归测试并在质量门禁执行。`main()` 增加顶层启动异常兜底与最小 `StartupErrorApp` 错误界面，`EditorIpcServer.start` 失败不再阻塞主界面；新增 `--smoke-test` 启停检查，Linux/Windows 构建与 CI 执行冒烟。
- 编辑器与文件数据安全：增量页编辑仅在 Rust 确认成功后从待同步队列移除，失败/异常保留未确认编辑并阻止保存；页面返回 revision 并在 `files_text_apply_edit` 校验 `expectedRevision`，过期/冲突时保持 dirty、阻止保存并提示重新加载；关闭会话、批量关闭、退出及独立编辑器通过 IPC 握手请求确认未保存文档（支持取消，快照刷新不静默移除 dirty 文档）；SFTP READDIR 与文件拖拽统一校验单段名称，拒绝路径穿越/分隔符/NUL；本地打开文件读取与 `files_prepare_drag` 增加大小与名称限制。
- 终端与协议健壮性：CSI 计数参数按屏幕尺寸上限 clamp，超大/负数参数使用饱和运算；PTY resize 改为非阻塞最新值槽，消除 Engine 锁内等待写线程的死锁风险，rows/cols 限制 1..=1000 并在 Engine/Web RPC 校验；本地终端子进程环境移除 `RSTERM_WEB_TOKEN`/`RSTERM_DB_PASSWORD`；主题颜色仅接受 ASCII 十六进制；URL 查询解码按字节处理并保留路径 `+` 语义；RPC 整数字段严格校验字符串/浮点/溢出；选区范围按屏幕虚拟行 clamp；`RuntimeDelta` 增加 `focusedSessionId` 增量、会话元数据完整比较。
- Web/服务端加固：`/api/rpc` 与 `/api/login` 要求 JSON Content-Type，Origin 按 scheme+主机+端口与 Host authority 精确匹配（拒绝同主机跨端口/跨协议）；长轮询 `waitMs` 在入口与 RPC 共用严格解析，限制单客户端并发等待；缓存更新加互斥锁并恢复锁中毒、限制 `clientId` 长度与客户端 LRU；打开文件任务按签名变化唤醒、支持 TTL/关闭/取消清理并移除忙轮询；Web bridge 按会话 FIFO 串行 RPC 并暴露传输错误；Web 独立编辑器复用已有窗口通过 localStorage/storage 事件聚焦，拦截弹窗提示，`pagehide` 尽力关闭文档。
- 模型与跨平台一致性：`ConnectionData`/`UserData.copyWith` 支持显式 `null` 清空可空字段；Windows runner 按 basename 精确匹配编辑器可执行文件（含 `editor` 的主程序路径仍进主界面），移除失效的 Windows 独立编辑器快捷方式/副本并补充 MSVC 运行时打包校验；Linux tarball 增加 `rsTerminal` 链接，修正 RPM/DEB 运行依赖与 Gradle 镜像顺序。
- 发布与供应链门禁：新增/加强 `check-version.sh`（CHANGELOG/lock/FRB 生成物一致性）、FRB 生成物校验、`extract-changelog.sh`、`check-release-assets.sh`（版本精确匹配、tar/zip/deb/APK 内容、动态库与 FRB stem 检查）、`check-apk-contents.sh`（APK 原生库/loader/versionName/签名）与 lockfile 同步脚本；Release workflow 校验稳定 tag 格式与 master 祖先、使用 CHANGELOG 生成发布说明、默认创建 draft Release，质量/构建门禁启用 `--locked`/`--enforce-lockfile`、重复 deb 构建移除；README/安装/排障/SUPPORT/发布文档补充 `v1.3.2`/`v1.3.3` 禁止下载警示与 1.3.4 说明。
- 修复全量检视 `ISSUE-009`～`ISSUE-024`（6 项 P0、10 项 P1），新增对应 Rust/Flutter/脚本回归测试与文档记录。

## 1.3.3

- 终端帧性能：metrics 状态采样不再误触发终端帧失效/会话列表重建；无关偏好与未变化的保存不使全部终端失效，Profile 变更仅影响相关会话；Web 多客户端共享预序列化列式帧（`Arc<RawValue>`），`webPoll` 不再逐客户端深拷贝整帧，Flutter Web 使用列式 TypedData 存储并避免逐 cell 对象分配与启用绘制。
- 大文本编辑器：页面行/列指标与折行行数改为增量更新（Fenwick 行顶索引），单键只处理受影响行片段；页面编辑改为增量 UTF-16 编辑操作同步到 Rust，保存/搜索/翻页前按序 flush，不再整页回写；搜索高亮由 Rust 使用与搜索相同的正则引擎/选项计算，支持 `(?i)` 等内联标志并避免 UI 线程正则回溯。
- 诊断日志：日志路径解析、尾部截断与脱敏统一由 Rust 提供，关于页与诊断导出经过 `diagnosticsLogPath`/`diagnosticsLogTail`（含 Web RPC 与编辑器 IPC），移除 Dart 重复实现与二次脱敏；Web 诊断含服务器脱敏摘录并遵循服务器 `RSTERM_LOG_DIR`，同步隐私与用户文档。
- Web 选区复制统一调用 Rust `selectionText` 异步 RPC，软换行、宽字符/续位、尾随空白与滚动缓冲语义与桌面一致，复制失败显示明确提示；补齐中英文 locale。
- 文件管理器网格预览改为有界批量接口：单批最多 12 个目录、每目录最多 8 项与准确总数，远端 SFTP 最多 2 路并发；前端仅在网格实际构建可见/邻近目录时按本地 6/远端 2 预算排队，远端延迟触发并在导航/刷新时取消过期请求。
- 补充终端帧失效/缓存、Web 帧编码解码、诊断 Engine/Web/IPC、增量文本编辑与高亮、目录预览等集成与回归测试，并同步架构/测试/ADRs/发布文档。

## 1.3.2

- 修复文本编辑器搜索/高亮刷新时滚动条被拉回、拖不动的问题。
- 终端未染色文字自动着色改由 Rust 终端核心在帧边界批量计算并存入单元格（类似 ANSI 前景色，随滚动缓冲/重排保留）；仅开关开启后写入的主屏幕新输出着色，开启前历史不回算，vim/top 等备用屏幕不着色；配色统一来自 Rust 并同步下发给编辑器。终端帧投影增加会话级缓存，滚动缓冲视觉行裁掉尾部空白并压缩单元格样式，降低取帧重复计算与大回滚内存占用；设置 → 终端可关闭自动着色。缓冲同步更新帧，修复 opencode 等 TUI 中文输入预览/候选窗位置偏移。
- Web 终端帧改为按会话 revision 增量推送，单个终端变化不再触发全部终端帧重传；服务端缓存预序列化的列式紧凑单元格 JSON（codes/fgs/bgs/flags），Flutter Web 兼容紧凑与旧格式解码；保存终端配置/Profile 后及时刷新帧缓存（1.3.2 的 RPC 轮询仍按客户端构造整帧响应，1.3.3 才改为共享预序列化帧与零逐格对象解码）。诊断日志尾部读取、截断与敏感信息脱敏下沉到 Rust 日志模块，监控视图直接使用后端已限窗的历史数据。
- 终端新增搜索结果 `F3`/`Shift+F3` 与上下翻页 `Shift+PageUp`/`Shift+PageDown` 快捷键；会话切换在 `Ctrl+Tab`/`Ctrl+Shift+Tab` 外补充 `Ctrl+PageDown`/`Ctrl+PageUp`。
- 侧边栏监视顶部显示当前主机 IP；侧边栏六个切换按钮移除横向滚动竞争，避免偶发无法点击。

## 1.3.1

- 升级依赖：`russh 0.67`、`btleplug 0.13.7`、`aes-gcm 0.11`、`windows-sys 0.101`、Flutter/Dart 包与 GitHub Actions；同步 btleplug Android Java 源码与 JNI 0.22，修复升级兼容问题。
- 修复 Android/Web 外部链接打开；手动检查更新失败时明确报错；Android 诊断导出改为系统分享。
- 加固诊断脱敏及导出文件权限/唯一命名，日志路径支持 `RSTERM_LOG_DIR`（1.3.1 的 Web 诊断不含服务端日志；1.3.2 起改为经认证 RPC 获取服务端脱敏摘录）。
- 修复 Android 权限设置跳转回退与 release 签名聚合任务检查；补齐 7-Zip 许可证资产；任务切换器遵循系统减少动画。
- 更新离线构建、依赖安全扫描、Android 签名迁移与诊断相关文档。

## 1.3.0

- 重构 UI 组件与视觉规范：建立共享的 `AppDialogFrame`/`AppSection`/`AppSettingRow`/`AppSwitchRow`/`AppDisclosureSection`/`AppEntityTile`/`AppToast` 等控件，统一对话框、表单、分组、列表与设置项风格，并补齐窄屏布局测试。
- 侧边栏改为统一 24×24 网格的自绘矢量图标族，修复活动会话图标辨识度与各图标视觉尺寸不一致问题；切换侧边栏标签增加与任务切换器一致的快速淡入/位移动画。
- 新建/编辑连接对话框重构为“基础信息 / 连接参数 / 高级选项”分组，环境变量与端口转发默认折叠，SSH 字段采用响应式双列布局，保留所有 ProxyJump 与凭据逻辑。
- 设置页各标签页与子对话框（用户、终端 Profile、SSH Key 管理、数据库加密、快捷键、关于、Android 权限）统一使用共享分组/设置行/表单/错误提示组件；保留原有导航布局与紧凑密度。
- 用屏幕顶部居中的半透明毛玻璃 Toast 替代 Material SnackBar，避免“已复制”等提示遮挡终端/文件区域，并支持操作按钮与自动淡出。
- 修复侧边栏切换到监视/文件管理标签时的闪烁：切换层保留旧子页状态，并在首帧构建前同步读取监视与文件数据，避免淡出时重置为占位内容或首帧加载闪动。
- Web 服务端增强：支持 `--secure-cookie`/`RSTERM_WEB_SECURE_COOKIE`、静态资源流式发送与单段 Range/206/416、按数据域唤醒长轮询与并发等待限流，并新增 `docs/web-deployment.md` 部署指南（HTTPS 反向代理、systemd、容器）。
- Engine 与持久化加固：异步化重操作 FFI、恢复中毒锁、持久化读改写串行化与目录/密钥写操作移出全局状态锁；补齐 Engine/Web 黑盒集成测试与 `docs/testing.md` 测试规范。
- 补齐英文 `connection_mgmt` 文案并增加中英 locale key 一致性测试；新增 `docs/ui-guidelines.md` 界面组件与交互规范；版本号升级至 1.3.0。
- 开源就绪与社区文档：重写中英文 README（平台矩阵、下载入口、截图、文档分层），新增 `CONTRIBUTING.md`、`SECURITY.md`、`CODE_OF_CONDUCT.md`、`SUPPORT.md`、`GOVERNANCE.md`、`PRIVACY.md`、Issue/PR 模板与 `CODEOWNERS`；新增英文用户手册、中文镜像及 `docs/release-process.md`、`THIRD_PARTY_NOTICES.md`。
- 更新检查改为首次启动询问的显式 opt-in（默认关闭，不启用时启动不请求 GitHub）；设置/关于页/隐私文档同步说明，旧配置中已开启的选择保持兼容。
- 关于页重构：展示版本/平台、更新检查状态与隐私说明、GitHub/Release/用户手册/隐私/支持/安全/开源许可证入口；新增复制与导出诊断信息（自动脱敏常见密码/令牌，可附加最近日志摘录）及日志路径/数据库加密状态；补充对应测试。
- Android 权限管理页补充每项权限未授权影响与整体隐私说明；Android release 构建改为 fail-closed 签名（移除仓库内公开 keystore，改用 CI Secrets 或未跟踪本地 `signing.properties`），开发/PR CI 改为明确命名的 debug APK；更新发布流程与安全检查脚本。
- 供应链与打包：新增 Dependabot（Cargo/pub/Actions）更新配置；AppImage 打包工具固定 `appimagetool 1.9.1` 并校验 SHA256；GPG 未配置时发布流程显式告警而非静默跳过；第三方许可证/字体/7zSFX/btleplug 声明与许可文本随 Linux/Windows/Web 发行包分发并纳入 CI 校验；Rust 开发/CI 使用滚动最新 stable 工具链。

## 1.2.8

- 侧边监视栏新增网络负载显示（下载/上传实时速率与双曲线趋势），终端底部监视栏同步显示网络速率；CPU、内存与网络按每秒刷新，紧凑化监视卡片与磁盘行布局。
- 磁盘列表改为在磁盘区域内扁平展示，不再为每个分区嵌套独立卡片，磁盘数量在标题右侧靠边显示；磁盘采集改为每 60 秒刷新一次并提高显示上限，适配侧边栏与底部监视栏滚动；修复 SSH 代理仍强制仅采集根挂载点的问题。
- 大文件高亮任务队列改为每页单槽位合并最新任务，快速翻页或连续编辑不再堆积已取消的整页文本任务；达到 span 上限时通过 `truncated` 字段明确上报，编辑器状态栏显示高亮截断提示。
- 新增“启动时检查更新”偏好开关（默认开启，可在设置中关闭），关闭后启动不访问 GitHub，关于页仍可手动检查。
- 加固 `known_hosts` 写入：`.ssh` 目录与文件使用 0700/0600 权限，记录主机密钥时持有文件锁并追加同步，避免并发写入交错。
- Web 服务端启用 HTTP/1.1 keep-alive 与 `webPoll` 长轮询：浏览器复用持久连接，存在变更或 25 秒超时才返回，空闲轮询由每 16ms 请求降为按需唤醒；保留增量游标语义与连接复用/长轮询测试。
- SFTP 传输支持断点续传与并行队列：上传/下载通过 `.rsterm-part` 临时文件和偏移续写恢复，重试沿用已解析目标路径；多文件与目录子项最多 4 路并发，SFTP 工作线程并发调度请求，进度按并发文件 token 独立统计。
- SSH 支持真实 ProxyJump 多级跳板连接（终端、侧边文件面板与 SFTP 均生效），连接编辑器新增 ProxyJump 与本地/远程/SOCKS5 端口转发（`-L/-R/-D`）配置；连接表升级到 schema v7 持久化这些字段，`~/.ssh/config` 导入保留 ProxyJump。
- 修复 SSH 活动会话标题仍显示 `user@host`：远端 shell 的 OSC 标题主机名通常与连接配置的主机名/别名不同，现统一识别 `user@host[:path]` 形式的主机标题并优先显示连接名称。

## 1.2.7

- 修复终端滚轮滚动：全屏 TUI 鼠标滚轮按指针单元格发送 SGR 滚轮事件，备用屏幕上下方向修正，确保 `opencode` 等分栏界面滚轮作用于正确窗格。
- 大文件编辑器改为彻底虚拟化大文件视图：页面超过 64 KiB 时无论是否开启自动换行都仅挂载可视窗口附近的行，换行模式按折行高度对齐行号，编辑、滚动、搜索定位、全选/复制/剪切、IME 与保存均作用于完整页内容，避免整页 `TextField` 布局与高亮开销；隔离内部输入框的滚动通知，修复慢速拖动滚动条时滑块长度跳变导致定位不精准的问题；跳过非末页末尾因换行产生的空行编号，修复跨页边界行号重复（第一页末尾与第二页首行同为 6741）。
- 修复 200 MiB 大日志高亮只显示前 426 行与行号止于第一页的问题：解除 8000 个渲染 span 截断，Rust 统一提供各页换行计数，翻页行号与总行数全局连续显示。
- 新增独立可扩展的 `rsterm-highlight` Rust crate：语法高亮由共享后台工作线程池（使用全部可用 CPU 线程）异步分词并按批增量发布 UTF-16 token，前端只按可见范围显示；只启动并保留当前页高亮缓存以控制大文件内存占用，滚动时已高亮内容不会被清空，局部编辑仅替换受影响范围，后续可扩展更多语言/LSP 提供者；同类耗时处理继续下沉到 Rust 后端。
- 修复 Windows/Linux 输入法体验：预输入文本浮层与 IME 候选窗优先跟踪终端光标，光标不可定位时回退到终端中央；同步发送可编辑区域尺寸/变换矩阵，并在预输入开始时强制刷新组合矩形，避免 GTK/Windows 输入法窗口停留在左上角；预输入浮层布局按光标所在位置排列：光标靠上时从上到下为光标、预输入浮层、IME 候选窗；光标靠下时从上到下为预输入浮层、IME 候选窗、光标，IME 候选窗按浮层下沿定位并仅预留较小间隔，左右方向按边缘自动避让，避免终端顶部/底部互相遮挡。
- 新增 GitHub 最新稳定版更新检查：启动后非侵入式提示，关于页支持手动检查并打开发布页，不自动下载或安装。
- 优化会话标题：空闲时优先显示保存的连接名称/主机名而非通用 `user@host`，运行命令或终端标题仍保持更高优先级；文件管理器会话第一行固定显示会话名称（本地名称跟随界面语言显示“文件管理器”/`File Manager`），工作路径只显示在副标题。
- 任务切换器打开时自动将当前会话卡片居中显示；新增多任务切换器快捷键（默认 `Ctrl+Shift+P`），支持在设置中修改或清空。
- 修复 Windows cmd/PowerShell 标签补全显示错位：本地 Windows 终端关闭 zsh 专用行编辑兼容逻辑，恢复标准 CR/LF 与回车覆盖语义。

- 重构监视页与磁盘采集：移除与历史曲线重复的实时 CPU/内存摘要卡片，仅保留最近 1 分钟历史曲线（后端按 60 秒时间窗裁剪采样）；本地与 SSH 状态代理不再使用挂载点白名单，按真实块设备/文件系统识别 LVM、LUKS、分区与网络卷并提高展示上限，重整磁盘项样式。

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
