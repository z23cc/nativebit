///|
let wb_vl_key : UInt64 = @element.hash_key_str("wb-virtual-list")

///|
let wb_drag_spacer_key : UInt64 = @element.hash_key_str("wb-drag-spacer")

///|
let wb_stream_replace_id : UInt32 = 10U

///|
let wb_stream_append_id : UInt32 = 5U

///|
let wb_row_h_pt : Double = 20.0

///|
enum WorkbenchMsg {
  SetWinMetrics(Int32, Int32, Float, Float, Float)
  SetViewportOnly(Int32, Int32, Float)
  SetVlBucket(Int32)
  SetVlActive(Int32)
  JumpToRow(Int32)
  EditSearch(@engine.TextEditState)
  SubmitSearch(String)
  EditEditor(@engine.TextEditState)
  ToggleTheme
  ToggleStreams
  RequestCancelStream
  RequestNewEpoch
  ReplaceDiag(String)
  AppendLog(@element.AppendBatch)
  Quit
}

///|
struct WorkbenchState {
  w_px : Int32
  h_px : Int32
  scale : Float
  titlebar_h : Float
  safe_left : Float
  unified_titlebar : Bool
  dark : Bool
  should_close : Bool
  total_rows : Int32
  vl_bucket : Int32
  active_row : Int32
  jump_req_gen : Int32
  jump_req_row : Int32
  search_input : @engine.TextEditState
  last_search : String
  editor_input : @engine.TextEditState
  streams_on : Bool
  replace_status : String
  replace_count : Int32
  append_log : String
  append_epoch : UInt64
  append_batches : Int32
  append_total_chars : Int32
  append_saw_gap : Bool
  cancel_req_gen : Int32
  new_epoch_req_gen : Int32
}

///|
fn WorkbenchState::initial(
  w_px~ : Int32 = 2160,
  h_px~ : Int32 = 1400,
  scale~ : Float = 2.0,
  titlebar_h~ : Float = 32.0,
  safe_left~ : Float = 78.0,
  unified_titlebar~ : Bool = true,
  total_rows~ : Int32 = 100_000,
) -> WorkbenchState {
  {
    w_px,
    h_px,
    scale: if scale > 0.0 {
      scale
    } else {
      1.0
    },
    titlebar_h,
    safe_left,
    unified_titlebar,
    dark: true,
    should_close: false,
    total_rows,
    vl_bucket: 0,
    active_row: 0,
    jump_req_gen: 0,
    jump_req_row: 0,
    search_input: @engine.TextEditState::new(text="搜索或输入命令 🚀"),
    last_search: "",
    editor_input: @engine.TextEditState::new(
      text="NativeBit Phase 2 迷你工作台 🚀\n支持不断连中文 IME 组合输入与触控板滚动\nLine 03: 10 万行 VirtualList + Double 虚拟原点\nLine 04: StreamGate Replace / Append 过期世代丢弃\nLine 05: 试试开启右上角「启动流」并在本框内打中文拼音\nLine 06: 候选窗应实时跟随光标且零断连\nLine 07: Cmd+A / Cmd+C / Cmd+X / Cmd+V 剪贴板联调\nLine 08: 拖动窗口顶部融合标题栏空白区可拖窗 / 双击缩放\nLine 09: 左侧 100,000 行列表支持滚轮、惯性与 Up/Down 导航\nLine 10: 点击 Top / #50k / Bottom 按钮一步跳转\nLine 11: 底部 +0.1pt 微滚保持 IEEE-754 Double 精度\nLine 12: 桶内滚动 view_runs 与 layout_runs 增量为 0\nLine 13: 跨桶滚动当帧收敛零空白帧\nLine 14: TextOverlay 四层绘制：选区下 / 字形中 / 下划线与光标上\nLine 15: 单行搜索框支持 Return 提交状态回显\nLine 16: 流开关关闭时主循环进入 wait_ms=-1 零 CPU 休眠\nLine 17: 流开关开启时按 16ms 时间步进避免打字加速灌流\nLine 18: Replace 覆盖流仅保留字典序最新 (epoch, seq)\nLine 19: Append 追加流严格到达序合并并显式标记缺号\nLine 20: Cancel 立即丢弃旧世代待发载荷与迟到块\nLine 21: Epoch+ 切代重置流上下文\nLine 22: 点击顶部太阳/月亮按钮切换深浅色主题\nLine 23: 拖动窗口边缘 Live Resize 实时同步虚拟列表高度\nLine 24: 融合标题栏 drag_rects 仅在 Accepted 后按同代 metricsGen 发布\nLine 25: 鼠标悬停文本框自动切 IBeam，移出恢复 Arrow\nLine 26: 组合态期间触控板上下滚动，候选窗实时跟随\nLine 27: 点击候选窗选词或按空格提交，零重复派发\nLine 28: 在这里继续输入中文、英文与 Emoji ✨",
    ),
    streams_on: false,
    replace_status: "idle (0 updates)",
    replace_count: 0,
    append_log: "StreamGate idle — 点击顶部「启动流」注入高频 Append/Replace 突发流",
    append_epoch: 0UL,
    append_batches: 0,
    append_total_chars: 0,
    append_saw_gap: false,
    cancel_req_gen: 0,
    new_epoch_req_gen: 0,
  }
}

///|
fn wb_max_f(a : Float, b : Float) -> Float {
  if a >= b {
    a
  } else {
    b
  }
}

///|
fn wb_min_f(a : Float, b : Float) -> Float {
  if a <= b {
    a
  } else {
    b
  }
}

///|
fn wb_trim_log_tail(s : String, max_u16 : Int32) -> String {
  if s.length() <= max_u16 {
    return s
  }
  let mut start = s.length() - max_u16
  // Never split a UTF-16 surrogate pair
  if start > 0 && start < s.length() {
    let cu = s.code_unit_at(start).to_int()
    if cu >= 0xDC00 && cu <= 0xDFFF {
      start = start + 1
    }
  }
  s.unsafe_substring(start~, end=s.length())
}

