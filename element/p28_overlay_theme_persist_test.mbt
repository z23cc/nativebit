///|
struct P28Theme {
  bg : @nb.Color
  card : @nb.Color
  fg : @nb.Color
  hover : @nb.Color
}

///|
fn p28_theme_dark() -> P28Theme {
  {
    bg: @nb.Color::rgb(15, 23, 42),
    card: @nb.Color::rgb(30, 41, 59),
    fg: @nb.Color::rgb(241, 245, 249),
    hover: @nb.Color::rgb(51, 65, 85),
  }
}

///|
fn p28_theme_light() -> P28Theme {
  {
    bg: @nb.Color::rgb(248, 250, 252),
    card: @nb.Color::rgb(255, 255, 255),
    fg: @nb.Color::rgb(15, 23, 42),
    hover: @nb.Color::rgb(226, 232, 240),
  }
}

///|
struct P28State {
  dark : Bool
  main_clicks : Int32
  modal_clicks : Int32
  main_cmds : Int32
  dismiss_log : Array[(String, @element.DismissReason)]
  modal_phase : @element.OverlayPhase?
  popover_open : Bool
  submenu_open : Bool
  show_anchor : Bool
  popover_drag_dx : Float
  popover_drag_dy : Float
  popover_tall : Bool
  query : @engine.TextEditState
  vl_total : Int32
  vl_bucket : Int32
  vl_row_h : Double
  dup_key_mode : Bool
}

///|
enum P28Msg {
  P28ToggleTheme
  P28MainClick
  P28ModalClick
  P28MainCmd
  P28OpenModal
  P28SetModalPhase(@element.OverlayPhase?)
  P28SetPopover(Bool)
  P28SetShowAnchor(Bool)
  P28SetDrag(Float, Float)
  P28SetPopoverTall(Bool)
  P28Dismiss(String, @element.DismissReason)
  P28EditQuery(@engine.TextEditState)
  P28SetVlBucket(Int32)
  P28SetVlTotal(Int32)
}

///|
fn p28_init_state() -> P28State {
  {
    dark: true,
    main_clicks: 0,
    modal_clicks: 0,
    main_cmds: 0,
    dismiss_log: [],
    modal_phase: None,
    popover_open: false,
    submenu_open: false,
    show_anchor: true,
    popover_drag_dx: 0.0,
    popover_drag_dy: 0.0,
    popover_tall: false,
    query: @engine.TextEditState::new(text="hello"),
    vl_total: 100_000,
    vl_bucket: 0,
    vl_row_h: 20.0,
    dup_key_mode: false,
  }
}

///|
fn p28_key(
  keycode : UInt32,
  mods : UInt32,
  unmod~ : String = "",
  session~ : UInt32 = 0U,
  seq~ : UInt64 = 0UL,
  interps~ : Array[@engine.KeyInterp] = [],
) -> @engine.HostEvent {
  Key(
    1U,
    1000UL,
    keycode,
    mods,
    Down,
    false,
    false,
    session,
    seq,
    unmod,
    interps,
  )
}

