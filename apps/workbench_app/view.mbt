///|
/// The pane sizes the window size decides, in points.
priv struct Geometry {
  win_w : Float
  bar_h : Float
  body_h : Float
  compact : Bool
  left_w : Float
  left_h : Float
  right_w : Float
  right_h : Float
  right_card_inner_w : Float
  inner_w : Float
}

///|
let compact_width : Float = 640.0

///|
let body_pad : Float = 12.0

///|
let pane_gap : Float = 12.0

///|
let left_gap : Float = 8.0

///|
let left_pad : Float = 10.0

///|
let left_border : Float = 1.0

///|
fn State::geometry(self : State, unified : Bool) -> Geometry {
  let (win_w, win_h) = self.ui.driver.watch_viewport()
  let bar_h = titlebar_h_of(unified, self.bar.get().0)
  let body_h = wb_max_f(0.0, win_h - bar_h - body_pad * 2.0)
  let compact = self.ui.is_compact(compact_width)
  let left_h = if compact {
    wb_min_f(body_h * 0.4, wb_max_f(0.0, body_h - pane_gap - 240.0))
  } else {
    body_h
  }
  let right_h = if compact {
    wb_max_f(0.0, body_h - pane_gap - left_h)
  } else {
    body_h
  }
  let inner_w = wb_max_f(0.0, win_w - body_pad * 2.0)
  let left_w = if compact {
    inner_w
  } else {
    wb_max_f(280.0, (inner_w - pane_gap) * (0.48 : Float))
  }
  let right_w = if compact { inner_w } else { inner_w - pane_gap - left_w }
  {
    win_w,
    bar_h,
    body_h,
    compact,
    left_w,
    left_h,
    right_w,
    right_h,
    right_card_inner_w: wb_max_f(180.0, right_w - 22.0),
    inner_w,
  }
}

///|
fn State::left_hdr_h(self : State) -> Float {
  if self.var_vl_mode.get() {
    64.0
  } else {
    34.0
  }
}

///|
fn State::list_h(self : State, g : Geometry) -> Float {
  wb_max_f(
    0.0,
    g.left_h - self.left_hdr_h() - left_gap - (left_pad + left_border) * 2.0,
  )
}

///|
fn Workbench::new_box(
  self : Workbench,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  layout : () -> @engine.LayoutStyle,
  paint? : (@widgets.Palette) -> @engine.PaintStyle,
  clip_rounded~ : Bool = false,
) -> @signal.NodeHandle {
  let node = self.make_box(sc, key, layout, paint?, clip_rounded~)
  parent.append(node) |> ignore
  node
}

///|
/// A box not yet in the tree, for a builder that returns its node.
fn Workbench::make_box(
  self : Workbench,
  sc : @signal.Scope,
  key : UInt64,
  layout : () -> @engine.LayoutStyle,
  paint? : (@widgets.Palette) -> @engine.PaintStyle,
  clip_rounded~ : Bool = false,
) -> @signal.NodeHandle {
  let s = self.st()
  let node = @signal.NodeHandle::box(
    sc,
    self.driver().scene(),
    key,
    layout=s.ui.driver.graph().untrack(layout),
  )
  node.bind_layout(layout)
  if paint is Some(f) {
    node.bind_paint(() => Some(f(s.ui.palette.get())))
  }
  if clip_rounded {
    node.bind_control_flags(() => @engine.ctrl_clip_rounded)
  }
  node
}

///|
fn pad_all(l : @engine.LayoutStyle, p : Float) -> @engine.LayoutStyle {
  { ..l, pad_t: p, pad_r: p, pad_b: p, pad_l: p, }
}

///|
/// A card: rounded, bordered and painted elevated.
fn card_paint(radius : Float) -> (@widgets.Palette) -> @engine.PaintStyle {
  p => {
    ..@engine.PaintStyle::default(),
    bg: p.bg_elevated,
    border_color: p.border,
    radius: @nb.Corners::all(radius),
  }
}

///|
fn Workbench::label(
  self : Workbench,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  text : () -> String,
  size : Float,
  color : (@widgets.Palette) -> @nb.Color,
  wrap~ : Bool = false,
  key~ : UInt64 = 0UL,
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
) -> @signal.NodeHandle {
  self.st().ui.text(sc, parent, text, size~, color~, wrap~, key~, layout~)
}

///|
let clip_text : @engine.LayoutStyle = {
  ..@engine.LayoutStyle::default(),
  overflow: Clip,
}

///|
let clip_text_fixed : @engine.LayoutStyle = {
  ..@engine.LayoutStyle::default(),
  overflow: Clip,
  flex_shrink: 0.0,
}

///|
/// A titlebar or pane button: 24 pt high, its background and press scale on snappy springs,
/// an accent fill while `accent()` holds, focusable with a focus ring.
fn Workbench::button(
  self : Workbench,
  sc : @signal.Scope,
  parent : @signal.NodeHandle?,
  key : UInt64,
  label : () -> String,
  accent : () -> Bool,
  on_click : () -> Unit,
) -> @signal.NodeHandle {
  let s = self.st()
  let d = self.driver()
  let b = self.make_box(sc, key, () => {
    ..pad_all(@engine.LayoutStyle::default().with_h(Pt(24.0)), 4.0),
    flex_shrink: 0.0,
    align_items: Center,
    justify_content: Center,
  })
  if parent is Some(p) {
    p.append(b) |> ignore
  }
  b.bind_paint(() => {
    let p = s.ui.palette.get()
    Some({
      ..@engine.PaintStyle::default(),
      bg: if accent() {
        p.accent
      } else {
        p.bg_input
      },
      radius: @nb.Corners::all(6.0),
    })
  })
  b.bind_style_deltas(() => {
    let p = s.ui.palette.get()
    [
      {
        mask: @engine.StateMask::hover(),
        patch: @engine.patch().bg(
          if accent() {
            p.bg_selected
          } else {
            p.bg_hover
          },
        ),
      },
      {
        mask: @engine.StateMask::active(),
        patch: @engine.patch().bg(p.bg_active),
      },
      {
        mask: @engine.StateMask::focus_visible(),
        patch: @engine.patch().outline(2.0, p.focus_ring, offset_pt=1.0),
      },
    ]
  })
  b.bind_control_flags(() => @engine.ctrl_focusable)
  self.ext.bind_transform(b, () => @engine.TransformStyle::default(), deltas=[
    {
      mask: @engine.StateMask::active(),
      patch: @engine.transform_patch().scale(0.96, 0.96),
    },
  ])
  let snappy = @engine.SpringConfig::snappy()
  s.ui.transition(b, self.ext, [
    @engine.SpringSpec::new(Bg, snappy),
    @engine.SpringSpec::new(ScaleX, snappy),
    @engine.SpringSpec::new(ScaleY, snappy),
  ])
  |> ignore
  d.on_action(b, on_click) |> ignore
  self.label(sc, b, label, 11.5, p => {
    if accent() {
      @nb.Color::rgb(255, 255, 255)
    } else {
      p.text_primary
    }
  })
  |> ignore
  sc.effect(() => d.set_ax_label(b, label()) |> ignore)
  b
}

