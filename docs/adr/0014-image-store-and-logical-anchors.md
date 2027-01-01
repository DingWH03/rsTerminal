# ADR-0014: 内容寻址图像存储、逻辑行锚点与帧引用

- 状态：Accepted
- 日期：2027-01-01
- 相关代码：`crates/rsterm-terminal/src/screen/graphics.rs`、`crates/rsterm-terminal/src/screen.rs`、`crates/rsterm-terminal/src/frame.rs`、`flutter/rust/src/api/types.rs`、`flutter/rust/src/api/engine/terminal.rs`、`crates/rsterm-server/src/{rpc,wire}.rs`、`flutter/lib/src/features/terminal/terminal_surface_runtime.dart`

## 背景

1.3.10 的图像放置只挂在当前可见屏幕行上：图像一旦滚出屏幕即被丢弃，无法随历史查看；`ScreenImage` 和 `FrameImage` 每帧克隆 PNG 字节，Web 紧凑帧每帧重复 Base64，Flutter 以放置 id 缓存解码图，同一内容重复放置会重复解码。内存上限按每个放置的 PNG 长度简单求和，且没有统一的内容去重。

## 决策

把“图像内容”“放置”和“帧引用”拆开：

- **内容寻址存储**：`Screen` 持有有界的 `ImageStore`，以 PNG 内容哈希去重，分配稳定的内容 id（`image_id`），仅保存一份 `Arc<[u8]>`。总唯一字节、单图字节、单图尺寸与放置数量都有上限；Engine 为全部终端会话/端口共享一个全局 `ImageBudget`（默认 8 MiB），屏幕以 lease 记账并在迁移/淘汰/释放时更新，超限时按最近使用（LRU，帧投影/取图触摸更新时间戳）淘汰本屏放置或协议暂存图像并回收无引用 blob（GC）。
- **放置模型**：`ImagePlacement { id, image_id, kitty_id, cols, rows, anchor }`；锚点分两类：
  - `Screen { row, col }`：当前活动屏幕（含备用屏幕）；
  - `Scrollback { line_id, logical_cell }`：已滚入主屏滚动缓冲的逻辑行。位置由逻辑单元格推导视觉行与列，因此列宽变化/reflow 后仍能跟随文本。
- **生命周期**：
  - 主屏滚动区上滚时，被滚出的行对应的图像锚点转换为该逻辑行的 `Scrollback` 锚点；滚动区下滚、IL/DL、resize/clamp、清屏和备用屏幕切换按区域移动/裁剪/丢弃放置；
  - 主屏 reflow 时把屏幕放置临时映射到逻辑行/逻辑单元格，再按新布局还原为屏幕或滚动缓冲锚点；
  - 滚动缓冲行被淘汰或 `CSI 3 J` 清空历史时删除对应放置；备用屏幕有独立放置并在退出时丢弃备用屏图像、恢复主屏放置；
  - 擦除主屏（`ED 2`）清除主屏可见区域放置但保留滚动缓冲图像；`ED 3` 同时清除历史放置；部分 ED/EL 擦除按矩形相交移除被覆盖的放置（包括多行图像）；
  - 多行图像在视口中只部分可见（上边缘滚出视口）时保留负的视口相对行并裁剪绘制，而不是整体消失。
- **帧只传引用**：`FrameImage`/`TerminalImageData` 携带放置 id、内容 id、视口相对行（可为负数表示裁剪）列与尺寸，不再携带 PNG 字节；Web 紧凑帧同样只传引用。新增按会话读取图像内容的异步 API（原生 FRB 异步 offload、Web RPC 兼容入口以及带认证/ETag/`Cache-Control: immutable` 的 `GET /api/terminal-image` 二进制接口），Flutter 按内容 id 缓存一份 `ui.Image`，无引用/会话切换/在途取消时释放预算与纹理。
- **解码像素预算**：Flutter 使用全局 `TerminalImagePixelBudget`（默认 64M 像素）跟踪当前保留的解码像素；解码前按 PNG 尺寸与目标宽度估算并按需缩小目标宽度，实际尺寸变化时调整预算，超限/取消时回滚。
- 本轮仍不做内存压缩/磁盘缓存；图像内容仍只在内存存储，冷热分层/压缩/磁盘溢写留到下一轮。

## 后果

### 正面

- 图像随滚动缓冲保留与 reflow 重定位，复制/滚动历史不再丢失图像；帧大小不再随图像字节数重复膨胀，Web 轮询只传短引用。
- 相同 PNG 只存一份、Flutter 只解码一次；放置/内容数量与字节有明确上限和回收路径。
- 内容 id 稳定、放置位置独立，Flutter 绘制层无需理解锚点类型。

### 代价/风险

- Flutter 首次看到新图像时需额外一次异步取图，极端情况下取图失败/图像已被淘汰需等待下一帧重试；绘制前短暂空白。
- 滚动缓冲中的图像只能通过当前屏幕逻辑行追踪；若历史行被淘汰，图像也随之回收（符合有界语义）。
- 每帧需要解析可见滚动缓冲放置并计算视觉位置；仅在有图像时产生额外工作。
- API/DTO 变更需要同时更新 FRB、Web codec、Web 服务端 RPC 与 Flutter 测试。

### 缓解

- 取图失败静默跳过并在下一帧重试；会话切换/关闭清理缓存与在途请求。
- Flutter 解码按实际显示宽度限制目标尺寸，降低解码像素内存。
- 增加滚动/切屏/reflow/淘汰/去重/异步取图/Web 编码回归测试。

## 备选方案

| 方案 | 放弃原因 |
|------|----------|
| 继续在帧中携带 PNG，只把锚点挂到逻辑行 | 帧带宽/克隆成本与 Web 重复 Base64 未解决，重复内容仍重复传输 |
| 把图像全部放入磁盘缓存 | 热路径延迟与隐私/清理问题，且本轮明确不做磁盘缓存 |
| 只保留屏幕内图像 | 无法满足滚动缓冲生命周期目标 |

## 验证

- 自动测试：Sixel/Kitty/iTerm2 去重与上限、LRU 淘汰、跨屏幕共享字节预算、滚动保留与回看、reflow 位置、备用屏隔离、ED/IL/DL 与矩形重叠擦除、部分可见多行裁剪、异步取图与 Engine 集成、Web 二进制图片接口（ETag/304/HEAD/HEAD、认证与缓存头）、Flutter 解码像素预算/缓存释放与渲染。
- 手工/跨平台待验证项：真实桌面/Web/移动端大图与滚动性能、GPU 纹理内存峰值；需在后续内存治理轮次继续测量。
