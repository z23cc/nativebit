# NativeBit Phase 2 · 工作台输入、虚拟列表与消息流

第一批以 Phase 1 的 `9204598` 为基础，依次完成 P2.1 `df7077e`、P2.2 `070bb45`、P2.3 `98506fe` 和 P2.4 `5711a01`。[当时的 CI](https://github.com/z23cc/nativebit/actions/runs/48482321555) 通过，macOS 本机验证了中文组字滚动、十万行列表、并发消息流和融合标题栏拖动。下文保留 Apple M5 Max、macOS 27.0.1 的 H1–H4 实验和第一批实现范围。

现行实现可从[虚拟列表](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/element/virtual_list.mbt)和 [StreamGate](../packages/nativebit/engine/stream_gate.mbt) 阅读。后台读文件和 HTTP 请求可用 [`TaskSlot`](phase7.md#生命周期) 管理当前句柄，回到应用时仍要检查任务编号。窗口投递顺序见[桌面消息源](phase6.md#桌面消息源)和 [Web 消息顺序](phase6.md#61-工具和宿主消息)。组件与动画在[第二批](phase2-batch2-spec.md)展开。

> **范围对齐（已同步修订 `docs/architecture.md` §7）**：
> 1. **Phase 2 第一批（P2.1–P2.4）仅交付产品证明纵切**：可滚动不断连中文 IME 文本框 + 10 万行固定行高 `VirtualList` + 后台流过期世代丢弃 + `--script` 确定性回放 + 融合标题栏/光标底座。弹簧动画、Overlay 栈、`focus_scope`/`keymap`、图标图集、`--agent-stdio` 与 UI Inspector 均严格归入 **Phase 2 第二批（P2.5+）**，纵切全部门禁过关前禁止插入。
> 2. **死守 Phase 1 RC 三原则（R1/R2/R3）与 NBFP v1 冻结**：`engine` 包零 `Msg` 泛型、零闭包/trait object 字段、交叉引用仅用整数 ID；NBFP v1 帧包主版本维持 `1`（光标、选区底色与组合下划线由 `Scene` 纯数据 `TextOverlay` 在现有 `NbQuad` + `DrawShape` 中按层序编码，零协议升级）。
> 3. **双 Job 三平台 CI 不退化**：纯 MoonBit 新增逻辑（`TextEditState`、虚拟列表桶计算、`StreamGate`、`--script` 编解码与回放）全部在 `ubuntu`/`macos`/`windows` 四后端（`wasm`/`wasm-gc`/`js`/`native`）零警告通过。

---

## 1. H1–H4 真机实证与红队定稿的 macOS 宿主硬约束

以下约束基于本机 macOS 27.0.1 真机探针（`phase2-appkit-experiments.md`）与 SDK 头文件核实，并针对设计评审指出的并发/连打/Retry 失步风险做了源头闭合：

### 1.1 H1：`NSTextInputClient` 同步文档镜像、双通道同步与单次 `Key` 打包
1. **宿主同步文档镜像 + 会话/序号围栏（根除连打、同次查询与 `Retry` 失步）**：
   - 每个 `NbWindowContext` 维护独立的 IME 会话状态：`imeActive`、`imeSessionId`（每次聚焦切换/失焦递增）、`hostEditSeq`（每次本地编辑回调递增）、一份当前焦点编辑器的 **UTF-16 文档镜像**、绝对 `selectedRange`（`{loc, len}`）、绝对 `markedRange`（无组合时恒为 `{NSNotFound, 0}`）及上一次 `Accepted` 发布的 `caretRectPt`。
   - 当 `insertText:replacementRange:`、`setMarkedText:selectedRange:replacementRange:` 或 `unmarkText` 触发时，宿主在返回前**立即按与核心完全相同的替换规则同步更新本地 UTF-16 镜像、`selectedRange` 与 `markedRange`**，并递增 `hostEditSeq`，确保同一 `interpretKeyEvents:` 内 TSM 的同步查询（`selectedRange` / `markedRange` / `attributedSubstringForProposedRange:`）以及一次 `poll_events` 连续多键输入始终读取一致状态。
   - **双通道下行同步（解耦模型与几何，消除 `Retry` 阻塞）**：
     - **模型通道 `nb_host_window_sync_ime_model`**（每帧 `apply + reconcile` 后**立即调用，不等待 `SubmitResult::Accepted`**）：下发 `(ime_active, ime_session_id, confirmed_edit_seq, text_utf16, sel_start, sel_len, marked_start, marked_len)`。若宿主发现 `confirmed_edit_seq < hostEditSeq`（尚有未确认的新按键在途），**拒绝用旧快照覆盖本地镜像**；仅当 `ime_session_id` 变更（切焦/卸载）或 `confirmed_edit_seq >= hostEditSeq` 时以核心权威状态校正镜像。
     - **几何通道 `nb_host_window_sync_ime_geometry`**（**仅在 `SubmitResult::Accepted` 后调用**）：下发 `(ime_session_id, caret_utf16, caret_x_pt, caret_y_pt, caret_w_pt, caret_h_pt, invalidate_coords)`。仅当 `ime_session_id` 匹配当前活跃会话时原子更新 `caretRectPt` 与 `caretUtf16`（`caret_utf16 < 0` 或文档缩短越界时显式置 unavailable）；若 `invalidate_coords != 0`（滚动/缩放/光标移动），调用 `[[view inputContext] invalidateCharacterCoordinates]`（macOS 14+ 滚动起止配合 `textInputClientWillStartScrollingOrZooming` / `DidEndScrollingOrZooming`），驱动系统候选窗实时跟随且**绝不断开中文组合态**。
2. **协议必选查询实现规则**：
   - `validAttributesForMarkedText` 返回 `@[NSMarkedClauseSegmentAttributeName, NSUnderlineStyleAttributeName]`；宿主解析 `NSAttributedString` 时按有效属性区间交集提取相对组合串的 `MarkedClause { start, len, style }`，冻结 `style` 枚举：**`0 = Unselected`（细下划线/默认）、`1 = Selected`（粗下划线/当前选词节）**；普通 `NSString` 生成单条默认 `style = 0`。
   - `attributedSubstringForProposedRange:actualRange:` 读取本地 UTF-16 镜像与请求区间的交集并写入真实绝对 `actualRange`（超出范围返 `nil` 并置 `actualRange = {NSNotFound, 0}`）。
   - `firstRectForCharacterRange:actualRange:` 将最新 `Accepted` 的 `caretRectPt` 经 `[view convertRect:r toView:nil]` → `[window convertRectToScreen:]` 转为屏幕左下角坐标并写入 `actualRange`。
   - `characterIndexForPoint:` 在 Batch 1 明确返回 `NSNotFound`（不返回误导性 `0`；Phase 2 后续如启用日文点选再转换再接入可见行反向命中）。
3. **单次 `keyDown:` 批量收集与防撞码规则**：
   - 仅当 `imeActive == YES` 或 `[self hasMarkedText] == YES` 时在 `keyDown:` 内调 `[self interpretKeyEvents:@[event]]`；否则直接编码 `interp_count = 0`。
   - `capturingKey == YES` 时，回调仅追加到当次 `capturedInterps`（严禁同步重入 MoonBit），退出后一次性编码为单一 `kind = 3 Key` 入环。
   - **单条过滤 `noop:`**：仅丢弃 `doCommandBySelector:@selector(noop:)` 这一条（绝不连带丢弃同次 `keyDown:` 内的 `insertText` 等其他回调）；未知 selector 同样单条丢弃，使未绑定 `Cmd+*` 保留原始 `chord` 落到快捷键表。
   - **消除 `keycode = 0` 与 ANSI `'A'`（`kVK_ANSI_A = 0x00`）撞码**：在 `capturingKey == NO` 期间收到外部 IME 回调（如鼠标点击中文候选窗选词），打包为 `kind = 3 Key` 时固定写入 **`keycode = 0xFFFFFFFFU`**，并置 `Key.flags` 的 **`bit1 = 1`（`KEY_FLAG_SYNTHETIC_IME_ONLY`）**，严禁伪造 `keycode = 0`！且 `events.mbt` 解码器保持对 `Selector(u32)` 的裸透传（不加穷尽枚举报错），同时规定 C 端每条 `KeyInterp` 子记录的 `sub_len` 必须紧贴载荷 + 4B 对齐，零尾部空隙。
   - **超长 `u16` 载荷无损传输与会话归属**：事件环单条记录与 `KeyInterp` 子记录均为 `u16 byte_len`（上限 `65,532 B`）。`kind = 3 Key` 固定载荷在 Phase 2 扩展为 24 字节（尾部携带 `ime_session_id : u32` 与 `ime_edit_seq : u64`）；若单次 `InsertText` 或 `SetMarkedText`（含任意数量 `MarkedClause`）超过内联预算，**禁止截断或拆包**——宿主将其完整存入一次性 `NbImeSpillPayload` 并在环内写入 12 字节 `KeyInterp tag = 4`（`SpillRef(u64)`），由 `AppContext::poll_events` 经 `nb_host_ime_spill_info/take` 原子无损还原；切会话时宿主同步清理环内未排空的旧会话 IME 记录及关联 Spill。`Cmd+V` 大文本粘贴则仍直接走剪贴板 FFI。
4. **组合态内 `mouseDown:`、`discardMarkedText` 与失焦规则**：
   - 组合态活跃（`[self hasMarkedText] == YES`）时，`NbMetalView.mouseDown:` 先调用 `[[self inputContext] handleEvent:event]` 让系统输入法有机会在点击正文/切换焦点前提交或结束候选会话；
   - 失焦/切焦约定采用 **macOS 惯例（提交当前组合串）**；控件卸载或显式放弃组合时，宿主先置重入守卫 `discardingMarkedText = YES`，调用 `[[self inputContext] discardMarkedText]` 并**同步清空本地 `markedRange = {NSNotFound, 0}`**（已由实测与 SDK `NSTextInputContext.h:57-59` 证实客户端必须自清）。
   - **组合态 `Selector` 冻结码表**（兼容 Phase 1 `1..12`，增量扩展 `13..23`；**不设 `SelectAll`**，`Cmd+A` 统一走快捷键避免双派发）：
     - `1..4`: `MoveLeft/Right/Up/Down`
     - `5..6`: `DeleteBackward/Forward`
     - `7..10`: `InsertNewline/Tab/Backtab/CancelOperation`
     - `11..12`: `MoveToBeginningOfLine`（折叠 `moveToLeftEndOfLine:`/`moveToBeginningOfParagraph:`）/ `MoveToEndOfLine`（折叠 `moveToRightEndOfLine:`/`moveToEndOfParagraph:`；Batch 1 单/多行文本框有意按行/段首尾折叠）
     - `13..16`: `MoveLeft/Right/Up/DownAndModifySelection`
     - `17..18`: `DeleteWordBackward/Forward`
     - `19`: `DeleteToBeginningOfLine`
     - `20..21`: `MoveWordLeft/Right`
     - `22..23`: `MoveToBeginningOfLineAndModifySelection` / `MoveToEndOfLineAndModifySelection`

### 1.2 H2：`performKeyEquivalent:` 与 `NSMenu` 分工
- `NbMetalView.performKeyEquivalent:` 默认返回 `NO`（调 `super`）。系统 `NSMenu` 优先接管已注册的 App/Window 菜单项（如 `Quit`/`Close`/`Hide`/`Minimize`）；未注册组合键（`Cmd+K`/`Cmd+A`/`Cmd+C/X/V`/`Cmd+Left`）自然落入 `View.keyDown:`。
- 若启用 `NSMenu` 绑定 `Cmd+Q`，统一由菜单动作发 `CloseRequested` 并移除 `nb_window_macos.m:440-449` 的重复 `Cmd+Q` fallback，确保单路径退出。

### 1.3 H3：`NSTrackingArea`、`cursorUpdate:` 与 `resignKey` 清理
- `NbMetalView` 维护单一 `NSTrackingArea`（`NSTrackingActiveInKeyWindow | NSTrackingCursorUpdate | NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingInVisibleRect`）、每窗 `desiredCursor` 与 `pointerInside` 布尔位。
- 覆写 `cursorUpdate:` 仅执行 `[self.desiredCursor set]`（**禁调 `super`**）；`mouseEntered:`/`mouseExited:` 维护 `pointerInside`。
- `nb_host_window_set_cursor(win, kind)` 更新 `desiredCursor`，**仅当该窗为 keyWindow 且 `pointerInside == YES` 时立即调用 `[desiredCursor set]`**（避免后台窗覆盖前台窗光标）。
- **`windowDidResignKey:` 禁止因 `activePointerSeqs.count == 0` 提前返回**（修复 `nb_window_macos.m:643` 既有早退）：失焦时始终先取消活跃指针序列，再重置 `pointerInside = NO`；注意区分系统 IME 候选面板短暂浮出（窗口仍保持 key，不触发 `resignKey`）与真正的窗口失焦。

### 1.4 H4：融合标题栏安全区、指标代次 `drag_rects` 与防捕获冲突
- 动态查询 `nb_host_window_get_titlebar_insets`（读取 `contentLayoutRect` 与三枚红绿灯联合边界，macOS 27.0.1 实测 `titlebar_h_pt = 32.0`，严禁硬编码 `28.0`）。
- `NbWindowContext` 维护严格递增的 `metricsGen : uint32_t`（每次 `setFrameSize:` / `viewDidChangeBackingProperties` 递增）；`nb_host_window_set_drag_rects(win, metrics_gen, rects, count)` 仅接受与当前 `metricsGen` 一致的拖窗区，尺寸变化后旧 `drag_rects` 自动失效直至下一帧 `Accepted` 重新发布。
- `NbMetalView.mouseDownCanMoveWindow` 恒返 `NO`；`mouseDown:` 仅在满足 **左键（`buttonNumber == 0`）+ `activePointerSeqs.count == 0`（无在途捕获）+ 命中有效 `metricsGen` 的 `drag_rects` + 非系统四边 resize 区/红绿灯** 时：
  - `clickCount == 1`：直接调 `[self.window performWindowDragWithEvent:event]`，**不向核心发送 `PointerDown`/`PointerUp`**；
  - `clickCount == 2`：按 `NSUserDefaults` 的 `AppleActionOnDoubleClick` 执行 `performZoom:` / `performMiniaturize:` / 无操作，同样不入核心；
  - `acceptsFirstMouse:` 仅在落入有效 `drag_rects` 时返回 `YES`，其余区域返回 `NO`。
- 创建 `NSWindow` 时强制 `win.releasedWhenClosed = NO`（ARC 关窗防野指针崩溃）。

---

## 2. 纵切支柱一：纯 MoonBit `TextEditState`、无升级渲染层序与可滚动 IME

### 2.1 有向选区 `TextEditState` 与多键安全归约（纯 MoonBit `packages/nativebit/engine/text_edit.mbt`）
```moonbit
#derive(Eq, Debug)
pub(all) enum CaretAffinity {
  Downstream // 软换行边界归属下一行行首
  Upstream   // 软换行边界归属上一行行尾
}

#derive(Eq, Debug)
pub(all) struct TextEditState {
  text : String                    // 完整 UTF-16 文档内容（含未提交组合串）
  anchor : Int32                   // 选区锚点 UTF-16 偏移（0..text.length()）
  focus : Int32                    // 光标/活动端 UTF-16 偏移（选区区间为 [min, max]）
  goal_x_pt : Float                // Up/Down 纵向移动记忆列坐标（-1.0 = 未设）
  affinity : CaretAffinity         // 软换行双归属亲和方向
  marked_start : Int32             // -1 = 无组合态；>= 0 = 组合串绝对起点
  marked_len : Int32               // 0 = 无组合态；> 0 = 组合串 UTF-16 长度
  marked_clauses : Array[MarkedClause] // 相对组合串的分节与下划线样式（0=未选, 1=已选）
}
```

#### 核心编辑不变量与确定性规则
1. **UTF-16 代理对不可劈开**：所有偏移钳位至 `[0, len]`；若外部传入的 `repl_start`/`repl_end` 落在高+低代理对中间，向外扩展至完整代理对边界；光标步进与删除跳过完整代理对。
2. **明确 `repl_start`、`SetMarkedText("")` 与 `UnmarkText` 语义**：
   - `repl_start < 0`（`-1 = NSNotFound`）回退至当前 `marked` 区间（若有），否则当前选区 `[min(anchor, focus), max(anchor, focus)]`；
   - `SetMarkedText(repl_start, repl_len, rel_sel_start, rel_sel_len, str, clauses)`：`rel_sel` 为相对新组合串的偏移；若 `str == ""`，删除被替换区间、清空 `marked_start = -1, marked_len = 0, marked_clauses = []`，令 `anchor = focus = 替换起点`；否则写入新组合串、更新 `marked_clauses` 并按 `rel_sel` 设定 `anchor/focus`；
   - `InsertText(repl_start, repl_len, str)`：替换目标区间、清空 `marked_*`，令 `anchor = focus = 插入末尾`；
   - `UnmarkText`：保留文本、清空 `marked_*`，令 `anchor = focus = 原 marked 末尾`。
   - 提供 `TextEditState::committed_text(self) -> String` 方便业务层读取不含未确认组合串的已提交文本。
3. **同帧多键不丢字**：`Runtime` 不基于冻结的 `view` 快照平行计算多条 `Key`——所有键盘/IME 输入统一降维为顺序 `EditOp` 流（或由 `Runtime` 在帧内工作副本上顺序链式归约），每条 `Key` 按到达顺序叠加到最新 `TextEditState`，同帧输入 `"ab"` 必得 `"ab"`。
4. **唯一按键仲裁链（每级 consumed 即停，根除双派发）**：
   1. **焦点 `TextInput`（`Scene.focused` 带 `ctrl_text_input`）**：
      - 若 `!interps.is_empty()`：逐条执行 `interps`；其中 `Selector(code)` 仅在**当前步** `!state.has_marked()` 时执行；当 `code` 为 `InsertTab(8)` / `InsertBacktab(9)` 且 `!state.has_marked()` 且控件未启用多行插制表符时，返回**未消费**以交由第 3 级焦点遍历；
      - 组合态活跃期间（`composing_before || state.has_marked()`），`Escape` 与 `Return` 均由 IME/文本框独占消费，绝不流向 App 快捷键；
      - 凡带 `KEY_FLAG_SYNTHETIC_IME_ONLY`（`keycode == 0xFFFFFFFFU`）的纯 IME 记录仅作用于当前 `TextInput`，永不进入快捷键表或焦点遍历。
   2. **App 快捷键表**（仅当 `!composing_before && !state.has_marked()`）：统一处理 `Cmd+A`（全选）、`Cmd+C/X/V`（通过宿主剪贴板 FFI 读写，大文本粘贴生成 `EditOp::Paste(String)` 不经 64KB 事件环）及其他应用快捷键。
   3. **`Tab` / `Shift+Tab` 焦点遍历**（仅当 `!composing_before && !state.has_marked()`）。

### 2.2 `TextLayoutPort` 双向光标/命中扩展（显式 `Option`，绝不用 `0.0` 充当错误）
```moonbit
// 在 TextLayoutPort 中增量补充（均采用段落绝对 UTF-16 偏移与逻辑 pt）：
// 失效 shape_id、font_epoch 不符、越界 line_idx 或 NULL CTLine 一律返回 None！
fn caret_x_for_utf16(Self, shape_id : UInt32, line_idx : Int32, abs_utf16 : Int32) -> Float?
fn utf16_for_x(Self, shape_id : UInt32, line_idx : Int32, x_pt : Float) -> Int32?
```
- CoreText 分别调用 `CTLineGetOffsetForStringIndex` 与 `CTLineGetStringIndexForPosition`（按 `para.lines[line_idx]` 校验绝对范围，空行或行尾 `\n` 返回 `Some(0.0)` / `Some(line_start)`，结果自动对齐代理对边界）；`DeterministicMetricsShaper` 按同等字宽累算并保持代理对完整。
- 点击文本框设置 `anchor = focus`，在 `ctrl_text_input` 节点上拖动 `PointerMove` 持续更新 `focus` 实现鼠标拖选；编辑后通过统一 `ScrollRequest`（见 §3.2）将光标滚入可见区，再计算扣除 `(scroll_x, scroll_y)` 后的 `caret_rect_pt` 经几何通道下发宿主。

### 2.3 零 NBFP 升级的上下层绘制顺序（`Scene` 纯数据 `TextOverlay`）
现有 `Scene::encode_node` 对 `Text` 叶节点画完背景 Quad 与 `DrawShape` 即返回且不支持绝对定位子节点。为在不升级 NBFP v1 且不引入 `Position::Absolute` 的前提下严格保证**选区在文字下、下划线与光标在文字上**，在 `Scene` 文本槽位上新增纯值稀疏表 `TextOverlay`（仅含纯标量 `Rect` 与 `Color`，零闭包、零泛型，100% 满足 R1/R2/R3，且不参与命中测试）：
- `Scene::encode_node` 对 `Text` 叶节点在同一裁剪栈内严格按以下 4 步发出普通 `NbQuad` 与 `DrawShape`：
  1. 节点自身背景/边框/阴影 `NbQuad`；
  2. `overlay.selection_rects`（半透明选区底色 `NbQuad`，**位于文字下方**）；
  3. `DrawShape`（段落文字字形）；
  4. `overlay.marked_underlines`（按 `clause.style` 区分 1pt 细线 / 2pt 粗线 `NbQuad`）与 `overlay.caret_rect`（1.5pt 光标竖线 `NbQuad`，**位于文字上方**）。

### 2.4 新增宿主 C FFI 签名（`nb_host.h` 增量）
所有指针/数组参数在 MoonBit FFI 侧均用 `#borrow` 且主线程同步复制，入参长度与上界强校验、`NSNotFound` 显式转为 `-1`：

```c
// Model channel: called right after apply+reconcile (regardless of SubmitResult).
void nb_host_window_sync_ime_model(
    int64_t window_handle,
    int32_t ime_active,
    uint32_t ime_session_id,
    uint64_t confirmed_edit_seq,
    const uint16_t *text_utf16,
    int32_t text_u16_len,
    int32_t sel_start_u16,
    int32_t sel_len_u16,
    int32_t marked_start_u16, // -1 = none
    int32_t marked_len_u16);

// Geometry channel: called ONLY after SubmitResult::Accepted.
void nb_host_window_sync_ime_geometry(
    int64_t window_handle,
    uint32_t ime_session_id,
    int32_t caret_utf16,
    float caret_x_pt,
    float caret_y_pt,
    float caret_w_pt,
    float caret_h_pt,
    int32_t invalidate_coords);

void nb_host_window_discard_ime(int64_t window_handle, uint32_t ime_session_id);
int32_t nb_host_ime_spill_info(int64_t app_handle, uint64_t spill_id, int32_t *out_meta7);
int32_t nb_host_ime_spill_take(
    int64_t app_handle,
    uint64_t spill_id,
    uint16_t *out_utf16,
    int32_t utf16_cap,
    uint32_t *out_clauses3,
    int32_t clause_cap);
void nb_host_window_set_cursor(int64_t window_handle, int32_t cursor_kind);
uint32_t nb_host_window_metrics_gen(int64_t window_handle);
void nb_host_window_set_drag_rects(
    int64_t window_handle,
    uint32_t metrics_gen,
    const float *rects_xywh,
    int32_t rect_count);
int32_t nb_host_window_get_titlebar_insets(int64_t window_handle, float *out_2_floats);

// Caret / hit-test queries on CoreText shaped paragraph (returns 1 on success, 0 on stale/invalid).
int32_t nb_host_shape_caret_x(
    int64_t app_handle, uint32_t shape_id, int32_t line_idx, int32_t abs_utf16, float *out_x_pt);
int32_t nb_host_shape_utf16_for_x(
    int64_t app_handle, uint32_t shape_id, int32_t line_idx, float x_pt, int32_t *out_utf16);

// Clipboard UTF-16 read/write (bypasses 64KB event ring for large pastes).
int32_t nb_host_clipboard_set_utf16(const uint16_t *utf16, int32_t len);
int32_t nb_host_clipboard_get_utf16(uint16_t *out_utf16, int32_t cap_u16);
```

---

## 3. 纵切支柱二：10 万行固定行高 `VirtualList`（无垫片 `Double` 虚拟原点 + 电平收敛 + `ScrollRequest`）

### 3.1 消除 10 万行 `f32` 精度抖动（源头根治 `2e6–1e7 pt` 下 `Float` ULP 量化）
- **升级滚动偏移与绝对坐标累加为 `Double`**：
  - `Scene.scroll_x` / `Scene.scroll_y` 升级为 `Array[Double]`（53 位尾数精度，在 `10,000,000 pt` 处 ULP `= 1.86e-9 pt`，彻底消除底部 `+0.1 pt` 微滚被吞与 2x 屏 1px 抖动）；
  - **摒弃 `Float` 顶部垫片节点**，在 `Scene` 新增 5 个稀疏纯标量列（经 `FrameArena` 写入，并在 `alloc_slot` 与 `free_subtree` 双清零，零闭包、零 `Msg`，100% 满足 R1/R2/R3）：
    - `vl_row_h : Array[Double]`（`0.0` 表示非虚拟列表）
    - `vl_total_rows : Array[Int32]`
    - `vl_first_row : Array[Int32]`（当前挂载首行号）
    - `vl_bucket_h : Array[Double]`（`stride * row_h`）
    - `vl_rendered_bucket : Array[Int32]`（上次 reconcile 真实挂载的桶号）
  - **严格 VL 几何契约**：虚拟列表容器强制 `padding = 0`、`border_width = 0`、`direction = Column`、`justify = Start`、`gap = 0`、`overflow = Clip`、`max_sx = 0.0` 且须为确定高度（`measure` 忽略已挂载子节点，外框视觉间距/边框由父容器 `div` 提供）；所有挂载行强制等高 `h = min_h = max_h = row_h`、`margin = 0`、`flex_shrink = 0.0` 并从局部 `y = 0` 用紧凑 `Float` 布局（单节点行模型，确保夹具保留节点 `51 <= 80`）。
  - **收口两个唯一计算真源**：
    - `Scene::max_scroll_d(slot)`：当 `vl_row_h[slot] > 0.0` 时按纯 `Double` 返回 `(0.0, max(0.0, total_rows * row_h - rect.h))`（不经 `LayoutRect.content_h`），统一替换全部 5 处滚动钳位、`set_scroll_offset_d` 与快照 `scrollable` 判定；
    - `Scene::child_origin_d(slot, parent_x_d, parent_y_d)`：在扣除 `scroll_y` 前叠加 `first_row * row_h`，统一替换全部 6 处坐标累加（`encode_node`、`abs_rect`、`publish_node_snapshot`、`collect_focusable_slots` 等），确保绘制、命中与光标零偏离，明确支持最大虚拟高度 `<= 10_000_000 pt`。

### 3.2 电平触发窗口收敛、一次性 `ScrollRequest` 与单 Tab 键盘导航（严守 R1/R2/R3）
- **电平检测替代边沿队列 + 至多一次有界收敛（零空白帧、无 `while` 循环）**：
  - 不另设 `bucket_crossings` 边沿队列或 `last_dispatched_bucket` 屏蔽表；每帧在首次 `layout` 与全部 `pending_scroll_requests` 之后，按确定性 `StableId` 顺序检查所有 VL 容器：只要 `target_bucket = floor(scroll_y / bucket_h) != vl_rendered_bucket` **或**当前可见行区间未被 `[vl_first_row, vl_first_row + mounted_count)` 完全覆盖（同时兜住跨桶跳滚、`100k → 3` 缩表回钳与同桶视口变高 `600 → 1200` 露白），即通过 `ActionEntry.scroll_bucket : ((Int32) -> Msg)?` 合并派发一次桶更新，并执行**至多一次**有界 `reconcile_and_check_ime` + 幂等 `publish_ime_model_channel`/`sync_cursor` + `layout`（契约：`scroll_bucket` 回调只更新窗口/桶状态，禁止同步改 `total_rows`/尺寸或再次 `request_scroll`）。
  - 桶内滚动且可见区间已覆盖时，`view_runs` 与 `layout_runs` 增量恒为 `0`。
- **一次性程序化 `ScrollRequest`**：
  - `Runtime` 暴露一次性 `request_scroll(target_key : UInt64, x_pt : Double, y_pt : Double)`，统一在首次 `layout` 之后执行（确保可见同帧扩容后的最新 `total_rows` 与新挂载容器），按最新 `max_scroll_d` 精确钳位，并打断活跃惯性与待结算计时器（同时服务 **TextInput 光标自动滚入** 与 **VirtualList 键盘/程序化跳转**）。
- **虚拟列表单 Tab 焦点与 Level 2.5 键盘导航**：
  - 整个 `VirtualList` 作为单个 Tab 停靠点（行本身不可聚焦），活动行号（roving active row）由 App `State` 维护。
  - 在按键仲裁链 Level 2 与 Level 3 之间设 **Level 2.5**：仅当 `window_focused && !ime_owner.is_present() && focused == enabled VL && !synthetic_ime_only && !composing_before && modifiers == 0 && (phase is Down || Repeat)` 时处理 macOS 虚拟键码 `Up(126)` / `Down(125)`；维护按完整 `StableId` 索引的帧内工作表 `list_active_work`（`reconcile` 时清空，保证同帧 `Down+Down` 连续递增），通过 `on_active` 更新活动行并走 `request_scroll` 滚入视口（禁止在事件循环直写 `scroll_y`，以免被随后的惯性覆盖，也不触碰 `Scene::apply_key`）。

---

## 4. 纵切支柱三：双模式后台流闸门 `StreamGate`（`Replace` + `Append`）

针对 AI Token 增量流与 LSP/状态覆盖流的语义差异，在 `packages/nativebit/engine/stream_gate.mbt` 定义零泛型纯整数状态机 `StreamGate`（外层由 `element/Runtime` 托管泛型载荷并按帧归约，严守 R1/R2/R3）：
- 每条流由 `(stream_id : UInt32, epoch : UInt64, seq : UInt64)` 唯一标识，创建时绑定模式并实行**两阶段判定**：`post` 仅按已提交水位做 `O(1)` 预过滤并入缓冲（**不推进已提交水位**）；`cancel_stream(stream_id, epoch)` 推进 `cancel_through` 并立即清空待发缓冲中 `<= epoch` 的载荷；帧内 `drain` 按**升序 `stream_id` 确定性遍历**并重判当前门状态，确保 `post` 后、`drain` 前发生的取消或升代 100% 丢弃：
  - **`Replace`（覆盖流：LSP 诊断 / 语法高亮 / 状态指标）**：同一流仅保留字典序 `(epoch, seq)` 最大的一份载荷，每帧至多交付 1 条 `Msg`，其余旧 `seq` 与全部旧 `epoch`（即使其 `seq` 更大）直接 `O(1)` 丢弃并计入 `dropped_stale`。
  - **`Append`（追加流：AI Token / PTY / 日志）**：采用 `String` 载荷与每流严格**到达序 FIFO**（禁止按 `seq` 排序以免吞掉缺号或重插迟到块）；更高 `epoch` 重置 `next_append_seq = 0`、清空旧代次本帧累计并置 `reset = true`；活跃 `epoch` 内 `seq < next` 记重复/迟到丢弃、`seq == next` 接收、`seq > next` 置 `missing_before = true` 并计 `gap_count` 后接收（不补造正文），每帧合并为**单次 `AppendBatch { epoch, text, first_seq, last_seq, reset, missing_before } -> Msg`** 递交 `update`；`post_stream_append` 采用显式字节预算返回 `Bool` 背压（满则拒收由调用方下帧重试，严禁在 `post` 内偷调 `dispatch_msg`）。
- **用户优先调度与唤醒**：`Runtime::frame_with_host` 每帧先应用全部宿主用户输入事件（键鼠/滚动/IME/惯性），再按升序 `stream_id` 收口 `StreamGate`，最后进入 `reconcile_and_check_ime`；`Runtime::needs_tick()` 纳入待排空流状态，确保帧间到达的流立即唤醒主循环、drain 后即恢复零空闲。后台流只要不覆写带 `key` 的 `TextInput.value`，绝不打断活跃中文 IME。

---

## 5. 纵切支柱四：二进制事件环驱动的 `--script` 回放与可记录出站端口

- **单写者二进制事件环作为唯一回放边界**：在 `packages/nativebit/engine/events.mbt` 新增 `encode_event_ring` 作为 `decode_event_ring` 的唯一逆函数（严格校验 `u16` 单条字节预算，超限直接报错，零静默截断，满足 `decode(encode(e)) == sanitize(e)`）。`packages/nativebit/engine/script.mbt`（零 `Msg`、零闭包）仅做严格行级文本 DSL 解析（仅认 `\n`，拒裸 `\r`、未知指令、重复字段、尾随垃圾；先解析带引号字符串再按 `;;` 切分 `KeyInterp`，校验时间戳单调）并将每帧环内事件经 `encode_event_ring` 编为真实二进制事件环字节，原生支持：
  - 显式帧边界与逐帧 `SubmitResult` 注入：`frame <now_ns> accepted | retry | need_full <w_px> <h_px> <scale> | need_reshape`（回放器每帧严格调用**一次** `Runtime::frame_with_host`，不隐藏自动重试；若声明了 `retry`/`need_full`/`need_reshape` 但当帧未触发 `submit` 直接报错；`need_full` 同步执行 `apply_need_full_metrics`，`need_reshape` 同步触发 `DeterministicMetricsShaper::bump_font_epoch()`）；
  - 单条 `Key` 携带多条 `KeyInterp`（显式 `session=<u32>`、`seq=<u64>`、`repl_start=-1` / `clauses` / `composing_before` / `SYNTHETIC_IME_ONLY`）；
  - 位于该帧首条环内事件之前的环外步骤（严禁与环内事件交错）：每帧至多一条 `paste "..."`、`scroll_to <key_u64> <x_pt> <y_pt>`（精确 `Double`）以及 `stream_replace` / `stream_append` / `stream_cancel` 注入；
  - 固定走 `DeterministicMetricsShaper`（四后端确定性断言）或 macOS CoreText 离屏（`--snap` 视觉核验）。
- **可记录出站端口 `HostOutboundPort`**：将宿主出站调用（`sync_ime_model`、`sync_ime_geometry`、`discard_ime`、`set_cursor`、`set_drag_rects`）抽象为极窄 trait，无头测试与 `--script` 回放统一接入 `RecordingHostOutbound`，从而在四后端直接机械断言：**“组合态中途滚动期间 `discard_ime` 调用次数恒为 `0`、`Retry` 帧几何通道零发布、`Accepted` 后 `caret_y_pt` 随滚动更新且双跑 `dump_tree` 逐字节一致”**。

---

## 6. 实施批次拆解与分层硬退出门禁

每条门禁明确标定执行环境：`[core-check]`（三平台四后端 CI）、`[macos-host]`（macOS 无头 Metal/CoreText CI）、`[manual-foreground]`（本机前台真实窗口人工验收，不进无头 CI）。

| 批次 | 核心交付 | 关键改动文件 | 分层硬退出门禁 |
| :--- | :--- | :--- | :--- |
| **P2.1** | **macOS 宿主 IME 镜像 + 光标 + 融合标题栏底座**：`NbMetalView <NSTextInputClient>`（本地 UTF-16 镜像、`edit_seq` 围栏、过滤单条 `noop:`、`0xFFFFFFFF`+`SYNTHETIC_IME_ONLY`、Spill 无损防 `u16` 溢出、组合态 `mouseDown:` 先交 `handleEvent:`）、双通道 IME FFI、CoreText `caret_x`/`utf16_for_x`、`cursorUpdate:`、`metricsGen` 版 `drag_rects`、`resignKey` 完整清理、`releasedWhenClosed=NO`、剪贴板 FFI | `platform/macos/native/nb_host.h`、`nb_window_macos.m`、`nb_text_atlas.m`、`packages/nativebit/platform/macos/host.mbt`、`packages/nativebit/engine/events.mbt` | - `[macos-host]` `-fobjc-arc -Wall -Wextra -Werror -O2` 零警告；<br>- `[macos-host]` 合成多条 `KeyInterp`（含 `clauses`、`SYNTHETIC_IME_ONLY`、`1..23` selector）经 C 规范紧打包（零尾部空隙）→ `decode_event_ring` 解码后 `HostEvent` 全等；<br>- `[macos-host]` 模拟 `Retry` 期间连打 + 过期 `confirmed_edit_seq` 拒绝覆盖镜像测试通过；<br>- `[macos-host]` `nb_host_shape_caret_x` / `utf16_for_x` 对多行折行、空行、代理对与失效 `shape_id`（返回 `None`）通过；<br>- `[macos-host]` `MTL_DEBUG_LAYER=1` 既有 10/10 + 新增宿主测试全绿。 |
| **P2.2** | **纯 MoonBit `TextEditState` + `TextOverlay` 零升级渲染 + 可滚动 `TextInput` 闭环**：有向 `anchor`/`focus`、`goal_x_pt`、`affinity`、`marked_clauses`、同帧多键顺序归约、唯一按键仲裁链、鼠标点击与拖选、`Scene` `TextOverlay`（选区下/文字中/下划线与光标上）、`HostOutboundPort` 双通道同步、`Double` 权威滚动升级与 `ScrollRequest` 光标自动滚入 | `packages/nativebit/engine/text_edit.mbt`、`packages/nativebit/engine/text_port.mbt`、`packages/nativebit/engine/frame_arena.mbt`、`packages/nativebit/engine/encode.mbt`、`packages/nativebit/engine/runtime.mbt`、`element/element.mbt`、`element/runtime.mbt`、`packages/nativebit/platform/macos/host.mbt` | - `[core-check]` 四后端 debug/`--release` 全绿：代理对编辑、`SetMarkedText("")`/`UnmarkText`、同帧多键 `"ab"` 不丢字、`Shift+Left/Right` 反向扩缩选、组合态 `Esc/Return` 不泄漏、`Tab` 穿透规则、以及通过 `RecordingHostOutbound` 断言组合态滚动期间 `discard_ime == 0` 且 `caret_y_pt` 跟随更新；<br>- `[core-check]` `packages/nativebit/engine/pkg.generated.mbti` 零 `Msg` 泛型与零闭包字段（R1/R2/R3）；<br>- `[macos-host]` 离屏 Metal 渲染实测选区底色、下划线与光标竖线像素计数均大于预设阈值（`MTL_DEBUG_LAYER=1` 0 报错）。 |
| **P2.3** | **10 万行 `VirtualList`（无垫片 `Double` 虚拟原点 + 电平收敛）+ 双模式 `StreamGate` + 单写者 `--script` 回放引擎**：`Scene` 稀疏 `vl_*` 列、`max_scroll_d`/`child_origin_d` 统一真源、单次有界窗口收敛、Level 2.5 `Up/Down` 漫游导航、`StreamGate(Replace|Append)`、`encode_event_ring` 与 `--script` 解析/回放器 | `packages/nativebit/engine/frame_arena.mbt`、`packages/nativebit/engine/layout.mbt`、`packages/nativebit/engine/encode.mbt`、`packages/nativebit/engine/runtime.mbt`、`packages/nativebit/engine/events.mbt`、`packages/nativebit/engine/stream_gate.mbt`、`packages/nativebit/engine/script.mbt`、`element/virtual_list.mbt`、`element/runtime.mbt` | - `[core-check]` 固定夹具（`total_rows=100_000, row_h=20.0, viewport_h=600.0, overscan=8, stride=4`）首帧及滚至 `y=1_999_000.0` 处保留节点数 `<= 80` 且挂载行精确匹配可见窗 ± overscan，桶内滚动 `view_runs` 与 `layout_runs` 增量为 `0`，跨桶同帧零空白，底部 `1_999_000.1`（及 `10M` 档）`+0.1 pt` 微滚不丢精度，`100k→3` 缩表与 `3→100k + request_scroll` 同帧收敛；<br>- `[core-check]` `StreamGate` 10,000 条 `Replace` 丢弃 `9,999` 条且旧 `epoch` 高 `seq` 必丢，1,000 条 `Append` 拼接长度零丢字、重复/迟到丢弃、缺号显式 `missing_before`、且 `cancel(id, epoch)` 后 100% 丢弃；<br>- `[core-check]` 内置“组合态中途滚动 + 遇 `Retry` + 继续选词提交” `--script` 经 `encode_event_ring → decode_event_ring` 在四后端以 `DeterministicMetricsShaper` 跑两次 `dump_tree` 逐字节一致，且 `discard_ime_count == 0`、`Retry` 帧 `geom_syncs` 不增、下一 `Accepted` 帧 `caret_y` 更新。 |
| **P2.4** | **迷你工作台集成与纵切总验收**：构建 `apps/workbench`（融合标题栏 `drag_rects` + 补齐宿主 `metricsGen` 同尺寸 inset 通知 + 左侧 10 万行虚拟日志列表 + 右侧可滚动中文 IME 编辑器 + 模拟高频 `Append`/`Replace` 流开关 + `--script`/`--snap` CLI），三路多模型评审至全员 PASS + 三平台 CI 绿灯 | `platform/macos/native/nb_window_macos.m`、`apps/workbench/`、`.github/workflows/stable_check.yml`、`docs/architecture.md` | - `[core-check]` + `[macos-host]` 四路 GitHub Actions CI 全绿；<br>- `[manual-foreground]` 本机前台真实窗口人工验收：中文拼音输入法键入组合串 → 触控板滚动文本框 → 候选窗跟随且不断连 → 选词提交成功；10 万行列表滚至第 99,999 行；融合标题栏红绿灯/拖窗/双击与 `IBeam`/`PointingHand`/`Arrow` 光标稳定不闪烁；<br>- 多模型红队评审达到 0 P0 / 0 P1。 |

---

### Phase 2 第二批（P2.5–P2.11，v2 红队定稿详见 `docs/phase2-batch2-spec.md`）
- Wave 1（P2.5–P2.6）：`decode_packet`/`encode_decoded`、6 不变量 `audit()`、`NBFP → SVG`、`AgentCursor`/`eval_agent_line` 与 `<100KB wasm-gc` 预览器
- Wave 2（P2.7–P2.9）：`focus_scope`/`focus_group`/`keymap` 稀疏列、有序 Overlay 栈、Theme 热换/`PersistSlice` 与 `base/` 6 类薄受控原语
- Wave 3（P2.10–P2.11）：闭式解析弹簧、NBFP v1 协商扩展 `submit_ext`（opt-in 圆角裁剪 + R8 图标图集）与只读 UI Inspector（触控板橡皮筋与 ASCII 快路径列为按需门控项）