///|
fn Workbench::cmd_button(
  self : Workbench,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  name : String,
  label : String,
  cmd : UInt32,
) -> Unit {
  self.button(sc, Some(parent), wb_key(name), () => label, () => false, () => {
    self.execute(cmd)
  })
  |> ignore
}

///|
/// The titlebar's action buttons, in order, for a compact or wide window.
fn State::action_keys(self : State, compact : Bool) -> Array[UInt64] {
  let keys = [wb_menu_anchor_key, wb_key("wb-btn-palette")]
  if compact {
    if self.surface_demo_mode.get() {
      keys.push(wb_key("wb-btn-surface-demo"))
    }
  } else {
    keys.push(wb_key("wb-btn-stream"))
    keys.push(wb_key("wb-btn-cancel"))
    keys.push(wb_key("wb-btn-epoch"))
    keys.push(wb_key("wb-btn-var-vl"))
    keys.push(wb_key("wb-btn-surface-demo"))
  }
  keys.push(wb_key("wb-btn-theme"))
  keys
}

///|
fn Workbench::action_button(
  self : Workbench,
  sc : @signal.Scope,
  key : UInt64,
) -> @signal.NodeHandle {
  let s = self.st()
  // A keyed button survives a compact <-> wide switch, so it reads the width live.
  let compact = () => s.geometry(self.unified_titlebar).compact
  let palette_key = @widgets.shortcut_label(
    self.shortcuts(),
    wb_cmd_open_palette,
  )
  let (label, accent, run) : (() -> String, () -> Bool, () -> Unit) = if key ==
    wb_menu_anchor_key {
    (
      () => "菜单 ▾",
      () => s.menu.get().is_open(),
      () => self.execute(wb_cmd_toggle_menu),
    )
  } else if key == wb_key("wb-btn-palette") {
    (
      () => palette_key,
      () => s.palette.get().open,
      () => self.execute(wb_cmd_open_palette),
    )
  } else if key == wb_key("wb-btn-stream") {
    (
      () => if s.streams_on.get() { "⏸ 暂停流" } else { "▶ 启动流" },
      () => s.streams_on.get(),
      () => self.execute(wb_cmd_toggle_streams),
    )
  } else if key == wb_key("wb-btn-cancel") {
    (() => "Cancel", () => false, () => self.execute(wb_cmd_cancel_stream))
  } else if key == wb_key("wb-btn-epoch") {
    (() => "Epoch+", () => false, () => self.execute(wb_cmd_next_epoch))
  } else if key == wb_key("wb-btn-var-vl") {
    (
      () => if s.var_vl_mode.get() { "✓ 可变高" } else { "可变高" },
      () => s.var_vl_mode.get(),
      () => self.execute(wb_cmd_toggle_var_vl),
    )
  } else if key == wb_key("wb-btn-surface-demo") {
    (
      () => {
        if compact() {
          "退出演示"
        } else if s.surface_demo_mode.get() {
          "✓ GPU表面"
        } else {
          "GPU表面"
        }
      },
      () => compact() || s.surface_demo_mode.get(),
      () => self.execute(wb_cmd_toggle_surface_demo),
    )
  } else {
    (
      () => "主题",
      () => !s.dark.get(),
      () => self.execute(wb_cmd_toggle_theme),
    )
  }
  self.button(sc, None, key, label, accent, run)
}

///|
fn Workbench::build_titlebar(
  self : Workbench,
  sc : @signal.Scope,
  root : @signal.NodeHandle,
) -> Unit {
  let s = self.st()
  let unified = self.unified_titlebar
  let palette_key = @widgets.shortcut_label(
    self.shortcuts(),
    wb_cmd_open_palette,
  )
  let bar = self.new_box(
    sc,
    root,
    wb_key("wb-titlebar"),
    () => {
      ..@engine.LayoutStyle::default()
      .with_w(Pct(100.0))
      .with_h(Pt(s.geometry(unified).bar_h)),
      direction: Row,
      flex_shrink: 0.0,
      align_items: Center,
      border_width: 1.0,
    },
    paint=p => {
      ..@engine.PaintStyle::default(),
      bg: p.bg_elevated,
      border_color: p.border,
    },
  )
  self.new_box(sc, bar, wb_key("wb-traffic-spacer"), () => {
    let safe_left = s.bar.get().1
    let w = if unified && safe_left > 0.0 { safe_left } else { 12.0 }
    {
      ..@engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pct(100.0)),
      flex_shrink: 0.0,
    }
  })
  |> ignore
  let title = self.new_box(sc, bar, wb_drag_spacer_key, () => {
    ..pad_all(@engine.LayoutStyle::default().with_h(Pct(100.0)), 6.0),
    direction: Row,
    flex_grow: 1.0,
    overflow: Clip,
    align_items: Center,
    gap: 6.0,
  })
  let icon = @signal.NodeHandle::box(
    sc,
    self.driver().scene(),
    wb_key("wb-title-icon"),
    layout={
      ..@engine.LayoutStyle::default().with_w(Pt(12.0)).with_h(Pt(12.0)),
      flex_shrink: 0.0,
    },
  )
  self.ext.bind_icon(icon, () => {
    Some((SfSymbol("sparkles", 12.0, 1), s.ui.palette.get().accent))
  })
  title.append(icon) |> ignore
  self.label(
    sc,
    title,
    () => {
      let g = s.geometry(unified)
      if g.win_w < 900.0 {
        "NativeBit Workbench"
      } else if s.var_vl_mode.get() {
        let mode = match s.var_vl_anchor.get() {
          TopAnchor => "Top"
          BottomAnchor => "Bottom"
        }
        let (ws, we) = s.var_vl_window.get()
        "NativeBit Workbench · 可变高 VL (\{s.var_vl_total.get()} 行 · 窗口 \{ws}..\{we} · 锚:\{mode}) · \{palette_key}"
      } else {
        let active = @signal.normalize_list_cursor(
          s.vl_active.get(),
          s.total_rows,
        )
        "NativeBit Workbench · 100k VL (bucket #\{active / 64} · row #\{active}) · \{palette_key} · IME"
      }
    },
    12.0,
    p => p.text_primary,
    layout=clip_text,
  )
  |> ignore
  let actions = self.new_box(sc, bar, wb_key("wb-titlebar-actions"), () => {
    ..pad_all(@engine.LayoutStyle::default().with_h(Pct(100.0)), 4.0),
    direction: Row,
    flex_shrink: 0.0,
    align_items: Center,
    gap: 6.0,
  })
  @widgets.roving_horizontal(actions) |> ignore
  @signal.for_each_in(
    sc,
    actions,
    () => s.action_keys(s.geometry(unified).compact),
    (bsc, key) => self.action_button(bsc, key),
  )
}