///|
fn workbench_update(
  state : WorkbenchState,
  msg : WorkbenchMsg,
) -> WorkbenchState {
  match msg {
    SetWinMetrics(w_px, h_px, sc, tb_h, safe_l) =>
      {
        ..state,
        w_px,
        h_px,
        scale: if sc > 0.0 {
          sc
        } else {
          state.scale
        },
        titlebar_h: tb_h,
        safe_left: safe_l,
      }
    SetViewportOnly(w_px, h_px, sc) =>
      { ..state, w_px, h_px, scale: if sc > 0.0 { sc } else { state.scale }, }
    SetVlBucket(b) => { ..state, vl_bucket: b, }
    SetVlActive(row) => { ..state, active_row: row, }
    JumpToRow(row) => {
      let clamped = if state.total_rows <= 0 {
        0
      } else if row < 0 {
        0
      } else if row >= state.total_rows {
        state.total_rows - 1
      } else {
        row
      }
      {
        ..state,
        active_row: clamped,
        jump_req_gen: state.jump_req_gen + 1,
        jump_req_row: clamped,
      }
    }
    EditSearch(es) => { ..state, search_input: es, }
    SubmitSearch(txt) => { ..state, last_search: txt, }
    EditEditor(es) => { ..state, editor_input: es, }
    ToggleTheme => { ..state, dark: !state.dark, }
    ToggleStreams => { ..state, streams_on: !state.streams_on, }
    RequestCancelStream =>
      { ..state, cancel_req_gen: state.cancel_req_gen + 1, }
    RequestNewEpoch =>
      { ..state, new_epoch_req_gen: state.new_epoch_req_gen + 1, }
    ReplaceDiag(s) =>
      { ..state, replace_status: s, replace_count: state.replace_count + 1, }
    AppendLog(batch) => {
      let base = if batch.reset || state.append_batches == 0 {
        ""
      } else {
        state.append_log
      }
      let combined = wb_trim_log_tail(base + batch.text, 480)
      let next_total = if batch.reset {
        batch.text.length()
      } else {
        state.append_total_chars + batch.text.length()
      }
      {
        ..state,
        append_log: combined,
        append_epoch: batch.epoch,
        append_batches: state.append_batches + 1,
        append_total_chars: next_total,
        append_saw_gap: state.append_saw_gap || batch.missing_before,
      }
    }
    Quit => { ..state, should_close: true, }
  }
}

///|
fn workbench_on_host(sig : @engine.HostSignal) -> WorkbenchMsg? {
  match sig {
    CloseRequested => Some(Quit)
    ViewportChanged(w_px, h_px, sc) => Some(SetViewportOnly(w_px, h_px, sc))
    _ => None
  }
}

///|
fn workbench_titlebar_h(state : WorkbenchState) -> Float {
  if state.unified_titlebar {
    wb_max_f(32.0, state.titlebar_h)
  } else {
    36.0
  }
}