///|
fn make_p28_app() -> @element.App[P28State, P28Msg] {
  let cmd_k = @engine.chord_char(@engine.mod_meta, 'k')
  let vl_key = @element.hash_key_str("p28_vl")
  let anchor_key = @element.hash_key_str("p28_anchor")
  let menu_id = @element.hash_key_str("p28_menu")
  let sub_id = @element.hash_key_str("p28_submenu")
  let modal_id = @element.hash_key_str("p28_modal")
  {
    update: fn(s, msg) {
      match msg {
        P28ToggleTheme => { ..s, dark: !s.dark, }
        P28MainClick => { ..s, main_clicks: s.main_clicks + 1, }
        P28ModalClick => { ..s, modal_clicks: s.modal_clicks + 1, }
        P28MainCmd => { ..s, main_cmds: s.main_cmds + 1, }
        P28OpenModal => { ..s, modal_phase: Some(Open), }
        P28SetModalPhase(p) => { ..s, modal_phase: p, }
        P28SetPopover(b) => { ..s, popover_open: b, }
        P28SetShowAnchor(b) => { ..s, show_anchor: b, }
        P28SetDrag(dx, dy) => { ..s, popover_drag_dx: dx, popover_drag_dy: dy, }
        P28SetPopoverTall(b) => { ..s, popover_tall: b, }
        P28Dismiss(who, reason) => {
          let next = s.dismiss_log.copy()
          next.push((who, reason))
          if who == "modal" {
            { ..s, dismiss_log: next, modal_phase: None, }
          } else if who == "submenu" {
            { ..s, dismiss_log: next, submenu_open: false, }
          } else if who == "menu" {
            {
              ..s,
              dismiss_log: next,
              popover_open: false,
              submenu_open: false,
            }
          } else {
            { ..s, dismiss_log: next, }
          }
        }
        P28EditQuery(es) => { ..s, query: es, }
        P28SetVlBucket(b) => { ..s, vl_bucket: b, }
        P28SetVlTotal(n) => { ..s, vl_total: n, }
      }
    },
    view: fn(s) {
      let th = if s.dark { p28_theme_dark() } else { p28_theme_light() }
      let main_btn = @element.div()
        .key_str("p28_main_btn")
        .w_pt(100.0)
        .h_pt(32.0)
        .bg(th.card)
        .hover_bg(th.hover)
        .focusable()
        .on_click(P28MainClick)
        .child(@element.text("Main", color=th.fg))

      let scroll_panel_kids : Array[@element.Element[P28Msg]] = [
        @element.div()
        .key_str("p28_spacer_top")
        .w_pt(120.0)
        .h_pt(80.0)
        .flex_shrink(0.0),
      ]
      if s.show_anchor {
        scroll_panel_kids.push(
          @element.div()
          .key(anchor_key)
          .w_pt(80.0)
          .h_pt(24.0)
          .flex_shrink(0.0)
          .bg(th.card)
          .child(@element.text("Anchor", color=th.fg)),
        )
      }
      scroll_panel_kids.push(
        @element.div()
        .key_str("p28_spacer_bot")
        .w_pt(120.0)
        .h_pt(260.0)
        .flex_shrink(0.0),
      )
      let scroll_panel = @element.div()
        .key_str("p28_plain_scroll")
        .col()
        .w_pt(160.0)
        .h_pt(120.0)
        .overflow(Clip)
        .children(scroll_panel_kids)

      let ti = @element.text_input(
          s.query,
          fn(es) { P28EditQuery(es) },
          size_pt=14.0,
          color=th.fg,
          multiline=false,
        )
        .key_str("p28_input")
        .w_pt(180.0)
        .h_pt(32.0)
        .padding(4.0)
        .bg(th.card)

      let vl = @element.virtual_list(
        vl_key,
        s.vl_total,
        s.vl_row_h,
        100.0,
        s.vl_bucket,
        fn(b) { P28SetVlBucket(b) },
        fn(row) {
          @element.div()
          .w_pt(180.0)
          .h_pt(Float::from_double(s.vl_row_h))
          .bg(th.card)
          .child(@element.text("Row \{row}", color=th.fg))
        },
      )

      let main_kids : Array[@element.Element[P28Msg]] = [
        main_btn, scroll_panel, ti, vl,
      ]
      if s.dup_key_mode {
        main_kids.push(
          @element.div().key_str("p28_plain_scroll").w_pt(10.0).h_pt(10.0),
        )
      }
      let main_tree = @element.div()
        .key_str("p28_main_root")
        .col()
        .w_pt(400.0)
        .h_pt(320.0)
        .bg(th.bg)
        .keymap([(cmd_k, 1U)], fn(_) { P28MainCmd })
        .children(main_kids)

      let layers : Array[@element.OverlayEntry[P28Msg]] = []
      if s.popover_open {
        let pop_h : Float = if s.popover_tall { 500.0 } else { 60.0 }
        let pop_content = @element.div()
          .key_str("p28_menu_body")
          .col()
          .w_pt(120.0)
          .h_pt(pop_h)
          .overflow(Clip)
          .bg(th.card)
          .child(@element.text("Menu", color=th.fg))
        layers.push(
          @element.overlay_entry(
            menu_id,
            pop_content,
            dismiss_on_outside=true,
            anchor_key~,
            placement=BottomStart,
            gap_pt=4.0,
            margin_pt=8.0,
            drag_dx=s.popover_drag_dx,
            drag_dy=s.popover_drag_dy,
            on_dismiss=fn(r) { P28Dismiss("menu", r) },
          ),
        )
      }
      if s.submenu_open {
        let sub_content = @element.div()
          .key_str("p28_sub_body")
          .w_pt(90.0)
          .h_pt(50.0)
          .bg(th.card)
          .child(@element.text("Sub", color=th.fg))
        layers.push(
          @element.overlay_entry(
            sub_id,
            sub_content,
            dismiss_on_outside=true,
            logical_parent_id=menu_id,
            anchor_key=menu_id,
            placement=RightStart,
            gap_pt=4.0,
            margin_pt=8.0,
            on_dismiss=fn(r) { P28Dismiss("submenu", r) },
          ),
        )
      }
      match s.modal_phase {
        Some(phase) => {
          let modal_btn = @element.div()
            .key_str("p28_modal_btn")
            .w_pt(100.0)
            .h_pt(32.0)
            .bg(th.card)
            .focusable()
            .on_click(P28ModalClick)
            .child(@element.text("OK", color=th.fg))
          let modal_box = @element.div()
            .key_str("p28_modal_body")
            .col()
            .w_pt(200.0)
            .h_pt(100.0)
            .bg(th.card)
            .child(modal_btn)
          layers.push(
            @element.overlay_entry(
              modal_id,
              modal_box,
              phase~,
              modal=true,
              topmost=true,
              autofocus=true,
              restore_focus=true,
              placement=Center,
              on_dismiss=fn(r) { P28Dismiss("modal", r) },
            ),
          )
        }
        None => ()
      }
      @element.layer_stack(main_tree, layers)
    },
    on_host: fn(sig) {
      match sig {
        AppearanceChanged(_) => Some(P28ToggleTheme)
        _ => None
      }
    },
  }
}