///|
fn vl_row_tag(row : Int32) -> String {
  match row % 4 {
    0 => "[INFO]"
    1 => "[PERF]"
    2 => "[IME ]"
    _ => "[SYNC]"
  }
}

///|
fn Workbench::build_fixed_pane(
  self : Workbench,
  sc : @signal.Scope,
  pane : @signal.NodeHandle,
) -> Unit {
  let s = self.st()
  let unified = self.unified_titlebar
  let header = self.new_box(sc, pane, wb_key("wb-left-header"), () => {
    ..@engine.LayoutStyle::default()
    .with_w(Pct(100.0))
    .with_h(Pt(s.left_hdr_h())),
    direction: Row,
    flex_shrink: 0.0,
    align_items: Center,
    justify_content: SpaceBetween,
  })
  self.label(sc, header, () => "日志列表 (\{s.total_rows} 行)", 13.0, p => {
    p.text_primary
  })
  |> ignore
  let jumps = self.new_box(sc, header, wb_key("wb-jump-btns"), () => {
    ..@engine.LayoutStyle::default(),
    direction: Row,
    gap: 5.0,
    flex_shrink: 0.0,
  })
  self.cmd_button(sc, jumps, "wb-jump-top", "Top", wb_cmd_jump_top)
  self.cmd_button(sc, jumps, "wb-jump-mid", "#50k", wb_cmd_jump_mid)
  self.cmd_button(sc, jumps, "wb-jump-bot", "Bottom", wb_cmd_jump_bot)
  let list = @signal.mount_virtual_list(
    sc,
    pane,
    wb_vl_key,
    row_h=wb_row_h_pt,
    viewport_h=s.list_h(s.geometry(unified)).to_double(),
    () => s.total_rows,
    (rsc, row, index) => {
      let active = () => {
        @signal.normalize_list_cursor(s.vl_active.get(), s.total_rows) == index
      }
      self.driver().on_action(row, () => self.pick_row(index)) |> ignore
      let rh = Float::from_double(wb_row_h_pt)
      row.bind_layout(() => {
        ..pad_all(
          @engine.LayoutStyle::default()
          .with_h(Pt(rh))
          .with_min_h(Pt(rh))
          .with_max_h(Pt(rh)),
          3.0,
        ),
        flex_shrink: 0.0,
      })
      row.bind_paint(() => {
        let p = s.ui.palette.get()
        Some({
          ..@engine.PaintStyle::default(),
          bg: if active() {
            p.bg_selected
          } else if index % 2 == 0 {
            p.bg_input
          } else {
            p.bg_surface
          },
        })
      })
      self.label(
        rsc,
        row,
        () => {
          let tag = vl_row_tag(index)
          if active() {
            "▸ #\{index} \{tag} NativeBit VirtualList row \{index} (Double precision)"
          } else {
            "  #\{index} \{tag} NativeBit VirtualList row \{index}"
          }
        },
        12.0,
        p => {
          if active() {
            @nb.Color::rgb(255, 255, 255)
          } else {
            p.text_primary
          }
        },
      )
      |> ignore
    },
    overscan=8,
    stride=4,
  )
  self.driver().track_virtual_list(list, cursor=s.vl_active)
  self.driver().on_row(list, i => self.pick_row(i)) |> ignore
  list
  .node()
  .bind_control_flags(() => @engine.ctrl_focusable | @engine.ctrl_virtual_list)
  list
  .node()
  .bind_style_deltas(() => {
    [
      {
        mask: @engine.StateMask::focus_visible(),
        patch: @engine.patch().outline(
          2.0,
          s.ui.palette.get().focus_ring,
          offset_pt=1.0,
        ),
      },
    ]
  })
  sc.effect(() => {
    list.set_viewport_h(s.list_h(s.geometry(unified)).to_double()) |> ignore
  })
}

///|
/// Choosing a row of the 100k list, by pointer or by Return on the cursor row.
fn Workbench::pick_row(self : Workbench, index : Int32) -> Unit {
  let s = self.st()
  s.vl_selected.set(index)
  s.vl_active.set(index)
}

///|
fn var_row_key(head_id : Int64, r : Int32) -> UInt64 {
  let rid = head_id + r.to_int64()
  let h = (rid.reinterpret_as_uint64() ^ 0x5033_3362_1122_3344UL) *
    0x9E37_79B9_7F4A_7C15UL
  if h == 0UL {
    1UL
  } else {
    h
  }
}

///|
fn var_row_content(row : Int32, rid : Int64) -> (String, String) {
  match (rid.reinterpret_as_uint64() % 8UL).to_int() {
    0 =>
      (
        "[短讯]",
        "紧凑单行消息 · id=\{rid} · 自然测量高度 ~38pt",
      )
    1 =>
      (
        "[对话]",
        "你好 NativeBit 🚀 这是一条双行中英混排消息（id=\{rid}），用于测试 CoreText 自动换行与 1/64-pt 精确前缀和。",
      )
    2 =>
      (
        "[长文]", "P3.3b 稀疏顺序统计 AVL 索引仅对实测行分配节点，未测行不占内存。\n点击上方「+20顶」会在列表头部插入 20 条不同高度消息，并通过 VarListEditLog::Splice 保持当前视口 0 px 视觉漂移；点击「+10万」则在 O(1) 时间内瞬间追加十万行。",
      )
    3 => ("[系统]", "── 系统分割线 · id=\{rid} · 34pt ──")
    4 =>
      (
        "[代码]",
        "let idx = VarHeightIndex::new(0, initial_est_pt=72.0)\nidx.push(100_000) // O(1), 0 nodes\nlet _ = idx.set_measured(99_999, 128.0) // O(log M), 1 node\nlet r = idx.row_at_y(scroll_y) // exact 1/64-pt\n// id=\{rid} · 多行代码块示例",
      )
    5 =>
      (
        "[摘要]",
        "✨ 摘要卡片（id=\{rid}）：支持 TopAnchor 与 BottomAnchor（4pt 滞回）两种锚定策略。\n在「锚:底」模式下滚到底部后点击「+50尾」会自动贴底跟随；向上回滚离开底部则保持阅读位置不动。",
      )
    6 =>
      (
        "[报告]",
        "诊断卡片 #\{row}（稳定内容键 id=\{rid}）\n• 阶段 1：FrameArena 保持 0 新增列，web_preview.wasm 仅 +87 B（484 funcs / 0 imports）\n• 阶段 2：每帧最多 2 轮有界像素超扫收敛，欠收敛自动通过 needs_tick 续跑\n• 阶段 3：支持键盘 Up/Down/PageUp/PageDown/Home/End 按实际可变行高翻页\n• 阶段 4：audit_scene_ext 校验实测行高与索引偏差 ≤ 0.5pt，零硬错误零告警",
      )
    _ =>
      (
        "[锚点]",
        "提示（id=\{rid}）：滚到任意位置后反复点「+20顶」，观察本行稳稳停在原处不跳动。",
      )
  }
}