///|
fn workbench_view(state : WorkbenchState) -> @element.Element[WorkbenchMsg] {
  let safe_s : Float = if state.scale > 0.0 { state.scale } else { 1.0 }
  let win_w : Float = Float::from_int(state.w_px) / safe_s
  let win_h : Float = Float::from_int(state.h_px) / safe_s
  let bar_h = workbench_titlebar_h(state)
  let body_pad : Float = 12.0
  let body_h = wb_max_f(0.0, win_h - bar_h - body_pad * 2.0)
  let left_hdr_h : Float = 34.0
  let left_gap : Float = 8.0
  let left_pad : Float = 10.0
  let left_border : Float = 1.0
  let list_h = wb_max_f(
    0.0,
    body_h - left_hdr_h - left_gap - (left_pad + left_border) * 2.0,
  )

  let bg_root = if state.dark {
    @nb.Color::rgb(13, 17, 26)
  } else {
    @nb.Color::rgb(241, 245, 249)
  }
  let bg_bar = if state.dark {
    @nb.Color::rgb(20, 27, 42)
  } else {
    @nb.Color::rgb(255, 255, 255)
  }
  let bg_panel = if state.dark {
    @nb.Color::rgb(22, 30, 46)
  } else {
    @nb.Color::rgb(255, 255, 255)
  }
  let bg_input = if state.dark {
    @nb.Color::rgb(13, 18, 30)
  } else {
    @nb.Color::rgb(248, 250, 252)
  }
  let border_c = if state.dark {
    @nb.Color::rgba(148, 163, 184, 52)
  } else {
    @nb.Color::rgba(148, 163, 184, 105)
  }
  let text_primary = if state.dark {
    @nb.Color::rgb(241, 245, 249)
  } else {
    @nb.Color::rgb(15, 23, 42)
  }
  let text_muted = if state.dark {
    @nb.Color::rgb(148, 163, 184)
  } else {
    @nb.Color::rgb(71, 85, 105)
  }
  let row_even_bg = if state.dark {
    @nb.Color::rgba(30, 41, 59, 120)
  } else {
    @nb.Color::rgba(241, 245, 249, 180)
  }
  let row_odd_bg = if state.dark {
    @nb.Color::rgba(15, 23, 42, 90)
  } else {
    @nb.Color::rgba(255, 255, 255, 220)
  }
  let row_active_bg = if state.dark {
    @nb.Color::rgba(37, 99, 235, 210)
  } else {
    @nb.Color::rgba(219, 234, 254, 255)
  }
  let btn_bg = if state.dark {
    @nb.Color::rgb(37, 50, 74)
  } else {
    @nb.Color::rgb(226, 232, 240)
  }
  let btn_hover = if state.dark {
    @nb.Color::rgb(51, 68, 99)
  } else {
    @nb.Color::rgb(203, 213, 225)
  }
  let btn_accent = @nb.Color::rgb(37, 99, 235)
  let btn_accent_hover = @nb.Color::rgb(59, 130, 246)
  let focus_ring = @nb.Color::rgb(56, 189, 248)

  let ti_overlay : @engine.TextOverlayStyle = if state.dark {
    @engine.TextOverlayStyle::default()
  } else {
    {
      ..@engine.TextOverlayStyle::default(),
      selection_bg: @nb.Color::rgba(59, 130, 246, 80),
      underline_unselected: @nb.Color::rgba(71, 85, 105, 200),
      underline_selected: @nb.Color::rgb(37, 99, 235),
      caret_color: @nb.Color::rgb(15, 23, 42),
    }
  }

  let mk_btn = fn(
    key : String,
    label : String,
    msg : WorkbenchMsg,
    accent : Bool,
  ) -> @element.Element[WorkbenchMsg] {
    let b_bg = if accent { btn_accent } else { btn_bg }
    let b_hv = if accent { btn_accent_hover } else { btn_hover }
    let b_tc = if accent { @nb.Color::rgb(255, 255, 255) } else { text_primary }
    @element.div()
    .key_str(key)
    .h_pt(24.0)
    .flex_shrink(0.0)
    .padding(4.0)
    .radius(6.0)
    .align_items(Center)
    .justify_content(Center)
    .bg(b_bg)
    .focusable()
    .hover_bg(b_hv)
    .active_bg(b_bg)
    .focus_outline(2.0, focus_ring, offset_pt=1.0)
    .on_click(msg)
    .child(@element.text(label, size_pt=11.5, color=b_tc, wrap=false))
  }

  let safe_left_w : Float = if state.unified_titlebar && state.safe_left > 0.0 {
    state.safe_left
  } else {
    12.0
  }

  // Fused titlebar: traffic-light spacer | draggable title spacer | interactive control group
  let titlebar = @element.div()
    .key_str("wb-titlebar")
    .row()
    .w(Pct(100.0))
    .h_pt(bar_h)
    .flex_shrink(0.0)
    .align_items(Center)
    .bg(bg_bar)
    .border(1.0, border_c)
    .child(
      @element.div()
      .key_str("wb-traffic-spacer")
      .w_pt(safe_left_w)
      .h(Pct(100.0))
      .flex_shrink(0.0),
    )
    .child(
      @element.div()
      .key(wb_drag_spacer_key)
      .row()
      .flex_grow(1.0)
      .h(Pct(100.0))
      .overflow(Clip)
      .align_items(Center)
      .padding(6.0)
      .child(
        @element.text(
          "NativeBit Workbench · 100k VL (bucket #\{state.vl_bucket} · row #\{state.active_row}) · 中文 IME · StreamGate",
          size_pt=12.0,
          color=text_primary,
          wrap=false,
        ).overflow(Clip),
      ),
    )
    .child(
      @element.div()
      .key_str("wb-titlebar-actions")
      .row()
      .h(Pct(100.0))
      .flex_shrink(0.0)
      .align_items(Center)
      .padding(4.0)
      .gap(6.0)
      .child(
        mk_btn(
          "wb-btn-stream",
          if state.streams_on {
            "⏸ 暂停流"
          } else {
            "▶ 启动流"
          },
          ToggleStreams,
          state.streams_on,
        ),
      )
      .child(mk_btn("wb-btn-cancel", "Cancel", RequestCancelStream, false))
      .child(mk_btn("wb-btn-epoch", "Epoch+", RequestNewEpoch, false))
      .child(
        mk_btn(
          "wb-btn-theme",
          if state.dark {
            "☀️"
          } else {
            "🌙"
          },
          ToggleTheme,
          false,
        ),
      ),
    )

  // Left pane: 100,000-row fixed-row-height VirtualList (single-node rows, locked viewport_h)
  let vl = @element.virtual_list(
      wb_vl_key,
      state.total_rows,
      wb_row_h_pt,
      list_h.to_double(),
      state.vl_bucket,
      fn(b) { SetVlBucket(b) },
      fn(row) {
        let is_act = row == state.active_row
        let r_bg = if is_act {
          row_active_bg
        } else if row % 2 == 0 {
          row_even_bg
        } else {
          row_odd_bg
        }
        let r_tc = if is_act && state.dark {
          @nb.Color::rgb(255, 255, 255)
        } else {
          text_primary
        }
        let tag = match row % 4 {
          0 => "[INFO]"
          1 => "[PERF]"
          2 => "[IME ]"
          _ => "[SYNC]"
        }
        @element.text(
          if is_act {
            "▸ #\{row} \{tag} NativeBit VirtualList row \{row} (Double precision)"
          } else {
            "  #\{row} \{tag} NativeBit VirtualList row \{row}"
          },
          size_pt=12.0,
          color=r_tc,
          wrap=false,
        )
        .w(Pct(100.0))
        .padding(3.0)
        .overflow(Clip)
        .bg(r_bg)
      },
      overscan=8,
      stride=4,
      active_row=state.active_row,
      on_active=fn(r) { SetVlActive(r) },
    )
    .w(Pct(100.0))
    .focus_outline(2.0, focus_ring, offset_pt=1.0)

  let left_w = wb_max_f(280.0, (win_w - body_pad * 2.0 - 12.0) * (0.48 : Float))
  let left_pane = @element.div()
    .key_str("wb-left-pane")
    .w_pt(left_w)
    .h_pt(body_h)
    .flex_shrink(0.0)
    .padding(left_pad)
    .gap(left_gap)
    .radius(12.0)
    .overflow(Clip)
    .bg(bg_panel)
    .border(left_border, border_c)
    .child(
      @element.div()
      .key_str("wb-left-header")
      .row()
      .w(Pct(100.0))
      .h_pt(left_hdr_h)
      .flex_shrink(0.0)
      .align_items(Center)
      .justify_content(SpaceBetween)
      .child(
        @element.text(
          "日志列表 (\{state.total_rows} 行)",
          size_pt=13.0,
          color=text_primary,
          wrap=false,
        ),
      )
      .child(
        @element.div()
        .key_str("wb-jump-btns")
        .row()
        .gap(5.0)
        .flex_shrink(0.0)
        .child(mk_btn("wb-jump-top", "Top", JumpToRow(0), false))
        .child(mk_btn("wb-jump-mid", "#50k", JumpToRow(50_000), false))
        .child(
          mk_btn(
            "wb-jump-bot",
            "Bottom",
            JumpToRow(state.total_rows - 1),
            false,
          ),
        ),
      ),
    )
    .child(vl)

  // Right pane: search TextInput + scrollable Chinese IME editor + fixed-height Clip stream monitor
  let right_pane = @element.div()
    .key_str("wb-right-pane")
    .flex_grow(1.0)
    .h_pt(body_h)
    .gap(10.0)
    .overflow(Clip)
    .child(
      @element.div()
      .key_str("wb-search-card")
      .w(Pct(100.0))
      .h_pt(82.0)
      .flex_shrink(0.0)
      .padding(10.0)
      .gap(6.0)
      .radius(12.0)
      .bg(bg_panel)
      .border(1.0, border_c)
      .child(
        @element.text(
          if state.last_search.length() > 0 {
            "单行输入 · Return 提交成功：「\{state.last_search}」"
          } else {
            "单行输入 · 中文 IME / Return 提交 / Cmd+A/C/X/V"
          },
          size_pt=11.5,
          color=text_muted,
          wrap=false,
        )
        .flex_shrink(0.0)
        .overflow(Clip),
      )
      .child(
        @element.text_input(
          state.search_input,
          fn(es) { EditSearch(es) },
          size_pt=14.0,
          color=text_primary,
          multiline=false,
          overlay_style=ti_overlay,
          on_submit=fn(s) { SubmitSearch(s) },
        )
        .key_str("wb-search-input")
        .w(Pct(100.0))
        .h_pt(36.0)
        .padding(8.0)
        .radius(8.0)
        .bg(bg_input)
        .border(1.0, border_c)
        .focus_outline(2.0, focus_ring, offset_pt=2.0),
      ),
    )
    .child(
      @element.div()
      .key_str("wb-editor-card")
      .w(Pct(100.0))
      .flex_grow(1.0)
      .padding(10.0)
      .gap(6.0)
      .radius(12.0)
      .bg(bg_panel)
      .border(1.0, border_c)
      .child(
        @element.text(
          "多行中文 IME 编辑器 · 组字中触控板滚动不断连 · 流运行期零位移",
          size_pt=11.5,
          color=text_muted,
          wrap=false,
        )
        .flex_shrink(0.0)
        .overflow(Clip),
      )
      .child(
        @element.text_input(
          state.editor_input,
          fn(es) { EditEditor(es) },
          size_pt=14.0,
          color=text_primary,
          multiline=true,
          overlay_style=ti_overlay,
        )
        .key_str("wb-ime-editor")
        .w(Pct(100.0))
        .flex_grow(1.0)
        .padding(8.0)
        .radius(8.0)
        .bg(bg_input)
        .border(1.0, border_c)
        .focus_outline(2.0, focus_ring, offset_pt=2.0),
      ),
    )
    .child(
      // Fixed-height Clip stream status card strictly BELOW both editors so live stream ticks
      // NEVER shift TextInput geometry or bounce the Chinese IME candidate window.
      @element.div()
      .key_str("wb-stream-card")
      .w(Pct(100.0))
      .h_pt(126.0)
      .flex_shrink(0.0)
      .padding(10.0)
      .gap(6.0)
      .radius(12.0)
      .overflow(Clip)
      .bg(bg_panel)
      .border(1.0, border_c)
      .child(
        @element.text(
          "StreamGate · Replace: \{state.replace_status} (#\{state.replace_count}) · Append: epoch \{state.append_epoch} · batches \{state.append_batches} · chars \{state.append_total_chars}",
          size_pt=11.5,
          color=text_primary,
          wrap=false,
        )
        .key_str("wb-stream-header")
        .flex_shrink(0.0)
        .overflow(Clip),
      )
      .child(
        @element.text(
          state.append_log,
          size_pt=11.5,
          color=text_muted,
          wrap=true,
        )
        .key_str("wb-stream-body")
        .flex_grow(1.0)
        .overflow(Clip),
      ),
    )

  let body = @element.div()
    .key_str("wb-body")
    .row()
    .w(Pct(100.0))
    .h_pt(body_h + body_pad * 2.0)
    .padding(body_pad)
    .gap(12.0)
    .overflow(Clip)
    .child(left_pane)
    .child(right_pane)

  @element.div()
  .key_str("wb-root")
  .w(Pct(100.0))
  .h(Pct(100.0))
  .overflow(Clip)
  .bg(bg_root)
  .child(titlebar)
  .child(body)
}