///|
test "p28: permanent layer_stack preserves main StableId/IME/VL scroll, blocks modal_inert_below, handles Exiting & Retry" {
  let rt = @element.Runtime::new(
    make_p28_app(),
    p28_init_state(),
    400.0,
    320.0,
    1.0,
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let vl_key = @element.hash_key_str("p28_vl")

  // Frame 1: scroll VL to 1_999_000.1 and focus main_btn
  rt.request_scroll(vl_key, 0.0, 1_999_000.1)
  let _ = rt.frame_with_host([], 1000UL, shaper, host, clip, fn(_) { Accepted })
  let _ = rt.frame_with_host([p28_key(48U, 0U)], 2000UL, shaper, host, clip, fn(
    _,
  ) {
    Accepted
  })
  let main_root_before = rt.scene().layer_main_root()
  let main_btn = rt
    .scene()
    .find_unique_by_key(@element.hash_key_str("p28_main_btn"))
  let vl_id = rt.scene().find_unique_by_key(vl_key)
  assert_eq(rt.scene().focused_id(), main_btn)
  assert_eq(rt.scene().scroll_offset_d(vl_id), Some((0.0, 1_999_000.1)))

  // Open modal -> Retry first! Lower main_btn MUST NOT be clickable even during Retry window!
  rt.dispatch_msg(P28OpenModal)
  let _ = rt.frame_with_host([], 3000UL, shaper, host, clip, fn(_) { Retry })
  let _ = rt.frame_with_host(
    [
      Pointer(1U, 3100UL, 1U, Down, Primary, 0U, 20.0, 16.0),
      Pointer(1U, 3110UL, 1U, Up, Primary, 0U, 20.0, 16.0),
    ],
    3110UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().main_clicks, 0)
  // AutoFocus moved focus into modal_btn; audit #5 dual-path Pass with 0 Hard!
  let modal_btn = rt
    .scene()
    .find_unique_by_key(@element.hash_key_str("p28_modal_btn"))
  assert_eq(rt.scene().focused_id(), modal_btn)
  let rep = rt.audit_last_accepted()
  assert_eq(rep.stale, false)
  assert_true(rep.overlay_status is Pass)
  assert_eq(rep.hard_count(), 0)

  // Keyboard Cmd+K on main MUST be blocked while modal is Open!
  let _ = rt.frame_with_host(
    [p28_key(40U, @engine.mod_meta, unmod="k")],
    4000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().main_cmds, 0)

  // Transition modal Open -> Exiting: immediately leaves interaction & restores focus to main_btn!
  rt.dispatch_msg(P28SetModalPhase(Some(Exiting)))
  let _ = rt.frame_with_host([], 5000UL, shaper, host, clip, fn(_) { Accepted })
  assert_eq(rt.scene().inert_floor(), 0)
  assert_eq(rt.scene().focused_id(), main_btn)
  let rep_exit = rt.audit_last_accepted()
  assert_true(rep_exit.overlay_status is Pass)
  assert_eq(rep_exit.hard_count(), 0)

  // Remove modal completely -> main_root StableId & VL scroll 1_999_000.1 untouched!
  rt.dispatch_msg(P28SetModalPhase(None))
  let _ = rt.frame_with_host([], 6000UL, shaper, host, clip, fn(_) { Accepted })
  assert_eq(rt.scene().layer_main_root(), main_root_before)
  assert_eq(rt.scene().scroll_offset_d(vl_id), Some((0.0, 1_999_000.1)))
}

///|
test "p28: anchored popover tracks scroll, excludes anchor & logical submenu from OutsideClick, Cancel topmost-only, AnchorLost once, Drag & max_main" {
  let rt = @element.Runtime::new(
    make_p28_app(),
    { ..p28_init_state(), popover_open: true, submenu_open: true, },
    400.0,
    320.0,
    1.0,
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let menu_id = @element.hash_key_str("p28_menu")
  let sub_id = @element.hash_key_str("p28_submenu")
  let scroll_key = @element.hash_key_str("p28_plain_scroll")

  let _ = rt.frame_with_host([], 1000UL, shaper, host, clip, fn(_) { Accepted })
  let menu_slot = rt.scene().find_unique_by_key(menu_id)
  let sub_slot = rt.scene().find_unique_by_key(sub_id)
  let menu_r0 = rt.scene().abs_rect(menu_slot).unwrap()
  let sub_r0 = rt.scene().abs_rect(sub_slot).unwrap()
  // Anchor starts at x=0, y = 32 (main_btn) + 80 (spacer) = 112, h=24 -> bottom=136 + gap 4 = 140
  // Cross-axis clamped to margin_pt=8.0 -> menu.x=8.0, submenu RightStart = 8 + 120 + 4 = 132.0
  assert_eq(menu_r0.x, 8.0)
  assert_eq(menu_r0.y, 140.0)
  assert_eq(sub_r0.x, 132.0)

  // Scroll plain scroll container by +20pt -> popover moves up by 20pt in the SAME frame!
  rt.request_scroll(scroll_key, 0.0, 20.0)
  let _ = rt.frame_with_host([], 2000UL, shaper, host, clip, fn(_) { Accepted })
  let menu_r1 = rt.scene().abs_rect(menu_slot).unwrap()
  assert_eq(menu_r1.y, 120.0)

  // Clicking inside logical child submenu MUST NOT dismiss parent menu!
  let sub_r1 = rt.scene().abs_rect(sub_slot).unwrap()
  let _ = rt.frame_with_host(
    [
      Pointer(
        1U,
        2100UL,
        1U,
        Down,
        Primary,
        0U,
        sub_r1.x + 10.0,
        sub_r1.y + 10.0,
      ),
      Pointer(1U, 2110UL, 1U, Up, Primary, 0U, sub_r1.x + 10.0, sub_r1.y + 10.0),
    ],
    2110UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_true(rt.state().popover_open)
  assert_true(rt.state().submenu_open)

  // Cancel (Esc) dismisses ONLY the topmost layer (submenu), keeping parent menu open!
  let _ = rt.frame_with_host([p28_key(53U, 0U)], 2200UL, shaper, host, clip, fn(
    _,
  ) {
    Accepted
  })
  assert_true(rt.state().popover_open)
  assert_false(rt.state().submenu_open)

  // Clicking inside menu's anchor rect MUST NOT trigger OutsideClick!
  let anchor_r = rt
    .scene()
    .abs_rect(
      rt.scene().find_unique_by_key(@element.hash_key_str("p28_anchor")),
    )
    .unwrap()
  let _ = rt.frame_with_host(
    [
      Pointer(
        1U,
        2300UL,
        2U,
        Down,
        Primary,
        0U,
        anchor_r.x + 5.0,
        anchor_r.y + 5.0,
      ),
      Pointer(
        1U,
        2310UL,
        2U,
        Up,
        Primary,
        0U,
        anchor_r.x + 5.0,
        anchor_r.y + 5.0,
      ),
    ],
    2310UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_true(rt.state().popover_open)

  // Drag offset clamps strictly inside viewport; oversized popover runs Pass #2 within viewport!
  rt.dispatch_msg(P28SetDrag(999.0, -999.0))
  rt.dispatch_msg(P28SetPopoverTall(true))
  let _ = rt.frame_with_host([], 2400UL, shaper, host, clip, fn(_) { Accepted })
  let dragged_r = rt.scene().abs_rect(menu_slot).unwrap()
  assert_true(dragged_r.x >= 8.0 && dragged_r.x + dragged_r.w <= 392.0)
  assert_true(dragged_r.y >= 8.0 && dragged_r.y + dragged_r.h <= 312.0)

  // Clicking outside (on main_btn at 20,16) consumes the ENTIRE seq -> OutsideClick dismisses menu,
  // and main_btn behind MUST NOT receive click!
  rt.dispatch_msg(P28SetDrag(0.0, 0.0))
  rt.dispatch_msg(P28SetPopoverTall(false))
  let _ = rt.frame_with_host([], 2500UL, shaper, host, clip, fn(_) { Accepted })
  let _ = rt.frame_with_host(
    [
      Pointer(1U, 2600UL, 3U, Down, Primary, 0U, 20.0, 16.0),
      Pointer(1U, 2610UL, 3U, Move, Primary, 0U, 20.0, 16.0),
      Pointer(1U, 2620UL, 3U, Up, Primary, 0U, 20.0, 16.0),
    ],
    2620UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_false(rt.state().popover_open)
  assert_eq(rt.state().main_clicks, 0)
  assert_eq(
    rt.state().dismiss_log[rt.state().dismiss_log.length() - 1],
    ("menu", OutsideClick),
  )

  // Re-open menu, then remove anchor -> AnchorLost fires ONCE (never duplicates on Retry)!
  rt.dispatch_msg(P28SetPopover(true))
  let _ = rt.frame_with_host([], 3000UL, shaper, host, clip, fn(_) { Accepted })
  let before_lost = rt.state().dismiss_log.length()
  rt.dispatch_msg(P28SetShowAnchor(false))
  let _ = rt.frame_with_host([], 3100UL, shaper, host, clip, fn(_) { Retry })
  let _ = rt.frame_with_host([], 3200UL, shaper, host, clip, fn(_) { Accepted })
  assert_eq(rt.state().dismiss_log.length(), before_lost + 1)
  assert_eq(rt.state().dismiss_log[before_lost], ("menu", AnchorLost))
}

///|
test "p28: Theme hot-swap 100x has layout_runs +0, discard_ime == 0, live_styles +0, preserving IME & VL scroll" {
  let rt = @element.Runtime::new(
    make_p28_app(),
    p28_init_state(),
    400.0,
    320.0,
    1.0,
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let vl_key = @element.hash_key_str("p28_vl")
  let inp_key = @element.hash_key_str("p28_input")

  // Scroll VL to 1_999_000.1, focus TextInput, and enter active IME composition!
  rt.request_scroll(vl_key, 0.0, 1_999_000.1)
  let _ = rt.frame_with_host([], 1000UL, shaper, host, clip, fn(_) { Accepted })
  // Tab x2: main_btn -> p28_input
  let _ = rt.frame_with_host(
    [p28_key(48U, 0U), p28_key(48U, 0U)],
    2000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  let inp_id = rt.scene().find_unique_by_key(inp_key)
  let vl_id = rt.scene().find_unique_by_key(vl_key)
  assert_eq(rt.scene().focused_id(), inp_id)
  let sess = rt.ime_session_id()
  let _ = rt.frame_with_host(
    [
      p28_key(45U, 0U, session=sess, seq=1UL, interps=[
        SetMarkedText(-1, 0, 2, 0, "ni", []),
      ]),
    ],
    3000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_true(rt.state().query.has_marked())

  let (v0, l0, e0) = rt.stats()
  let live0 = rt.scene().style_table_live_count()
  let mut t = 4000UL
  for i = 0; i < 100; i = i + 1 {
    let dark_next = i % 2 == 0
    rt.set_clear_color(
      if dark_next {
        @nb.Color::rgb(248, 250, 252)
      } else {
        @nb.Color::rgb(15, 23, 42)
      },
    )
    let _ = rt.frame_with_host(
      [Signal(1U, t, AppearanceChanged(dark_next))],
      t,
      shaper,
      host,
      clip,
      fn(_) { Accepted },
    )
    t = t + 1000UL
  }
  let (v1, l1, e1) = rt.stats()
  assert_eq(v1 - v0, 100)
  assert_eq(l1 - l0, 0) // HARD GATE: zero layout reruns across 100 theme swaps!
  assert_eq(e1 - e0, 100)
  assert_eq(rt.scene().style_table_live_count(), live0) // HARD GATE: zero style table leak!
  assert_eq(host.discard_ime_count, 0) // HARD GATE: IME composition unbroken!
  assert_eq(rt.ime_session_id(), sess)
  assert_eq(rt.scene().focused_id(), inp_id)
  assert_eq(rt.scene().scroll_offset_d(vl_id), Some((0.0, 1_999_000.1)))
}

///|
test "p28: PersistSlice round-trip bitwise exact 100k VL + dump_tree match + version drop + async VL wait & expiry" {
  let hooks : @element.PersistHooks[P28State] = {
    version: 1,
    persist: fn(s) { if s.dark { "dark" } else { "light" } },
    restore: fn(payload, s) {
      if payload == "dark" {
        Some({ ..s, dark: true, })
      } else if payload == "light" {
        Some({ ..s, dark: false, })
      } else {
        None
      }
    },
  }
  let shaper1 = @engine.DeterministicMetricsShaper::new()
  let host1 = @element.RecordingHostOutbound::new()
  let clip1 = @element.MemoryClipboard::new()
  let vl_key = @element.hash_key_str("p28_vl")
  let scroll_key = @element.hash_key_str("p28_plain_scroll")

  let rt1 = @element.Runtime::new(
    make_p28_app(),
    { ..p28_init_state(), dark: false, },
    400.0,
    320.0,
    1.0,
  )
  rt1.set_persist_hooks(hooks)
  rt1.request_scroll(vl_key, 0.0, 1_999_000.1)
  rt1.request_scroll(scroll_key, 0.0, 42.5)
  let _ = rt1.frame_with_host([], 1000UL, shaper1, host1, clip1, fn(_) {
    Accepted
  })
  // Focus main_btn (keyed)
  let _ = rt1.frame_with_host(
    [p28_key(48U, 0U)],
    2000UL,
    shaper1,
    host1,
    clip1,
    fn(_) { Accepted },
  )
  let dump1 = rt1.scene().dump_tree()
  let bundle = rt1.export_persist_slice()

  // Cold-boot Runtime #2 with same viewport and different initial state -> restore & verify dump_tree!
  let shaper2 = @engine.DeterministicMetricsShaper::new()
  let host2 = @element.RecordingHostOutbound::new()
  let clip2 = @element.MemoryClipboard::new()
  let rt2 = @element.Runtime::new(
    make_p28_app(),
    p28_init_state(),
    400.0,
    320.0,
    1.0,
  )
  rt2.set_persist_hooks(hooks)

  // Version mismatch bundle MUST be dropped cleanly
  let bad_rep = rt2.restore_persist_slice(
    "NBPS 1 999 1 0000000000000000 0\nA dark",
  )
  assert_true(bad_rep.version_mismatch)
  assert_true(rt2.state().dark)

  // Valid bundle restores app state, plain scroll, VL sy=1_999_000.1 bitwise, focus, and identical dump_tree!
  let rep0 = rt2.restore_persist_slice(bundle)
  assert_false(rep0.version_mismatch)
  assert_true(rep0.app_restored)
  let _ = rt2.frame_with_host([], 1000UL, shaper2, host2, clip2, fn(_) {
    Accepted
  })
  let rep1 = rt2.last_restore_report().unwrap()
  assert_true(rep1.focus_restored)
  assert_eq(rep1.applied_scrolls, 2)
  assert_eq(rep1.pending_vl_scrolls, 0)
  assert_eq(rt2.state().dark, false)
  let vl2 = rt2.scene().find_unique_by_key(vl_key)
  let (_, sy2) = rt2.scene().scroll_offset_d(vl2).unwrap()
  assert_eq(sy2.reinterpret_as_uint64(), 1_999_000.1.reinterpret_as_uint64())
  assert_eq(rt2.scene().dump_tree(), dump1)

  // Async VL load: starts with total_rows=0, holds pending across frames, restores when data arrives!
  let shaper3 = @engine.DeterministicMetricsShaper::new()
  let host3 = @element.RecordingHostOutbound::new()
  let clip3 = @element.MemoryClipboard::new()
  let rt3 = @element.Runtime::new(
    make_p28_app(),
    { ..p28_init_state(), vl_total: 0, },
    400.0,
    320.0,
    1.0,
  )
  rt3.set_persist_hooks(hooks)
  let _ = rt3.restore_persist_slice(bundle, max_vl_wait_frames=5)
  // Frame 1 & 2 while vl_total == 0: VL anchor stays pending (never clamped to 0!)
  let _ = rt3.frame_with_host([], 1000UL, shaper3, host3, clip3, fn(_) {
    Accepted
  })
  assert_eq(rt3.last_restore_report().unwrap().pending_vl_scrolls, 1)
  let _ = rt3.frame_with_host([], 2000UL, shaper3, host3, clip3, fn(_) {
    Accepted
  })
  assert_eq(rt3.last_restore_report().unwrap().pending_vl_scrolls, 1)
  // Data arrives -> restores exact 1_999_000.1 in the same frame!
  rt3.dispatch_msg(P28SetVlTotal(100_000))
  let _ = rt3.frame_with_host([], 3000UL, shaper3, host3, clip3, fn(_) {
    Accepted
  })
  let rep3 = rt3.last_restore_report().unwrap()
  assert_eq(rep3.pending_vl_scrolls, 0)
  assert_eq(rep3.expired_vl_scrolls, 0)
  let vl3 = rt3.scene().find_unique_by_key(vl_key)
  let (_, sy3) = rt3.scene().scroll_offset_d(vl3).unwrap()
  assert_eq(sy3.reinterpret_as_uint64(), 1_999_000.1.reinterpret_as_uint64())

  // Expiry & duplicate key reporting
  let rt4 = @element.Runtime::new(
    make_p28_app(),
    { ..p28_init_state(), vl_total: 0, dup_key_mode: true, },
    400.0,
    320.0,
    1.0,
  )
  rt4.set_persist_hooks(hooks)
  let _ = rt4.restore_persist_slice(bundle, max_vl_wait_frames=2)
  let _ = rt4.frame_with_host([], 1000UL, shaper3, host3, clip3, fn(_) {
    Accepted
  })
  let _ = rt4.frame_with_host([], 2000UL, shaper3, host3, clip3, fn(_) {
    Accepted
  })
  let rep4 = rt4.last_restore_report().unwrap()
  assert_eq(rep4.duplicate_keys, 1)
  assert_eq(rep4.expired_vl_scrolls, 1)
  assert_true(rep4.warnings.length() >= 2)
}

///|
struct P28R2State {
  show_a : Bool
  show_b : Bool
  show_modal : Bool
  parent_topmost : Bool
  show_anchor : Bool
  b_dismisses : Int32
  parent_anchor_lost : Int32
  child_anchor_lost : Int32
}

///|
enum P28R2Msg {
  R2DismissB
  R2DismissParent(@element.DismissReason)
  R2DismissChild(@element.DismissReason)
  R2SwapToModal
  R2HideAnchor
}

///|
test "p28: Codex R1 regressions (Retry wheel block, Retry shifted layer_idx modal block, topmost child order, cascading AnchorLost, scroll re-expand)" {
  // 1. Retry wheel penetration below newly mounted modal (P1-1) & scroll-only popover re-expansion (P2-6)
  {
    let rt = @element.Runtime::new(
      make_p28_app(),
      { ..p28_init_state(), popover_open: true, popover_tall: true, },
      400.0,
      320.0,
      1.0,
    )
    let shaper = @engine.DeterministicMetricsShaper::new()
    let host = @element.RecordingHostOutbound::new()
    let clip = @element.MemoryClipboard::new()
    let scroll_key = @element.hash_key_str("p28_plain_scroll")
    let menu_id = @element.hash_key_str("p28_menu")

    let _ = rt.frame_with_host([], 1000UL, shaper, host, clip, fn(_) {
      Accepted
    })
    let menu_slot = rt.scene().find_unique_by_key(menu_id)
    let h_before = rt.scene().abs_rect(menu_slot).unwrap().h
    // Anchor at y=112, bottom=136, gap=4 -> start y=140, vp bottom=312 -> constrained to 172pt!
    assert_eq(h_before, 172.0)

    // Scroll plain scroll container by +20pt -> frees 20pt below anchor -> constrained popover expands to 192pt!
    rt.request_scroll(scroll_key, 0.0, 20.0)
    let _ = rt.frame_with_host([], 2000UL, shaper, host, clip, fn(_) {
      Accepted
    })
    let h_after = rt.scene().abs_rect(menu_slot).unwrap().h
    assert_eq(h_after, 192.0)

    // Now open modal and submit Retry -> wheel on background scroll_panel MUST NOT scroll!
    rt.dispatch_msg(P28OpenModal)
    let _ = rt.frame_with_host([], 3000UL, shaper, host, clip, fn(_) { Retry })
    let scroll_id = rt.scene().find_unique_by_key(scroll_key)
    let sy_before = rt.scene().scroll_offset_d(scroll_id).unwrap().1
    let _ = rt.frame_with_host(
      [Scroll(1U, 3100UL, Changed, None, true, 0U, 50.0, 60.0, 0.0, 20.0)],
      3100UL,
      shaper,
      host,
      clip,
      fn(_) { Retry },
    )
    let sy_after = rt.scene().scroll_offset_d(scroll_id).unwrap().1
    assert_eq(sy_after, sy_before)
  }

  // 2. Retry shifted layer_idx ([main, A, B] -> [main, B, modal]) + topmost child ordering + cascading AnchorLost
  let a_id = @element.hash_key_str("r2_layer_a")
  let b_id = @element.hash_key_str("r2_layer_b")
  let m_id = @element.hash_key_str("r2_layer_modal")
  let anc_key = @element.hash_key_str("r2_anchor")
  let app : @element.App[P28R2State, P28R2Msg] = {
    update: fn(s, msg) {
      match msg {
        R2DismissB => { ..s, show_b: false, b_dismisses: s.b_dismisses + 1, }
        R2DismissParent(reason) =>
          if reason is AnchorLost {
            // Parent closes ONLY itself on AnchorLost (leaving child open to test cascading AnchorLost!)
            {
              ..s,
              show_a: false,
              parent_anchor_lost: s.parent_anchor_lost + 1,
            }
          } else {
            s
          }
        R2DismissChild(reason) =>
          if reason is AnchorLost {
            { ..s, show_b: false, child_anchor_lost: s.child_anchor_lost + 1, }
          } else {
            s
          }
        R2SwapToModal => { ..s, show_a: false, show_modal: true, }
        R2HideAnchor => { ..s, show_anchor: false, }
      }
    },
    view: fn(s) {
      let kids : Array[@element.Element[P28R2Msg]] = []
      if s.show_anchor {
        kids.push(@element.div().key(anc_key).w_pt(60.0).h_pt(24.0))
      }
      let main_tree = @element.div()
        .key_str("r2_main")
        .w_pt(400.0)
        .h_pt(300.0)
        .children(kids)
      let layers : Array[@element.OverlayEntry[P28R2Msg]] = []
      if s.show_a {
        layers.push(
          @element.overlay_entry(
            a_id,
            @element.div().key_str("r2_a_body").w_pt(80.0).h_pt(40.0),
            topmost=s.parent_topmost,
            anchor_key=anc_key,
            placement=BottomStart,
            on_dismiss=fn(r) { R2DismissParent(r) },
          ),
        )
      }
      if s.show_b {
        layers.push(
          @element.overlay_entry(
            b_id,
            @element.div().key_str("r2_b_body").w_pt(80.0).h_pt(40.0),
            dismiss_on_outside=true,
            logical_parent_id=if s.parent_topmost { a_id } else { 0UL },
            anchor_key=if s.parent_topmost { a_id } else { 0UL },
            placement=if s.parent_topmost {
              RightStart
            } else {
              ViewportOffset(10.0, 10.0)
            },
            on_dismiss=fn(r) {
              if s.parent_topmost {
                R2DismissChild(r)
              } else {
                R2DismissB
              }
            },
          ),
        )
      }
      if s.show_modal {
        layers.push(
          @element.overlay_entry(
            m_id,
            @element.div().key_str("r2_m_body").w_pt(120.0).h_pt(80.0),
            modal=true,
            placement=Center,
          ),
        )
      }
      @element.layer_stack(main_tree, layers)
    },
    on_host: fn(_) { None },
  }
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()

  // P1-2: Accepted [main, A, B] -> remove A + mount modal -> Retry -> outside Down MUST NOT dismiss B!
  let rt1 = @element.Runtime::new(
    app,
    {
      show_a: true,
      show_b: true,
      show_modal: false,
      parent_topmost: false,
      show_anchor: true,
      b_dismisses: 0,
      parent_anchor_lost: 0,
      child_anchor_lost: 0,
    },
    400.0,
    300.0,
    1.0,
  )
  let _ = rt1.frame_with_host([], 1000UL, shaper, host, clip, fn(_) { Accepted })
  rt1.dispatch_msg(R2SwapToModal)
  let _ = rt1.frame_with_host([], 2000UL, shaper, host, clip, fn(_) { Retry })
  let _ = rt1.frame_with_host(
    [Pointer(1U, 2100UL, 1U, Down, Primary, 0U, 350.0, 250.0)],
    2100UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_true(rt1.state().show_b)
  assert_eq(rt1.state().b_dismisses, 0)

  // P1-3 & P1-4: topmost parent + non-topmost child submenu opens cleanly (0 AnchorLost),
  // then hiding main anchor cascades AnchorLost to BOTH parent AND child submenu!
  let rt2 = @element.Runtime::new(
    app,
    {
      show_a: true,
      show_b: true,
      show_modal: false,
      parent_topmost: true,
      show_anchor: true,
      b_dismisses: 0,
      parent_anchor_lost: 0,
      child_anchor_lost: 0,
    },
    400.0,
    300.0,
    1.0,
  )
  let _ = rt2.frame_with_host([], 1000UL, shaper, host, clip, fn(_) { Accepted })
  assert_true(rt2.state().show_a)
  assert_true(rt2.state().show_b)
  assert_eq(rt2.state().parent_anchor_lost, 0)
  assert_eq(rt2.state().child_anchor_lost, 0)

  rt2.dispatch_msg(R2HideAnchor)
  let _ = rt2.frame_with_host([], 2000UL, shaper, host, clip, fn(_) { Retry })
  let _ = rt2.frame_with_host([], 3000UL, shaper, host, clip, fn(_) { Accepted })
  assert_false(rt2.state().show_a)
  assert_false(rt2.state().show_b)
  assert_eq(rt2.state().parent_anchor_lost, 1)
  assert_eq(rt2.state().child_anchor_lost, 1)

  // 3. 10-layer AnchorLost chain (> per-frame 8-pass budget): needs_tick() stays true until
  //    remaining dependent layers finish cascading cleanly, then settles to needs_tick() == false!
  let chain_app : @element.App[Array[Bool], Int32] = {
    update: fn(alive, idx) {
      let next = alive.copy()
      if idx >= 0 && idx < next.length() {
        next[idx] = false
      }
      next
    },
    view: fn(alive) {
      let main_tree = @element.div()
        .key_str("chain_main")
        .w_pt(400.0)
        .h_pt(300.0)
      let layers : Array[@element.OverlayEntry[Int32]] = []
      for i = 0; i < alive.length(); i = i + 1 {
        if alive[i] {
          let my_id = @element.hash_key_str("chain_layer_\{i}")
          let parent_id = if i == 0 {
            0UL
          } else {
            @element.hash_key_str("chain_layer_\{i - 1}")
          }
          let idx = i
          layers.push(
            @element.overlay_entry(
              my_id,
              @element.div().key_str("chain_body_\{i}").w_pt(40.0).h_pt(20.0),
              logical_parent_id=parent_id,
              anchor_key=parent_id,
              placement=if i == 0 { Center } else { RightStart },
              on_dismiss=fn(r) { if r is AnchorLost { idx } else { -1 } },
            ),
          )
        }
      }
      @element.layer_stack(main_tree, layers)
    },
    on_host: fn(_) { None },
  }
  let rt_chain = @element.Runtime::new(
    chain_app,
    Array::make(10, true),
    400.0,
    300.0,
    1.0,
  )
  let _ = rt_chain.frame_with_host([], 1000UL, shaper, host, clip, fn(_) {
    Accepted
  })
  // Remove layer 0 -> remaining 9 layers cascade across frame 2 (8 passes -> needs_tick=true) + frame 3!
  rt_chain.dispatch_msg(0)
  let _ = rt_chain.frame_with_host([], 2000UL, shaper, host, clip, fn(_) {
    Accepted
  })
  assert_true(rt_chain.needs_tick())
  let mut ticks = 0
  let mut ts = 3000UL
  while rt_chain.needs_tick() && ticks < 10 {
    let _ = rt_chain.frame_with_host([], ts, shaper, host, clip, fn(_) {
      Accepted
    })
    ts = ts + 1000UL
    ticks = ticks + 1
  }
  assert_false(rt_chain.needs_tick())
  for i = 0; i < 10; i = i + 1 {
    assert_false(rt_chain.state()[i])
  }
}

///|
struct P29bLayerKmState {
  show_menu : Bool
  show_modal : Bool
  cmds : Array[UInt32]
}

///|
enum P29bLayerKmMsg {
  LkCmd(UInt32)
  LkDismissMenu
  LkDismissModal
}

///|
test "p29b: layer_stack main_root keymap works unfocused and from non-modal overlay, but stays blocked by modal trap" {
  let cmd_k = @engine.chord_char(@engine.mod_meta, 'k')
  let cmd_m = @engine.chord_char(@engine.mod_meta, 'm')
  let app : @element.App[P29bLayerKmState, P29bLayerKmMsg] = {
    update: fn(s, msg) {
      match msg {
        LkCmd(c) => {
          let next_cmds = s.cmds.copy()
          next_cmds.push(c)
          if c == 1U {
            { show_menu: true, show_modal: false, cmds: next_cmds, }
          } else if c == 2U {
            { show_menu: false, show_modal: true, cmds: next_cmds, }
          } else {
            { ..s, cmds: next_cmds, }
          }
        }
        LkDismissMenu => { ..s, show_menu: false, }
        LkDismissModal => { ..s, show_modal: false, }
      }
    },
    view: fn(s) {
      let main_root = @element.div()
        .key_str("lk_main")
        .w_pt(400.0)
        .h_pt(300.0)
        .keymap([(cmd_m, 1U), (cmd_k, 2U)], fn(c) { LkCmd(c) })
      let layers : Array[@element.OverlayEntry[P29bLayerKmMsg]] = []
      if s.show_menu {
        layers.push(
          @element.overlay_entry(
            @element.hash_key_str("lk_menu"),
            @element.div()
            .key_str("lk_menu_body")
            .w_pt(120.0)
            .h_pt(80.0)
            .focusable(),
            modal=false,
            autofocus=true,
            on_dismiss=fn(_) { LkDismissMenu },
          ),
        )
      }
      if s.show_modal {
        layers.push(
          @element.overlay_entry(
            @element.hash_key_str("lk_modal"),
            @element.div()
            .key_str("lk_modal_body")
            .w_pt(160.0)
            .h_pt(100.0)
            .focusable(),
            modal=true,
            autofocus=true,
            on_dismiss=fn(_) { LkDismissModal },
          ),
        )
      }
      @element.layer_stack(main_root, layers)
    },
    on_host: fn(_) { None },
  }
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let rt = @element.Runtime::new(
    app,
    { show_menu: false, show_modal: false, cmds: [], },
    400.0,
    300.0,
    1.0,
  )
  let _ = rt.frame_with_host([], 1000UL, shaper, host, clip, fn(_) { Accepted })
  assert_false(rt.scene().focused_id().is_present())

  // 1. Unfocused window: Cmd+M reaches main_root inside layer_stack and opens non-modal menu
  let _ = rt.frame_with_host(
    [
      Key(1U, 2000UL, 46U, @engine.mod_meta, Down, false, false, 0U, 0UL, "m", []),
    ],
    2000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_true(rt.state().show_menu)
  assert_eq(rt.state().cmds, [1U])

  // 2. Focus inside non-modal menu: Cmd+K falls through to main_root and switches to modal
  let _ = rt.frame_with_host(
    [
      Key(1U, 3000UL, 40U, @engine.mod_meta, Down, false, false, 0U, 0UL, "k", []),
    ],
    3000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_false(rt.state().show_menu)
  assert_true(rt.state().show_modal)
  assert_eq(rt.state().cmds, [1U, 2U])

  // 3. Focus inside modal trap: Cmd+M MUST NOT leak to main_root!
  let _ = rt.frame_with_host(
    [
      Key(1U, 4000UL, 46U, @engine.mod_meta, Down, false, false, 0U, 0UL, "m", []),
    ],
    4000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_true(rt.state().show_modal)
  assert_false(rt.state().show_menu)
  assert_eq(rt.state().cmds, [1U, 2U])

  // 4. Esc still dismisses modal cleanly
  let _ = rt.frame_with_host(
    [Key(1U, 5000UL, 53U, 0U, Down, false, false, 0U, 0UL, "", [])],
    5000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_false(rt.state().show_modal)

  // 5. P1 regression: unfocused window + open non-modal dismissible overlay (autofocus=false)
  //    + Esc bound on main_root -> Esc MUST dismiss the overlay BEFORE main_root's Esc binding!
  let esc_chord = @engine.chord_key(0U, 53U)
  let nofocus_app : @element.App[P29bLayerKmState, P29bLayerKmMsg] = {
    update: app.update,
    view: fn(s) {
      let main_root = @element.div()
        .key_str("lk2_main")
        .w_pt(400.0)
        .h_pt(300.0)
        .keymap([(esc_chord, 7U)], fn(c) { LkCmd(c) })
      let layers : Array[@element.OverlayEntry[P29bLayerKmMsg]] = []
      if s.show_menu {
        layers.push(
          @element.overlay_entry(
            @element.hash_key_str("lk2_pop"),
            @element.div().key_str("lk2_pop_body").w_pt(120.0).h_pt(80.0),
            modal=false,
            autofocus=false,
            on_dismiss=fn(_) { LkDismissMenu },
          ),
        )
      }
      @element.layer_stack(main_root, layers)
    },
    on_host: fn(_) { None },
  }
  let rt_nf = @element.Runtime::new(
    nofocus_app,
    { show_menu: true, show_modal: false, cmds: [], },
    400.0,
    300.0,
    1.0,
  )
  let _ = rt_nf.frame_with_host([], 1000UL, shaper, host, clip, fn(_) {
    Accepted
  })
  assert_false(rt_nf.scene().focused_id().is_present())
  let _ = rt_nf.frame_with_host(
    [Key(1U, 2000UL, 53U, 0U, Down, false, false, 0U, 0UL, "", [])],
    2000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_false(rt_nf.state().show_menu)
  assert_eq(rt_nf.state().cmds, [])
  // Once the overlay is closed, unfocused Esc now falls through cleanly to main_root's Esc binding!
  let _ = rt_nf.frame_with_host(
    [Key(1U, 3000UL, 53U, 0U, Down, false, false, 0U, 0UL, "", [])],
    3000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt_nf.state().cmds, [7U])
}