///|
fn Workbench::var_button(
  self : Workbench,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  name : String,
  label : () -> String,
  accent : () -> Bool,
  run : () -> Unit,
) -> Unit {
  self.button(sc, Some(parent), wb_key(name), label, accent, run) |> ignore
}

///|
fn Workbench::var_prepend(self : Workbench, n : Int32) -> Unit {
  let s = self.st()
  let c = if n > 0 { n } else { 0 }
  s.var_vl_total.update(t => t + c)
  s.var_vl_head_id.update(h => h - c.to_int64())
  if s.var_vl_active.peek() >= 0 {
    s.var_vl_active.update(a => a + c)
  }
  s.var_vl_edit_log.update(log => log.push(Splice(0, 0, c)))
}

///|
fn Workbench::var_append(self : Workbench, n : Int32) -> Unit {
  let s = self.st()
  let c = if n > 0 { n } else { 0 }
  s.var_vl_total.update(t => t + c)
  s.var_vl_edit_log.update(log => log.push(Append(c)))
}

///|
fn Workbench::var_jump(self : Workbench, bottom : Bool) -> Unit {
  let s = self.st()
  let total = s.var_vl_total.peek()
  self.var_activate(if bottom && total > 0 { total - 1 } else { 0 })
  if s.var_list.val is Some(list) {
    list.scroll_to(if bottom { 1.0e12 } else { 0.0 })
  }
}

///|
/// Activates row `index` in the app and the list. The list moves its own active row through
/// structural edits, so an edit only shifts `var_vl_active` and never reveals.
fn Workbench::var_activate(self : Workbench, index : Int32) -> Unit {
  let s = self.st()
  s.var_vl_active.set(index)
  if s.var_list.val is Some(list) {
    list.set_active_row(index) |> ignore
  }
}

///|
fn Workbench::build_var_pane(
  self : Workbench,
  sc : @signal.Scope,
  pane : @signal.NodeHandle,
) -> Unit {
  let s = self.st()
  let carry : Ref[(Int32, Double)?] = Ref(None)
  let header = self.new_box(sc, pane, wb_key("wb-var-left-header"), () => {
    ..@engine.LayoutStyle::default()
    .with_w(Pct(100.0))
    .with_h(Pt(s.left_hdr_h())),
    flex_shrink: 0.0,
    gap: 6.0,
  })
  let title = self.new_box(sc, header, wb_key("wb-var-hdr-title"), () => {
    ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pt(24.0)),
    direction: Row,
    align_items: Center,
    justify_content: SpaceBetween,
  })
  self.label(
    sc,
    title,
    () => {
      let (ws, we) = s.var_vl_window.get()
      "可变高列表 (\{s.var_vl_total.get()} 行 · 窗口 \{ws}..\{we})"
    },
    12.5,
    p => p.text_primary,
    layout=clip_text,
  )
  |> ignore
  self.label(sc, title, () => "选中 #\{s.var_vl_active.get()}", 11.5, p => {
    p.text_muted
  })
  |> ignore
  let actions = self.new_box(sc, header, wb_key("wb-var-hdr-actions"), () => {
    ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pt(28.0)),
    direction: Row,
    gap: 5.0,
    align_items: Center,
  })
  let no = () => false
  self.var_button(sc, actions, "wb-var-prepend", () => "+20顶", no, () => {
    self.var_prepend(20)
  })
  self.var_button(sc, actions, "wb-var-append50", () => "+50尾", no, () => {
    self.var_append(50)
  })
  self.var_button(sc, actions, "wb-var-append100k", () => "+10万", no, () => {
    self.var_append(100_000)
  })
  self.var_button(
    sc,
    actions,
    "wb-var-anchor",
    () => {
      match s.var_vl_anchor.get() {
        TopAnchor => "锚:顶"
        BottomAnchor => "锚:底"
      }
    },
    () => s.var_vl_anchor.get() is BottomAnchor,
    () => {
      // The list takes its anchor mode at mount: the new one opens where this one shows.
      carry.val = s.var_list.val.map(l => l.anchor())
      s.var_vl_anchor.update(m => {
        match m {
          TopAnchor => BottomAnchor
          BottomAnchor => TopAnchor
        }
      })
    },
  )
  self.var_button(sc, actions, "wb-var-top", () => "顶", no, () => {
    self.var_jump(false)
  })
  self.var_button(sc, actions, "wb-var-bot", () => "底", no, () => {
    self.var_jump(true)
  })
  @signal.for_each_in(
    sc,
    pane,
    () => [if s.var_vl_anchor.get() is BottomAnchor { 2UL } else { 1UL }],
    (lsc, _) => {
      let holder = self.make_box(lsc, 0UL, () => {
        ..@engine.LayoutStyle::default().with_w(Pct(100.0)),
        flex_shrink: 0.0,
      })
      self.mount_var_list_in(lsc, holder, carry)
      holder
    },
  )
}