///|
fn workbench_app() -> @element.App[WorkbenchState, WorkbenchMsg] {
  {
    update: workbench_update,
    view: workbench_view,
    on_host: workbench_on_host,
  }
}

///|
struct WorkbenchHostAdapter {
  win : @macos_host.NativeWindow
  mut model_syncs : Int32
  mut geom_syncs : Int32
  mut discards : Int32
}

///|
impl @element.HostOutboundPort for WorkbenchHostAdapter with fn sync_ime_model(
  self,
  active,
  session_id,
  confirmed_seq,
  text,
  sel_start,
  sel_len,
  marked_start,
  marked_len,
) {
  self.model_syncs = self.model_syncs + 1
  self.win.sync_ime_model(
    active, session_id, confirmed_seq, text, sel_start, sel_len, marked_start, marked_len,
  )
}

///|
impl @element.HostOutboundPort for WorkbenchHostAdapter with fn sync_ime_geometry(
  self,
  session_id,
  caret_utf16,
  rect,
  invalidate_coords,
) {
  self.geom_syncs = self.geom_syncs + 1
  self.win.sync_ime_geometry(session_id, caret_utf16, rect, invalidate_coords~)
}

///|
impl @element.HostOutboundPort for WorkbenchHostAdapter with fn discard_ime(
  self,
  session_id,
) {
  self.discards = self.discards + 1
  self.win.discard_ime(session_id)
}