///|
/// The variable-height list in `holder`, in the current anchor mode, opening at `carry`'s
/// anchor when a mode switch left one.
fn Workbench::mount_var_list_in(
  self : Workbench,
  sc : @signal.Scope,
  holder : @signal.NodeHandle,
  carry : Ref[(Int32, Double)?],
) -> Unit {
  let s = self.st()
  let unified = self.unified_titlebar
  let list = @signal.mount_var_list(
    self.ext,
    sc,
    holder,
    wb_var_vl_key,
    viewport_h=s.list_h(s.geometry(unified)).to_double(),
    () => s.var_vl_total.get(),
    (rsc, row, index) => self.build_var_row(rsc, row, index),
    edit_log=() => s.var_vl_edit_log.get(),
    initial_est_pt=72.0,
    overscan_pt=280.0,
    anchor_mode=s.var_vl_anchor.peek(),
    row_key=r => var_row_key(s.var_vl_head_id.peek(), r),
  )
  s.var_list.val = Some(list)
  // A mode switch mounts the next list before this one goes.
  sc.on_cleanup(() => {
    if s.var_list.val is Some(l) && physical_equal(l, list) {
      s.var_list.val = None
    }
  })
  list.set_active_row(s.var_vl_active.peek()) |> ignore
  if carry.val is Some((row, off)) {
    carry.val = None
    list.restore_anchor(row, off)
  }
  let node = list.node()
  node.bind_control_flags(() => {
    @engine.ctrl_focusable | @engine.ctrl_virtual_list
  })
  node.bind_style_deltas(() => {
    [
      {
        mask: @engine.StateMask::focus_visible(),
        patch: @engine.patch().outline(
          2.0,
          s.ui.palette.get().focus_ring,
          offset_pt=1.0,
        ),
      },
    ]
  })
  let nav = (k : UInt32) => {
    if list.handle_key(@signal.KeyInput::key(k)) {
      s.var_vl_active.set(list.active_row())
    }
  }
  let keys = [
    @engine.vk_down, @engine.vk_up, @engine.vk_page_down, @engine.vk_page_up, @engine.vk_home,
    @engine.vk_end,
  ]
  self
  .driver()
  .on_keys(node, () => keys.map(k => (@engine.chord_key(0U, k), () => nav(k))))
  |> ignore
  sc.effect(() => {
    list.set_viewport_h(s.list_h(s.geometry(unified)).to_double()) |> ignore
  })
  // The window the list mounted is shown from the frame after it was accepted.
  self.ext.attach(
    @signal.ExtPart::new(on_submit=res => {
      if res is Accepted {
        let w = list.window()
        if w != s.var_vl_window.peek() {
          self.driver().invoke_app(() => s.var_vl_window.set(w))
        }
      }
    }),
    owner=sc,
  )
}

///|
fn Workbench::build_var_row(
  self : Workbench,
  sc : @signal.Scope,
  row : @signal.NodeHandle,
  index : Int32,
) -> Unit {
  let s = self.st()
  let rid = s.var_vl_head_id.peek() + index.to_int64()
  // A row keyed by content keeps its node across a prepend: its position is read live.
  let at = () => (rid - s.var_vl_head_id.get()).to_int()
  let badge = var_row_content(index, rid).0
  let active = () => s.var_vl_active.get() == at()
  // The row keeps its content's height: a shrinking row would measure as the list's height
  // shared out, and the list would mount every row.
  row.bind_layout(() => {
    ..pad_all(@engine.LayoutStyle::default().with_w(Pct(100.0)), 3.0),
    direction: Column,
    align_items: Stretch,
    flex_grow: 0.0,
    flex_shrink: 0.0,
  })
  let card = self.new_box(sc, row, 0UL, () => {
    ..pad_all(@engine.LayoutStyle::default().with_w(Pct(100.0)), 7.0),
    gap: 3.0,
    border_width: 1.0,
  })
  card.bind_paint(() => {
    let p = s.ui.palette.get()
    Some({
      ..@engine.PaintStyle::default(),
      bg: if active() {
        p.bg_selected
      } else if at() % 2 == 0 {
        p.bg_input
      } else {
        p.bg_surface
      },
      border_color: p.border,
      radius: @nb.Corners::all(8.0),
    })
  })
  self.driver().on_action(card, () => self.var_activate(at())) |> ignore
  self.label(
    sc,
    card,
    () => {
      if active() {
        "▸ #\{at()} \{badge}  id=\{rid}"
      } else {
        "  #\{at()} \{badge}  id=\{rid}"
      }
    },
    11.0,
    p => if active() { @nb.Color::rgb(225, 235, 255) } else { p.text_muted },
    layout=clip_text,
  )
  |> ignore
  self.label(
    sc,
    card,
    () => var_row_content(at(), rid).1,
    12.0,
    p => if active() { @nb.Color::rgb(255, 255, 255) } else { p.text_primary },
    wrap=true,
  )
  |> ignore
}

///|
fn Workbench::make_left_pane(
  self : Workbench,
  sc : @signal.Scope,
) -> @signal.NodeHandle {
  let s = self.st()
  let unified = self.unified_titlebar
  let pane = self.make_box(
    sc,
    wb_key("wb-left-pane"),
    () => {
      let g = s.geometry(unified)
      {
        ..pad_all(
          @engine.LayoutStyle::default()
          .with_w(Pt(g.left_w))
          .with_h(Pt(g.left_h)),
          left_pad,
        ),
        flex_shrink: 0.0,
        gap: left_gap,
        border_width: left_border,
        overflow: Clip,
      }
    },
    paint=card_paint(12.0),
    clip_rounded=true,
  )
  @signal.for_each_in(
    sc,
    pane,
    () => [if s.var_vl_mode.get() { wb_var_vl_key } else { wb_vl_key }],
    (lsc, key) => {
      let holder = self.make_box(lsc, 0UL, () => {
        ..@engine.LayoutStyle::default().with_w(Pct(100.0)),
        flex_grow: 1.0,
        gap: left_gap,
      })
      if key == wb_var_vl_key {
        self.build_var_pane(lsc, holder)
      } else {
        self.build_fixed_pane(lsc, holder)
      }
      holder
    },
  )
  pane
}