///|
impl @element.HostOutboundPort for WorkbenchHostAdapter with fn set_cursor(
  self,
  cursor,
) {
  let native_c : @macos_host.CursorKind = match cursor {
    Arrow => Arrow
    IBeam => IBeam
    PointingHand => PointingHand
  }
  self.win.set_cursor(native_c)
}

///|
impl @element.HostOutboundPort for WorkbenchHostAdapter with fn set_drag_rects(
  self,
  metrics_gen,
  rects,
) {
  self.win.set_drag_rects(metrics_gen, rects)
}

///|
struct WorkbenchSystemClipboard {}

///|
impl @element.ClipboardPort for WorkbenchSystemClipboard with fn get_text(_self) {
  @macos_host.clipboard_get_text()
}

///|
impl @element.ClipboardPort for WorkbenchSystemClipboard with fn set_text(
  _self,
  text,
) {
  @macos_host.clipboard_set_text(text)
}

///|
/// Compute safe flipped-view `pt` drag rectangles from the accepted `drag-spacer` rect,
/// excluding traffic lights (`safe_left`), interactive titlebar buttons, and 4pt window edges.
fn compute_safe_drag_rects(
  scene : @engine.Scene,
  state : WorkbenchState,
) -> Array[@nb.Rect] {
  if !state.unified_titlebar || state.titlebar_h <= 0.0 {
    return []
  }
  let spacer_id = scene.find_by_key(wb_drag_spacer_key)
  if !spacer_id.is_present() {
    return []
  }
  match scene.abs_rect(spacer_id) {
    Some(r) => {
      let safe_s : Float = if state.scale > 0.0 { state.scale } else { 1.0 }
      let win_w : Float = Float::from_int(state.w_px) / safe_s
      let bar_h = workbench_titlebar_h(state)
      let x0 = wb_max_f(r.x, wb_max_f(4.0, state.safe_left))
      let y0 = wb_max_f(r.y, 4.0)
      let x1 = wb_min_f(r.x + r.w, win_w - 4.0)
      let y1 = wb_min_f(r.y + r.h, bar_h)
      if x1 > x0 && y1 > y0 {
        [@nb.Rect::new(x0, y0, x1 - x0, y1 - y0)]
      } else {
        []
      }
    }
    None => []
  }
}

///|
/// Built-in deterministic scripts for `--script <name>` CLI & CI verification.
fn builtin_script_source(name : String) -> String? {
  match name {
    "builtin" | "ime-scroll-retry" => {
      let s =
        #|# Phase 2 Batch 1 proof script: Chinese IME composition + scroll + GPU Retry + candidate commit + background stream
        #|frame 1000 accepted
        #|frame 2000 accepted
        #|# Click inside right-pane multi-line Chinese IME editor (x=760, y=220 on 1080x700 viewport)
        #|ptr down x=760 y=220 seq=1 btn=primary
        #|ptr up x=760 y=220 seq=1 btn=primary
        #|frame 3000 accepted
        #|# Start Chinese composition with 2 clauses + concurrent background Replace/Append streams
        #|stream_replace 10 1 1 "diag-1"
        #|stream_replace 10 1 2 "diag-2"
        #|stream_append 5 1 0 "[tok0]"
        #|stream_append 5 1 1 "[tok1]"
        #|key down code=45 session=1 seq=1 unmod="n" ;; set_marked repl=-1,0 sel=0,5 text="nihao" clause=0,2,selected clause=2,3,unselected
        #|frame 4000 retry
        #|# Trackpad scroll DOWN inside editor during composition while GPU returns Retry
        #|scroll changed x=760 y=220 dx=0 dy=16 precise=1 momentum=none
        #|frame 5000 accepted
        #|# Next frame Accepted: caret geometry updates without breaking IME
        #|scroll changed x=760 y=220 dx=0 dy=4 precise=1 momentum=none
        #|frame 6000 accepted
        #|# Candidate selection commit + paste check
        #|paste "🚀"
        #|key down code=4294967295 composing synthetic session=1 seq=2 ;; insert repl=-1,0 text="你好"
        #|frame 7000 accepted
        #|key down code=9 mod=meta session=1 seq=0 unmod="v"
      Some(s)
    }
    "vl-100k" =>
      Some(
        "# 100k VirtualList Level 2.5 keyboard nav + bottom jump + Double +0.1pt micro-scroll\n" +
        "frame 1000 accepted\n" +
        "frame 2000 accepted\n" +
        "ptr down x=120 y=200 seq=1 btn=primary\n" +
        "ptr up x=120 y=200 seq=1 btn=primary\n" +
        "key down code=125 session=0 seq=0\n" +
        "key down code=125 session=0 seq=0\n" +
        "frame 3000 accepted\n" +
        "scroll_to \{wb_vl_key} 0.0 1_999_000.0\n" +
        "frame 4000 accepted\n" +
        "scroll_to \{wb_vl_key} 0.0 1_999_000.1",
      )
    "stream-flood" => {
      let s =
        #|# StreamGate Replace overwrite + Append arrival-order gap/cancel/new-epoch
        #|frame 1000 accepted
        #|frame 2000 accepted
        #|stream_replace 10 2 1 "r1"
        #|stream_replace 10 2 2 "r2"
        #|stream_replace 10 2 3 "r3"
        #|stream_replace 10 1 99 "stale-epoch"
        #|stream_append 5 1 0 "A"
        #|stream_append 5 1 2 "C"
        #|stream_append 5 1 1 "LATE_B"
        #|frame 3000 accepted
        #|stream_cancel 5 1
        #|stream_append 5 1 3 "CANCELED"
        #|stream_append 5 2 0 "FRESH"
      Some(s)
    }
    _ => None
  }
}