///|
fn Workbench::build_editor_pane(
  self : Workbench,
  sc : @signal.Scope,
  pane : @signal.NodeHandle,
) -> Unit {
  let s = self.st()
  let unified = self.unified_titlebar
  let d = self.driver()
  let palette_key = @widgets.shortcut_label(
    self.shortcuts(),
    wb_cmd_open_palette,
  )
  let search_card = self.new_box(
    sc,
    pane,
    wb_key("wb-search-card"),
    () => {
      ..pad_all(
        @engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pt(84.0)),
        10.0,
      ),
      flex_shrink: 0.0,
      border_width: 1.0,
      gap: 4.0,
      overflow: Clip,
    },
    paint=card_paint(12.0),
    clip_rounded=true,
  )
  self.label(
    sc,
    search_card,
    () => {
      let last = s.last_search.get()
      if last.length() > 0 {
        "单行输入 · Return 提交成功：「\{last}」"
      } else {
        "单行输入 · 中文 IME / Return 提交 / \{palette_key} 命令面板"
      }
    },
    12.0,
    p => p.text_muted,
    layout=clip_text_fixed,
  )
  |> ignore
  s.ui.text_input(
    sc,
    search_card,
    wb_search_key,
    s.search,
    label="单行输入",
    show_label=false,
    show_clear=true,
    input_h=36.0,
    on_submit=text => s.last_search.set(text),
    layout=l => { ..l.with_w(Pct(100.0)), flex_shrink: 0.0, },
  )
  |> ignore
  sc.effect(() => {
    if s.search.display().is_empty() && !s.last_search.peek().is_empty() {
      s.last_search.set("")
    }
  })
  let editor_card = self.new_box(
    sc,
    pane,
    wb_key("wb-editor-card"),
    () => {
      ..pad_all(@engine.LayoutStyle::default().with_w(Pct(100.0)), 10.0),
      flex_grow: 1.0,
      gap: 6.0,
      border_width: 1.0,
    },
    paint=card_paint(12.0),
  )
  self.label(
    sc,
    editor_card,
    () => {
      if s.geometry(unified).right_card_inner_w < 360.0 {
        "多行中文 IME 编辑器 · 组字时可滚动"
      } else {
        "多行中文 IME 编辑器 · 组字中触控板滚动不断连 · 流运行期零位移"
      }
    },
    11.5,
    p => p.text_muted,
    layout=clip_text_fixed,
  )
  |> ignore
  let text_style = () => {
    let style : @engine.TextStyle = {
      ..@engine.TextStyle::default(),
      color: s.ui.palette.get().text_primary,
    }
    style
  }
  let editor_keys = wb_editor_shortcuts_for_mod(self.primary_mod).map(k => {
    k.bind(cmd => self.execute(cmd))
  })
  let (outer, field) = d
    .mount_code_field(
      sc,
      editor_card,
      wb_editor_key,
      s.editor.buffer(),
      style=d.graph().untrack(text_style),
      layout={
        ..pad_all(@engine.LayoutStyle::default().with_w(Pct(100.0)), 8.0),
        flex_grow: 1.0,
        border_width: 1.0,
      },
      tab_inserts=true,
      on_edit_op=op => s.editor.record(op),
      keys=() => editor_keys,
    )
    .unwrap()
  outer.bind_paint(() => {
    let p = s.ui.palette.get()
    Some({
      ..@engine.PaintStyle::default(),
      bg: p.bg_input,
      border_color: p.border,
      radius: @nb.Corners::all(8.0),
    })
  })
  outer.bind_style_deltas(() => {
    [
      {
        mask: @engine.StateMask::focus_visible(),
        patch: @engine.patch().outline(
          2.0,
          s.ui.palette.get().focus_ring,
          offset_pt=2.0,
        ),
      },
    ]
  })
  let scene = d.scene()
  let field_id = field.id()
  sc.effect(() => {
    let style = text_style()
    if scene.is_valid(field_id) {
      scene.set_text_style(field_id, style) |> ignore
    }
  })
  d.set_ax_label(field, "多行中文 IME 编辑器") |> ignore
  s.editor_field.val = field_id
  // A remount mounts the new editor before this scope is disposed: clear only our own id.
  sc.on_cleanup(() => {
    if s.editor_field.val == field_id {
      s.editor_field.val = @engine.StableId::invalid()
    }
  })
  // A fixed-height stream card below both editors: stream ticks never move the fields or the
  // IME candidate window.
  @signal.show_in(
    sc,
    pane,
    () => {
      let g = s.geometry(unified)
      !g.compact && g.body_h >= 390.0
    },
    csc => {
      let c = self.make_box(
        csc,
        wb_key("wb-stream-card"),
        () => {
          ..pad_all(
            @engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pt(126.0)),
            10.0,
          ),
          flex_shrink: 0.0,
          gap: 6.0,
          border_width: 1.0,
          overflow: Clip,
        },
        paint=card_paint(12.0),
        clip_rounded=true,
      )
      self.label(
        csc,
        c,
        () => {
          "StreamGate · Replace: \{s.replace_status.get()} (#\{s.replace_count.get()}) · Append: epoch \{s.append_epoch.get()} · batches \{s.append_batches.get()} · chars \{s.append_total_chars.get()}"
        },
        11.5,
        p => p.text_primary,
        key=wb_key("wb-stream-header"),
        layout=clip_text_fixed,
      )
      |> ignore
      self.label(
        csc,
        c,
        () => s.append_log.get(),
        11.5,
        p => p.text_muted,
        wrap=true,
        key=wb_key("wb-stream-body"),
        layout={ ..clip_text, flex_grow: 1.0, },
      )
      |> ignore
      c
    },
  )
}