///|
/// Run a built-in workbench script headlessly twice on brand-new Runtimes and assert
/// byte-identical `dump_tree` + hard Phase 2 invariants. Returns `Ok(summary)` or `Err(msg)`.
fn run_headless_script(name : String) -> Result[String, String] {
  let src = match builtin_script_source(name) {
    Some(s) => s
    None =>
      return Err(
        "unknown script '\{name}' (expected: builtin | ime-scroll-retry | vl-100k | stream-flood)",
      )
  }
  let run_once = fn() -> Result[
    (String, WorkbenchState, Int32, Int32, Double, @engine.StreamGateStats),
    String,
  ] {
    let shaper = @engine.DeterministicMetricsShaper::new()
    let host = @element.RecordingHostOutbound::new()
    let clip = @element.MemoryClipboard::new()
    let rt = @element.Runtime::new(
      workbench_app(),
      WorkbenchState::initial(w_px=2160, h_px=1400, scale=2.0),
      1080.0,
      700.0,
      2.0,
      clear_color=@nb.Color::rgb(13, 17, 26),
    )
    rt.open_replace_stream(wb_stream_replace_id)
    rt.open_append_stream(wb_stream_append_id, fn(b) { AppendLog(b) })
    let results = @element.replay_script(rt, src, shaper, host, clip, replace_mapper=fn(
      sid,
      payload,
    ) {
      if sid == wb_stream_replace_id {
        Some(ReplaceDiag(payload))
      } else {
        None
      }
    }) catch {
      err => return Err("replay failed: \{@debug.to_string(err)}")
    }
    if name == "builtin" || name == "ime-scroll-retry" {
      if results.length() != 7 || results[3] != Some(Retry) {
        return Err("expected 7 frames with Retry at frame 3")
      }
      if host.discard_ime_count != 0 {
        return Err("discard_ime_count must be 0 during composition scroll")
      }
      if !rt.state().editor_input.text.contains("你好🚀") {
        return Err(
          "expected editor to contain '你好🚀', got '\{rt.state().editor_input.text}'",
        )
      }
      if rt.state().replace_status != "diag-2" ||
        rt.state().append_log != "[tok0][tok1]" {
        return Err("stream results did not match expected Replace/Append state")
      }
      // Verify caret_y actually moved up when scrolling DOWN during composition
      let geom_ys : Array[Float] = []
      for c in host.calls {
        match c {
          SyncImeGeometry(_, _, r, _) => geom_ys.push(r.y)
          _ => ()
        }
      }
      if geom_ys.length() < 3 {
        return Err("expected >= 3 SyncImeGeometry calls")
      }
      let y0 = geom_ys[0]
      let mut min_y = y0
      for y in geom_ys {
        if y < min_y {
          min_y = y
        }
      }
      if !(min_y < y0) {
        return Err(
          "expected caret_y to move up when scrolling down during composition",
        )
      }
    } else if name == "vl-100k" {
      let vl_id = rt.scene().find_by_key(wb_vl_key)
      match rt.scene().scroll_offset_d(vl_id) {
        Some((_, sy)) =>
          if sy != 1_999_000.1 {
            return Err("expected exact Double scroll_y 1_999_000.1, got \{sy}")
          }
        None => return Err("missing VirtualList scroll offset")
      }
      if rt.state().active_row != 2 {
        return Err("expected active_row == 2 after Down+Down")
      }
    } else if name == "stream-flood" {
      if rt.state().replace_status != "r3" ||
        rt.state().append_log != "FRESH" ||
        !rt.state().append_saw_gap {
        return Err("stream-flood invariant mismatch")
      }
    }
    let vl_id = rt.scene().find_by_key(wb_vl_key)
    let sy = match rt.scene().scroll_offset_d(vl_id) {
      Some((_, y)) => y
      None => 0.0
    }
    let mut geom_count = 0
    for c in host.calls {
      if c is SyncImeGeometry(_, _, _, _) {
        geom_count = geom_count + 1
      }
    }
    Ok(
      (
        rt.scene().dump_tree(),
        rt.state(),
        host.discard_ime_count,
        geom_count,
        sy,
        rt.stream_total_stats(),
      ),
    )
  }
  let res_a = match run_once() {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let res_b = match run_once() {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let (dump_a, st_a, disc_a, geom_a, sy_a, stats_a) = res_a
  let (dump_b, _, disc_b, geom_b, _, _) = res_b
  if dump_a != dump_b || disc_a != disc_b || geom_a != geom_b {
    return Err("non-deterministic dump_tree between runs")
  }
  Ok(
    "NativeBit workbench --script \{name}: PASS (dump_bytes=\{dump_a.length()} discard_ime=\{disc_a} geom_syncs=\{geom_a} vl_y=\{sy_a} active=\{st_a.active_row} dropped_stale=\{stats_a.dropped_stale} dropped_dup=\{stats_a.dropped_dup} dropped_canceled=\{stats_a.dropped_canceled})",
  )
}

///|
fn utf8_bytes(s : String) -> Bytes {
  let out : Array[Byte] = []
  for i = 0; i < s.length(); i = i + 1 {
    let cu = s.code_unit_at(i).to_int()
    if cu < 0x80 {
      out.push(cu.to_byte())
    } else if cu < 0x800 {
      out.push((0xC0 | (cu >> 6)).to_byte())
      out.push((0x80 | (cu & 0x3F)).to_byte())
    } else {
      out.push((0xE0 | (cu >> 12)).to_byte())
      out.push((0x80 | ((cu >> 6) & 0x3F)).to_byte())
      out.push((0x80 | (cu & 0x3F)).to_byte())
    }
  }
  Bytes::from_array(out)
}

///|
fn run_offscreen_snap(path : String) -> Unit raise {
  let app = @macos_host.AppContext::new()
  let shaper = @macos_host.MacosTextShaper::new(app)
  let target = @macos_host.OffscreenTarget::new(app, 2160, 1400)
  let host = @element.NoopHostOutbound::new()
  let clip = @element.NoopClipboard::new()
  let rt = @element.Runtime::new(
    workbench_app(),
    WorkbenchState::initial(w_px=2160, h_px=1400, scale=2.0),
    1080.0,
    700.0,
    2.0,
    clear_color=@nb.Color::rgb(13, 17, 26),
  )
  let res = rt.frame_with_host(
    [],
    @macos_host.host_now_ns(),
    shaper,
    host,
    clip,
    fn(pkt) { target.submit_packet(pkt) },
  )
  target.save_png(utf8_bytes(path))
  println(
    "NativeBit workbench --snap: arc=\{@macos_host.host_arc_enabled()} metal=\{app.metal_available()} submit=\{@debug.to_string(res)} png=\{path}",
  )
  target.destroy()
  app.destroy()
}

///|
/// Sandwich-read `(consistent, metrics_gen, w_px, h_px, scale, titlebar_h, safe_left)`.
fn read_window_metrics_snapshot(
  win : @macos_host.NativeWindow,
) -> (Bool, UInt32, Int32, Int32, Float, Float, Float) {
  for _i = 0; _i < 3; _i = _i + 1 {
    let g0 = win.metrics_gen()
    let (w_px, h_px, sc) = win.metrics()
    let (tb_h, safe_l) = win.titlebar_insets()
    let g1 = win.metrics_gen()
    if g0 == g1 {
      return (
        true,
        g0,
        w_px,
        h_px,
        if sc > 0.0 {
          sc
        } else {
          1.0
        },
        tb_h,
        safe_l,
      )
    }
  }
  let g = win.metrics_gen()
  let (w_px, h_px, sc) = win.metrics()
  let (tb_h, safe_l) = win.titlebar_insets()
  (false, g, w_px, h_px, if sc > 0.0 { sc } else { 1.0 }, tb_h, safe_l)
}

///|
fn run_live_window() -> Unit raise {
  let app = @macos_host.AppContext::new()
  let shaper = @macos_host.MacosTextShaper::new(app)
  let win = @macos_host.NativeWindow::new(
    app, b"NativeBit Phase 2 Workbench", 1080, 700,
  )
  win.set_unified_titlebar(true)
  win.show()
  let host_adapter : WorkbenchHostAdapter = {
    win,
    model_syncs: 0,
    geom_syncs: 0,
    discards: 0,
  }
  let clip_adapter = WorkbenchSystemClipboard::{ }
  let (_, _, init_w_px, init_h_px, init_sc, init_tb_h, init_safe_l) = read_window_metrics_snapshot(
    win,
  )
  let rt = @element.Runtime::new(
    workbench_app(),
    WorkbenchState::initial(
      w_px=init_w_px,
      h_px=init_h_px,
      scale=init_sc,
      titlebar_h=init_tb_h,
      safe_left=init_safe_l,
      unified_titlebar=true,
    ),
    Float::from_int(init_w_px) / init_sc,
    Float::from_int(init_h_px) / init_sc,
    init_sc,
    clear_color=@nb.Color::rgb(13, 17, 26),
  )
  rt.open_replace_stream(wb_stream_replace_id)
  rt.open_append_stream(wb_stream_append_id, fn(b) { AppendLog(b) })

  let mut last_published_drag : (UInt32, Array[@nb.Rect])? = None
  let mut last_jump_gen = 0
  let mut last_cancel_gen = 0
  let mut last_epoch_gen = 0
  let mut sim_epoch = 1UL
  let mut sim_replace_seq = 0UL
  let mut sim_append_seq = 0UL
  let mut next_emit_ns = 0UL

  let sync_insets_before_frame = fn(
    w_px : Int32,
    h_px : Int32,
    sc : Float,
    tb_h : Float,
    safe_l : Float,
  ) -> Unit {
    let st = rt.state()
    if st.w_px != w_px ||
      st.h_px != h_px ||
      st.scale != sc ||
      st.titlebar_h != tb_h ||
      st.safe_left != safe_l {
      let _ = rt.set_viewport(
        Float::from_int(w_px) / sc,
        Float::from_int(h_px) / sc,
        sc,
      )
      rt.dispatch_msg(SetWinMetrics(w_px, h_px, sc, tb_h, safe_l))
    }
  }

  let apply_metrics_on_need_full = fn() -> UInt32 {
    let (_, g, w_px, h_px, sc, tb_h, safe_l) = read_window_metrics_snapshot(win)
    rt.apply_need_full_metrics(
      Float::from_int(w_px) / sc,
      Float::from_int(h_px) / sc,
      sc,
    )
    rt.dispatch_msg(SetWinMetrics(w_px, h_px, sc, tb_h, safe_l))
    g
  }

  let render_step = fn(evs : Array[@engine.HostEvent]) -> Unit raise {
    let mut step_evs = evs
    let mut retries = 0
    while !rt.state().should_close {
      let now_ns = @macos_host.host_now_ns()
      // Time-driven background stream simulator (paused when streams_on==false or window occluded)
      if rt.state().streams_on && !rt.is_occluded() {
        let interval_ns : UInt64 = 16_000_000UL
        if next_emit_ns == 0UL {
          next_emit_ns = now_ns
        }
        if now_ns >= next_emit_ns {
          let elapsed = now_ns - next_emit_ns
          let raw_batches = elapsed / interval_ns + 1UL
          let batches = if raw_batches > 4UL { 4UL } else { raw_batches }
          next_emit_ns = now_ns + interval_ns
          for _b = 0UL; _b < batches; _b = _b + 1UL {
            // Burst 50 Replace ticks per batch (49 stale dropped by StreamGate!)
            for _r = 0; _r < 50; _r = _r + 1 {
              sim_replace_seq = sim_replace_seq + 1UL
              let _ = rt.post_stream_replace(
                wb_stream_replace_id,
                sim_epoch,
                sim_replace_seq,
                ReplaceDiag("e\{sim_epoch} seq=\{sim_replace_seq}"),
              )
            }
            // Append 4 tokens per batch
            for _a = 0; _a < 4; _a = _a + 1 {
              let _ = rt.post_stream_append(
                wb_stream_append_id,
                sim_epoch,
                sim_append_seq,
                "[\{sim_epoch}:\{sim_append_seq}] ",
              )
              sim_append_seq = sim_append_seq + 1UL
            }
          }
        }
      } else {
        next_emit_ns = 0UL
      }

      // Sandwich-read metrics_gen + insets BEFORE frame_with_host so drag_rects carry the exact pre-layout gen
      let (
        snap_consistent,
        frame_gen,
        cur_w_px,
        cur_h_px,
        cur_sc,
        cur_tb_h,
        cur_safe_l,
      ) = read_window_metrics_snapshot(win)
      sync_insets_before_frame(cur_w_px, cur_h_px, cur_sc, cur_tb_h, cur_safe_l)

      let res = rt.frame_with_host(
        step_evs,
        now_ns,
        shaper,
        host_adapter,
        clip_adapter,
        fn(pkt) { win.submit_packet(pkt) },
      )
      step_evs = []

      // Process pure State-side jump / cancel / epoch requests cleanly after frame
      let st_after = rt.state()
      if st_after.jump_req_gen != last_jump_gen {
        last_jump_gen = st_after.jump_req_gen
        rt.request_scroll(
          wb_vl_key,
          0.0,
          st_after.jump_req_row.to_double() * wb_row_h_pt,
        )
      }
      if st_after.cancel_req_gen != last_cancel_gen {
        last_cancel_gen = st_after.cancel_req_gen
        rt.cancel_stream(wb_stream_append_id, sim_epoch)
        rt.cancel_stream(wb_stream_replace_id, sim_epoch)
        sim_epoch = sim_epoch + 1UL
        sim_replace_seq = 0UL
        sim_append_seq = 0UL
      }
      if st_after.new_epoch_req_gen != last_epoch_gen {
        last_epoch_gen = st_after.new_epoch_req_gen
        sim_epoch = sim_epoch + 1UL
        sim_replace_seq = 0UL
        sim_append_seq = 0UL
      }

      match res {
        Some(Accepted) => {
          // Publish versioned drag_rects STRICTLY after Accepted using pre-frame `frame_gen`
          // (skip publish if sandwich read observed an in-flight metricsGen transition).
          if snap_consistent {
            let rects = compute_safe_drag_rects(rt.scene(), rt.state())
            let should_pub = match last_published_drag {
              Some((pg, pr)) => pg != frame_gen || pr != rects
              None => true
            }
            if should_pub {
              last_published_drag = Some((frame_gen, rects))
              win.set_drag_rects(frame_gen, rects)
            }
          }
          break
        }
        Some(NeedFull) => {
          let _ = apply_metrics_on_need_full()
          if retries < 2 {
            retries = retries + 1
            continue
          }
          break
        }
        Some(NeedReshape) =>
          if retries < 2 {
            retries = retries + 1
            continue
          } else {
            break
          }
        _ => break
      }
    }
  }

  let on_live_resize = fn() -> Unit {
    try {
      let all_evs : Array[@engine.HostEvent] = []
      while true {
        let batch = app.poll_events(wait_ms=0)
        if batch.is_empty() {
          break
        }
        for i = 0; i < batch.length(); i = i + 1 {
          all_evs.push(batch[i])
        }
      }
      render_step(all_evs)
    } catch {
      err => println("workbench live resize error: \{@debug.to_string(err)}")
    }
  }

  let mut pending_events : Array[@engine.HostEvent] = []
  while !rt.state().should_close {
    render_step(pending_events)
    pending_events = []
    if rt.state().should_close {
      break
    }
    // Zero-idle CPU sleep (-1) when idle & stream simulator OFF; 16ms tick when stream simulator ON.
    let wait_ms = if rt.needs_tick() {
      8
    } else if rt.state().streams_on && !rt.is_occluded() {
      16
    } else {
      -1
    }
    pending_events = app.poll_events(wait_ms~, on_live_resize~)
  }

  win.destroy()
  app.destroy()
}

///|
enum CliMode {
  LiveWindow
  OffscreenSnap(String)
  HeadlessScript(String)
}

///|
fn parse_cli_args(args : Array[String]) -> Result[CliMode, String] {
  let mut snap_path : String? = None
  let mut script_name : String? = None
  let mut i = 1
  while i < args.length() {
    let a = args[i]
    if a == "--snap" {
      if snap_path is Some(_) {
        return Err("duplicate --snap flag")
      }
      if i + 1 < args.length() && !args[i + 1].has_prefix("--") {
        snap_path = Some(args[i + 1])
        i = i + 2
      } else {
        snap_path = Some("/tmp/nativebit_workbench.png")
        i = i + 1
      }
    } else if a == "--script" {
      if script_name is Some(_) {
        return Err("duplicate --script flag")
      }
      if i + 1 < args.length() && !args[i + 1].has_prefix("--") {
        script_name = Some(args[i + 1])
        i = i + 2
      } else {
        return Err("--script requires a script name (e.g. builtin)")
      }
    } else {
      return Err("unknown argument: \{a}")
    }
  }
  match (snap_path, script_name) {
    (Some(_), Some(_)) => Err("--snap and --script are mutually exclusive")
    (Some(p), None) => Ok(OffscreenSnap(p))
    (None, Some(n)) => Ok(HeadlessScript(n))
    (None, None) => Ok(LiveWindow)
  }
}

///|
fn main {
  match parse_cli_args(@env.args()) {
    Err(msg) => {
      println("workbench CLI error: \{msg}")
      @env.exit(1)
    }
    Ok(HeadlessScript(name)) =>
      match run_headless_script(name) {
        Ok(summary) => println(summary)
        Err(msg) => {
          println("workbench --script error: \{msg}")
          @env.exit(1)
        }
      }
    Ok(OffscreenSnap(path)) =>
      run_offscreen_snap(path) catch {
        err => {
          println("workbench --snap failed: \{@debug.to_string(err)}")
          @env.exit(1)
        }
      }
    Ok(LiveWindow) =>
      run_live_window() catch {
        err => {
          println("workbench failed: \{@debug.to_string(err)}")
          @env.exit(1)
        }
      }
  }
}