///|
fn Workbench::build_surface_pane(
  self : Workbench,
  sc : @signal.Scope,
  pane : @signal.NodeHandle,
) -> Unit {
  let s = self.st()
  let unified = self.unified_titlebar
  let surface_key = @widgets.shortcut_label(
    self.shortcuts(),
    wb_cmd_toggle_surface_demo,
  )
  let hdr = self.new_box(sc, pane, wb_key("wb-surface-hdr"), () => {
    ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pt(24.0)),
    direction: Row,
    flex_shrink: 0.0,
    align_items: Center,
    justify_content: SpaceBetween,
  })
  self.label(
    sc,
    hdr,
    () => {
      "P3.4 实时 Metal SurfaceQuad 演示 (NBEX kind=3 · 3-Slot 强租约环)"
    },
    13.0,
    p => p.text_primary,
    layout=clip_text,
  )
  |> ignore
  self.label(sc, hdr, () => "\{surface_key} 退出", 11.5, p => p.text_muted)
  |> ignore
  let bar1 = self.new_box(sc, pane, wb_key("wb-surface-toolbar-1"), () => {
    ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pt(26.0)),
    direction: Row,
    flex_shrink: 0.0,
    gap: 6.0,
    align_items: Center,
  })
  let no = () => false
  self.var_button(
    sc,
    bar1,
    "wb-surf-play",
    () => {
      if s.surface_playing.get() {
        "⏸ 暂停 60Hz"
      } else {
        "▶ 播放 60Hz"
      }
    },
    () => s.surface_playing.get(),
    () => s.surface_playing.update(v => !v),
  )
  self.var_button(
    sc,
    bar1,
    "wb-surf-fit",
    () => {
      match s.surface_fit.get() {
        TopLeft1to1 => "Fit: 1:1"
        Stretch => "Fit: Stretch"
        Tile => "Fit: Tile"
      }
    },
    () => s.surface_fit.get() is Stretch,
    () => {
      s.surface_fit.update(f => {
        match f {
          TopLeft1to1 => Stretch
          Stretch | Tile => TopLeft1to1
        }
      })
    },
  )
  self.var_button(
    sc,
    bar1,
    "wb-surf-alpha",
    () => {
      if s.surface_translucent.get() {
        "✓ 75%透明+圆角"
      } else {
        "75%透明+圆角"
      }
    },
    () => s.surface_translucent.get(),
    () => s.surface_translucent.update(v => !v),
  )
  self.var_button(sc, bar1, "wb-surf-destroy", () => "销毁回退", no, () => {
    s.surface_destroy_gen.update(n => n + 1)
  })
  self.var_button(sc, bar1, "wb-surf-recreate", () => "重建表面", no, () => {
    s.surface_recreate_gen.update(n => n + 1)
  })
  let bar2 = self.new_box(sc, pane, wb_key("wb-surface-toolbar-2"), () => {
    ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pt(26.0)),
    direction: Row,
    flex_shrink: 0.0,
    gap: 6.0,
    align_items: Center,
  })
  self.label(sc, bar2, () => "Resize Shared:", 11.5, p => p.text_muted)
  |> ignore
  for
    size in [
      ("wb-surf-sz-sm", 160, 90),
      ("wb-surf-sz-md", 320, 180),
      ("wb-surf-sz-lg", 480, 270),
    ] {
    let (name, w, h) = size
    self.var_button(
      sc,
      bar2,
      name,
      () => "\{w}×\{h}",
      () => s.surface_shared_size.get().0 == w,
      () => {
        s.surface_shared_size.set((w, h))
        s.surface_resize_gen.update(n => n + 1)
      },
    )
  }
  self.label(
    sc,
    pane,
    () => {
      let r = s.surface_shared_ref.get()
      let (w, h) = s.surface_shared_size.get()
      "Surface A (Shared CPU 3-Slot · straight_alpha · #\{r.id}/g\{r.gen} · \{w}×\{h} px)"
    },
    11.5,
    p => p.text_muted,
    layout=clip_text_fixed,
  )
  |> ignore
  self.surface_card(
    sc,
    pane,
    "wb-surface-shared",
    236.0,
    218.0,
    () => s.surface_shared_ref.get(),
    () => s.surface_fit.get(),
    true,
    @nb.Color::rgb(20, 32, 54),
  )
  self.label(
    sc,
    pane,
    () => {
      let r = s.surface_priv_ref.get()
      "Surface B (Private GPU 同队列零拷贝 · #\{r.id}/g\{r.gen} · 240×120 px)"
    },
    11.5,
    p => p.text_muted,
    layout=clip_text_fixed,
  )
  |> ignore
  self.surface_card(
    sc,
    pane,
    "wb-surface-priv",
    126.0,
    108.0,
    () => s.surface_priv_ref.get(),
    () => Stretch,
    false,
    @nb.Color::rgb(42, 24, 52),
  )
  self.label(
    sc,
    pane,
    () => {
      "60Hz 动画仅调用 upload_bgra8 / gpu_fill_rgba + poll_surfaces -> 0 view / 0 layout 仅重绘；1:1 模式下未覆盖区显示深蓝占位背景；点「销毁回退」验证优雅占位回退零崩溃。"
    },
    11.5,
    p => p.text_muted,
    wrap=true,
    layout={ ..clip_text, flex_grow: 1.0, },
  )
  |> ignore
  ignore(unified)
}

///|
fn Workbench::surface_card(
  self : Workbench,
  sc : @signal.Scope,
  pane : @signal.NodeHandle,
  name : String,
  card_h : Float,
  surf_h : Float,
  surface : () -> @engine.SurfaceRef,
  fit : () -> @engine.SurfaceFit,
  straight_alpha : Bool,
  placeholder : @nb.Color,
) -> Unit {
  let s = self.st()
  let unified = self.unified_titlebar
  let card = self.new_box(
    sc,
    pane,
    wb_key(name + "-box"),
    () => {
      ..pad_all(
        @engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pt(card_h)),
        8.0,
      ),
      flex_shrink: 0.0,
      border_width: 1.0,
      overflow: Clip,
    },
    clip_rounded=true,
  )
  card.bind_paint(() => {
    let p = s.ui.palette.get()
    Some({
      ..@engine.PaintStyle::default(),
      bg: p.bg_input,
      border_color: p.border,
      radius: @nb.Corners::all(16.0),
      opacity: if s.surface_translucent.get() {
        0.75
      } else {
        1.0
      },
    })
  })
  let node = self.new_box(sc, card, wb_key(name), () => {
    let w = wb_max_f(180.0, s.geometry(unified).right_card_inner_w - 20.0)
    {
      ..@engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(surf_h)),
      flex_shrink: 0.0,
    }
  })
  node.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      bg: placeholder,
      radius: @nb.Corners::all(12.0),
    })
  })
  self.ext.bind_surface(node, () => {
    Some({ surface: surface(), fit: fit(), straight_alpha, })
  })
}

///|
fn Workbench::make_right_pane(
  self : Workbench,
  sc : @signal.Scope,
) -> @signal.NodeHandle {
  let s = self.st()
  let unified = self.unified_titlebar
  let pane = @signal.NodeHandle::box(
    sc,
    self.driver().scene(),
    wb_key("wb-right-pane"),
  )
  pane.bind_layout(() => {
    let g = s.geometry(unified)
    let base = @engine.LayoutStyle::default()
      .with_w(Pt(g.right_w))
      .with_h(Pt(g.right_h))
    if s.surface_demo_mode.get() {
      {
        ..pad_all(base, 12.0),
        flex_grow: 1.0,
        gap: 10.0,
        border_width: 1.0,
        overflow: Clip,
      }
    } else {
      { ..base, flex_grow: 1.0, gap: 10.0, overflow: Clip, }
    }
  })
  pane.bind_paint(() => {
    if s.surface_demo_mode.get() {
      Some(card_paint(12.0)(s.ui.palette.get()))
    } else {
      None
    }
  })
  pane.bind_control_flags(() => {
    if s.surface_demo_mode.get() {
      @engine.ctrl_clip_rounded
    } else {
      0U
    }
  })
  @signal.for_each_in(
    sc,
    pane,
    () => [if s.surface_demo_mode.get() { 2UL } else { 1UL }],
    (psc, mode) => {
      let holder = self.make_box(psc, 0UL, () => {
        ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pct(100.0)),
        flex_grow: 1.0,
        gap: 10.0,
        overflow: Clip,
      })
      if mode == 2UL {
        self.build_surface_pane(psc, holder)
      } else {
        self.build_editor_pane(psc, holder)
      }
      holder
    },
  )
  pane
}

///|
fn Workbench::build_body(
  self : Workbench,
  sc : @signal.Scope,
  root : @signal.NodeHandle,
) -> Unit {
  let s = self.st()
  let unified = self.unified_titlebar
  let body = s.ui.responsive_stack(
    sc,
    root,
    breakpoint=compact_width,
    gap=pane_gap,
    key=wb_key("wb-body"),
    layout=style => {
      let g = s.geometry(unified)
      {
        ..pad_all(
          style.with_w(Pct(100.0)).with_h(Pt(g.body_h + body_pad * 2.0)),
          body_pad,
        ),
        overflow: Clip,
      }
    },
  )
  // Reorder the two persistent panes instead of remounting `wb-body` across
  // compact <-> wide resizes, so the editor keeps its StableId and active IME.
  @signal.for_each_in(
    sc,
    body,
    () => if s.geometry(unified).compact { [2UL, 1UL] } else { [1UL, 2UL] },
    (psc, pane_id) => {
      if pane_id == 1UL {
        self.make_left_pane(psc)
      } else {
        self.make_right_pane(psc)
      }
    },
  )
}

///|
fn Workbench::build(
  self : Workbench,
  owner : @signal.Scope,
  root : @signal.NodeHandle,
) -> Unit {
  let d = self.host.driver()
  let primary = if self.primary_mod == @engine.mod_ctrl {
    "Ctrl"
  } else {
    "Cmd"
  }
  let ui = @widgets.Ui::new(d, owner, palette=@widgets.Palette::dark())
  let s : State = {
    ui,
    bar: owner.signal(self.initial_bar),
    dark: owner.signal(true),
    total_rows: 100_000,
    vl_active: owner.signal(0),
    vl_selected: owner.signal(-1),
    jump_row: owner.signal(0),
    var_vl_mode: owner.signal(self.start_var_vl),
    var_vl_total: owner.signal(2_000),
    var_vl_head_id: owner.signal(0L),
    var_vl_window: owner.signal((0, 24)),
    var_vl_edit_log: owner.signal(@engine.VarListEditLog::empty()),
    var_vl_anchor: owner.signal(TopAnchor),
    var_vl_active: owner.signal(0),
    var_list: Ref(None),
    surface_demo_mode: owner.signal(self.start_surface_demo),
    surface_shared_ref: owner.signal(self.initial_surface),
    surface_priv_ref: owner.signal(@engine.SurfaceRef::invalid()),
    surface_playing: owner.signal(true),
    surface_fit: owner.signal(TopLeft1to1),
    surface_translucent: owner.signal(false),
    surface_shared_size: owner.signal((320, 180)),
    surface_resize_gen: owner.signal(0),
    surface_destroy_gen: owner.signal(0),
    surface_recreate_gen: owner.signal(0),
    search: @signal.TextBuffer::new(owner, initial="搜索或输入命令 🚀"),
    last_search: owner.signal(""),
    editor: @widgets.CodeEditor::new(d, owner, wb_editor_text(primary)),
    palette: owner.signal(@widgets.CommandPaletteModel::closed()),
    menu: owner.signal(@widgets.MenuModel::closed()),
    last_command: owner.signal(0U),
    streams_on: owner.signal(false),
    replace_status: owner.signal("idle (0 updates)"),
    replace_count: owner.signal(0),
    append_log: owner.signal(
      "StreamGate idle — 点击顶部「启动流」注入高频 Append/Replace 突发流",
    ),
    append_epoch: owner.signal(0UL),
    append_batches: owner.signal(0),
    append_total_chars: owner.signal(0),
    append_saw_gap: owner.signal(false),
    peer2_gen: owner.signal(0),
    inspector_gen: owner.signal(0),
    menu_rev: Ref(1UL),
    editor_field: Ref(@engine.StableId::invalid()),
  }
  self.state = Some(s)
  owner.effect(() => {
    ui.set_palette(
      if s.dark.get() {
        @widgets.Palette::dark()
      } else {
        @widgets.Palette::light()
      },
    )
  })
  // The host's appearance drives the theme; the driver starts on the workbench's dark theme.
  owner.effect(() => s.dark.set(d.dark_appearance()))
  self.replace_stream = self.work.bind_replace(owner, wb_stream_replace_id, payload => {
    s.replace_status.set(payload)
    s.replace_count.update(n => n + 1)
  })
  self.append_stream = self.work.bind_append(owner, wb_stream_append_id, batch => {
    s.append(batch)
  })
  if self.stream_clock is Some(now) {
    self.work.on_frame(owner, () => s.streams_on.peek(), () => {
      self.pump_streams(now())
    })
    |> ignore
  }
  root.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pct(100.0)),
    overflow: Clip,
  })
  root.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), bg: ui.palette.get().bg_surface, })
  })
  let shortcuts = self.shortcuts()
  let extra = [
    (
      @engine.chord_char(@engine.mod_meta | @engine.mod_shift, 'P'),
      () => s.peer2_gen.update(n => n + 1),
    ),
    (
      @engine.chord_char(@engine.mod_meta | @engine.mod_alt, 'I'),
      () => s.inspector_gen.update(n => n + 1),
    ),
  ]
  d.on_keys(root, () => {
    let out = shortcuts.map(k => k.bind(cmd => self.execute(cmd)))
    out.append(extra)
    out
  })
  |> ignore
  d.on_context_menu_with_seq(root, (x, y, seq) => {
    s.menu_rev.val = s.menu_rev.val + 1UL
    let snap = wb_context_menu_snapshot(1000UL + s.menu_rev.val, s.dark.peek())
    let bytes = @menu_codec.encode_menu_snapshot(snap) catch { _ => return }
    d.request_context_menu(bytes, x, y, trigger_seq_id=seq) |> ignore
  })
  |> ignore
  self.build_titlebar(owner, root)
  self.build_body(owner, root)
  ui.menu(
    owner,
    s.menu,
    self.menu_items(),
    cmd => self.execute(cmd),
    anchor_key=wb_menu_anchor_key,
    placement=BottomEnd,
    width=220.0,
  )
  ui.command_palette(
    owner,
    wb_palette_id,
    s.palette,
    () => wb_commands_with_shortcuts(shortcuts),
    cmd => self.execute(cmd),
    title=() => "NativeBit 命令面板",
    width=wb_min_f(460.0, s.geometry(self.unified_titlebar).inner_w),
    visible_rows=7,
  )
  |> ignore
}
