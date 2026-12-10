///|
fn p29_key(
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
fn p29_click(
  x : Float,
  y : Float,
  seq : UInt32,
  t : UInt64,
) -> Array[@engine.HostEvent] {
  [
    Pointer(1U, t, seq, Down, Primary, 0U, x, y),
    Pointer(1U, t + 10UL, seq, Up, Primary, 0U, x, y),
  ]
}

///|
test "p29: json round-trip for all base models (D3 composing normalizes to committed)" {
  // 1. Shortcut
  let sc = @base.shortcut("meta+k", 101U).unwrap()
  let sc_json = @json.ToJson::to_json(sc)
  let sc_back : @base.Shortcut = @json.from_json(sc_json)
  assert_eq(sc_back, sc)

  // 2. TextInputModel with active IME composition (D3: persists committed_text only)
  let base_edit = @engine.TextEditState::new(text="hello")
  let composing_edit = base_edit.apply_set_marked_text(
    -1,
    0,
    5,
    0,
    "nihao",
    [],
    multiline=false,
  )
  assert_true(composing_edit.has_marked())
  assert_eq(composing_edit.committed_text(), "hello")
  let ti : @base.TextInputModel = {
    edit: @base.EditField::from_state(composing_edit),
  }
  let ti_json = @json.ToJson::to_json(ti)
  let ti_str = ti_json.stringify()
  assert_true(ti_str.contains("hello"))
  assert_true(!ti_str.contains("nihao"))
  let ti_back : @base.TextInputModel = @json.from_json(ti_json)
  assert_eq(ti_back, ti.normalize_for_persist())
  assert_true(!ti_back.edit.has_marked())
  assert_eq(ti_back.edit.committed_text(), "hello")

  // 3. VirtualListModel
  let vl : @base.VirtualListModel = { active: 42, selected: 17, bucket: 5, }
  let vl_back : @base.VirtualListModel = @json.from_json(
    @json.ToJson::to_json(vl),
  )
  assert_eq(vl_back, vl)

  // 4. MenuModel with large UInt64 IDs (> 2^53)
  let menu : @base.MenuModel = {
    levels: [
      { menu_id: 0x1234_5678_9ABC_DEF1UL, active: 2, parent_item_id: 0UL, },
      {
        menu_id: 0xFEDC_BA98_7654_3219UL,
        active: 0,
        parent_item_id: 0x0011_2233_4455_6677UL,
      },
    ],
  }
  let menu_back : @base.MenuModel = @json.from_json(@json.ToJson::to_json(menu))
  assert_eq(menu_back, menu)

  // 5. CommandPaletteModel with active IME composition
  let pal : @base.CommandPaletteModel = {
    open: true,
    query: @base.EditField::from_state(composing_edit),
    active: 3,
    bucket: 1,
  }
  let pal_json = @json.ToJson::to_json(pal)
  let pal_str = pal_json.stringify()
  assert_true(pal_str.contains("hello"))
  assert_true(!pal_str.contains("nihao"))
  let pal_back : @base.CommandPaletteModel = @json.from_json(pal_json)
  assert_eq(pal_back, pal.normalize_for_persist())
  assert_true(!pal_back.query.has_marked())
  assert_eq(pal_back.query.committed_text(), "hello")
}

///|
test "p29: keymap parse_chord, format_chord, invalid rejection & focus_scope/roving integration" {
  // Valid chords
  assert_eq(
    @base.parse_chord("meta+k"),
    Some(@engine.chord_char(@engine.mod_meta, 'k')),
  )
  assert_eq(
    @base.parse_chord("cmd+K"),
    Some(@engine.chord_char(@engine.mod_meta, 'k')),
  )
  assert_eq(
    @base.parse_chord("ctrl+shift+p"),
    Some(@engine.chord_char(@engine.mod_ctrl | @engine.mod_shift, 'p')),
  )
  assert_eq(
    @base.parse_chord("meta+shift+>"),
    Some(@engine.chord_char(@engine.mod_meta | @engine.mod_shift, '>')),
  )
  // Primary macOS F3 path: charactersByApplyingModifiers strips Shift, yielding base key '.' or '1'
  assert_eq(
    @base.parse_chord("cmd+shift+."),
    Some(
      @engine.normalize_chord(47U, @engine.mod_meta | @engine.mod_shift, "."),
    ),
  )
  assert_eq(
    @base.parse_chord("shift+1"),
    Some(@engine.chord_char(@engine.mod_shift, '1')),
  )
  assert_eq(@base.parse_chord("space"), Some(@engine.chord_key(0U, 49U)))
  assert_eq(@base.parse_chord("esc"), Some(@engine.chord_key(0U, 53U)))
  assert_eq(@base.parse_chord("return"), Some(@engine.chord_key(0U, 36U)))
  assert_eq(
    @base.parse_chord("meta++"),
    Some(@engine.chord_char(@engine.mod_meta, '+')),
  )
  assert_eq(
    @base.parse_chord("alt+up"),
    Some(@engine.chord_key(@engine.mod_alt, 126U)),
  )

  // Invalid chords rejected cleanly
  assert_eq(@base.parse_chord(""), None)
  assert_eq(@base.parse_chord("tab"), None)
  assert_eq(@base.parse_chord("meta+tab"), None)
  assert_eq(@base.parse_chord("meta+meta+k"), None)
  assert_eq(@base.parse_chord("ctrl+unknown"), None)
  assert_eq(@base.parse_chord("meta+中"), None)

  // Canonical macOS modifier ordering: ⌃⌥⇧⌘
  assert_eq(
    @base.format_chord(
      @engine.chord_char(
        @engine.mod_meta |
        @engine.mod_shift |
        @engine.mod_alt |
        @engine.mod_ctrl,
        'k',
      ),
    ),
    "⌃⌥⇧⌘K",
  )
  assert_eq(@base.format_chord(@engine.chord_key(0U, 49U)), "␣")
  assert_eq(@base.format_chord(@engine.chord_key(0U, 53U)), "⎋")

  // End-to-end bind_shortcuts + roving_horizontal + focus_scope
  let fired : Array[UInt32] = []
  let shortcuts = [
    @base.shortcut("meta+s", 10U).unwrap(),
    @base.shortcut("ctrl+shift+p", 20U).unwrap(),
  ]
  let app : @element.App[Int32, UInt32] = {
    update: fn(st, cmd) {
      fired.push(cmd)
      st + 1
    },
    view: fn(_) {
      let th = @base.Theme::dark()
      let b1 = @element.div()
        .key_str("rov_1")
        .w_pt(60.0)
        .h_pt(28.0)
        .bg(th.bg_elevated)
        .focusable()
      let b2 = @element.div()
        .key_str("rov_2")
        .w_pt(60.0)
        .h_pt(28.0)
        .bg(th.bg_elevated)
        .focusable()
      let grp = @base.roving_horizontal(
        @element.div().key_str("rov_grp").row().gap(4.0).children([b1, b2]),
      )
      @base.bind_shortcuts(
        @base.focus_scope(
          @element.div()
          .key_str("root_box")
          .col()
          .w_pt(300.0)
          .h_pt(120.0)
          .bg(th.bg_surface)
          .child(grp),
        ),
        shortcuts,
        fn(c) { c },
      )
    },
    on_host: fn(_) { None },
  }
  let rt = @element.Runtime::new(app, 0, 300.0, 120.0, 1.0)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let _ = rt.frame_with_host([], 1000UL, shaper, host, clip, fn(_) { Accepted })
  // Tab focuses rov_1; Right moves roving focus to rov_2
  let _ = rt.frame_with_host([p29_key(48U, 0U)], 2000UL, shaper, host, clip, fn(
    _,
  ) {
    Accepted
  })
  let rov1 = rt.scene().find_unique_by_key(@element.hash_key_str("rov_1"))
  let rov2 = rt.scene().find_unique_by_key(@element.hash_key_str("rov_2"))
  assert_eq(rt.scene().focused_id(), rov1)
  let _ = rt.frame_with_host([p29_key(124U, 0U)], 3000UL, shaper, host, clip, fn(
    _,
  ) {
    Accepted
  })
  assert_eq(rt.scene().focused_id(), rov2)
  // Cmd+S triggers shortcut 10U
  let _ = rt.frame_with_host(
    [p29_key(1U, @engine.mod_meta, unmod="s")],
    4000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(fired, [10U])
}

///|
enum TiTestMsg {
  TiEv(@base.TextInputEvent)
}

///|
struct TiTestState {
  ti : @base.TextInputModel
  submitted : Array[String]
}

///|
test "p29: text_input clear is no-op during IME composition and works after commit" {
  let input_key = @element.hash_key_str("p29_ti_input")
  let clear_key = input_key ^ 0x434C4541525F4254UL
  let app : @element.App[TiTestState, TiTestMsg] = {
    update: fn(st, msg) {
      match msg {
        TiEv(ev) => {
          let (next_ti, out) = @base.text_input_update(st.ti, ev)
          let next_sub = st.submitted.copy()
          if out is Submitted(s) {
            next_sub.push(s)
          }
          { ti: next_ti, submitted: next_sub, }
        }
      }
    },
    view: fn(st) {
      let th = @base.Theme::dark()
      @element.div()
      .key_str("ti_root")
      .col()
      .w_pt(360.0)
      .h_pt(160.0)
      .padding(12.0)
      .bg(th.bg_surface)
      .child(
        @base.text_input_view(
          st.ti,
          fn(e) { TiEv(e) },
          th,
          input_key,
          label="Name",
          show_clear=true,
          width_pt=320.0,
        ),
      )
    },
    on_host: fn(_) { None },
  }
  let rt = @element.Runtime::new(
    app,
    { ti: @base.TextInputModel::new(text="ab"), submitted: [], },
    360.0,
    160.0,
    1.0,
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  // Frame 1: render & Tab focus input
  let _ = rt.frame_with_host([], 1000UL, shaper, host, clip, fn(_) { Accepted })
  let _ = rt.frame_with_host([p29_key(48U, 0U)], 2000UL, shaper, host, clip, fn(
    _,
  ) {
    Accepted
  })
  // Clear button exists when non-composing and non-empty
  assert_true(rt.scene().find_unique_by_key(clear_key).is_present())
  // Start IME composition
  let sess = rt.ime_session_id()
  let _ = rt.frame_with_host(
    [
      p29_key(45U, 0U, unmod="n", session=sess, seq=1UL, interps=[
        SetMarkedText(-1, 0, 5, 0, "zhong", []),
      ]),
    ],
    3000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_true(rt.state().ti.edit.has_marked())
  // Clear button remains mounted (disabled) while composing so input width never jumps,
  // and clicking it or dispatching Clear is a strict no-op with 0 discard_ime.
  let clear_id = rt.scene().find_unique_by_key(clear_key)
  assert_true(clear_id.is_present())
  let discards_before = host.discard_ime_count
  match rt.scene().abs_rect(clear_id) {
    Some(r) => {
      let _ = rt.frame_with_host(
        p29_click(r.x + 10.0, r.y + 10.0, 1U, 3500UL),
        3600UL,
        shaper,
        host,
        clip,
        fn(_) { Accepted },
      )
    }
    None => fail("expected clear button abs_rect")
  }
  assert_true(rt.state().ti.edit.has_marked())
  assert_eq(rt.state().ti.edit.committed_text(), "ab")
  assert_eq(host.discard_ime_count, discards_before)
  // Direct Clear event is also a strict no-op during IME composition
  rt.dispatch_msg(TiEv(Clear))
  let _ = rt.frame_with_host([], 4000UL, shaper, host, clip, fn(_) { Accepted })
  assert_true(rt.state().ti.edit.has_marked())
  assert_eq(rt.state().ti.edit.committed_text(), "ab")
  assert_eq(host.discard_ime_count, discards_before)

  // Commit IME composition, then Clear succeeds
  let _ = rt.frame_with_host(
    [
      p29_key(36U, 0U, session=sess, seq=2UL, interps=[
        InsertText(-1, 0, "中"),
        UnmarkText,
      ]),
    ],
    5000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_true(!rt.state().ti.edit.has_marked())
  assert_eq(rt.state().ti.edit.committed_text(), "ab中")
  assert_true(rt.scene().find_unique_by_key(clear_key).is_present())
  rt.dispatch_msg(TiEv(Clear))
  let _ = rt.frame_with_host([], 6000UL, shaper, host, clip, fn(_) { Accepted })
  assert_eq(rt.state().ti.edit.committed_text(), "")
  let rep = rt.audit_last_accepted()
  assert_eq(rep.hard_count(), 0)
  assert_eq(rep.warn_count(), 0)
}

///|
enum VlTestMsg {
  VlEv(@base.VirtualListEvent)
}

///|
struct VlTestState {
  vl : @base.VirtualListModel
  activated : Array[Int32]
}

///|
test "p29: virtual_list AD navigation, activate & RevealActive without request_scroll" {
  let vl_key = @element.hash_key_str("p29_vl_list")
  let app : @element.App[VlTestState, VlTestMsg] = {
    update: fn(st, msg) {
      match msg {
        VlEv(ev) => {
          let (next_vl, out) = @base.virtual_list_update(st.vl, ev, 1000)
          let next_act = st.activated.copy()
          if out is Activated(r) {
            next_act.push(r)
          }
          { vl: next_vl, activated: next_act, }
        }
      }
    },
    view: fn(st) {
      let th = @base.Theme::dark()
      @element.div()
      .key_str("vl_root")
      .col()
      .w_pt(320.0)
      .h_pt(240.0)
      .padding(10.0)
      .bg(th.bg_surface)
      .child(
        @base.virtual_list_view(
          st.vl,
          fn(e) { VlEv(e) },
          th,
          vl_key,
          1000,
          220.0,
          fn(row, is_active, is_selected) {
            @element.text(
              "Row #\{row} \{is_active} \{is_selected}",
              size_pt=th.font_size_pt,
              color=th.text_primary,
              wrap=false,
            )
          },
          width_pt=300.0,
        ),
      )
    },
    on_host: fn(_) { None },
  }
  let rt = @element.Runtime::new(
    app,
    { vl: @base.VirtualListModel::new(), activated: [], },
    320.0,
    240.0,
    1.0,
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let _ = rt.frame_with_host([], 1000UL, shaper, host, clip, fn(_) { Accepted })
  // Tab focuses the virtual list
  let _ = rt.frame_with_host([p29_key(48U, 0U)], 2000UL, shaper, host, clip, fn(
    _,
  ) {
    Accepted
  })
  // Press Down 20 times -> RevealActive automatically scrolls without request_scroll
  let mut t = 3000UL
  for _i = 0; _i < 20; _i = _i + 1 {
    let _ = rt.frame_with_host(
      [p29_key(125U, 0U, interps=[Selector(4U)])],
      t,
      shaper,
      host,
      clip,
      fn(_) { Accepted },
    )
    t = t + 1000UL
  }
  assert_eq(rt.state().vl.active, 19)
  let vl_id = rt.scene().find_unique_by_key(vl_key)
  match rt.scene().scroll_offset_d(vl_id) {
    Some((_, sy)) => assert_true(sy > 0.0)
    None => fail("expected scroll offset on VL")
  }
  // Press Return -> activates row 19
  let _ = rt.frame_with_host(
    [p29_key(36U, 0U, interps=[Selector(7U)])],
    t,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().vl.selected, 19)
  assert_eq(rt.state().activated, [19])
  let rep = rt.audit_last_accepted()
  assert_eq(rep.hard_count(), 0)
  assert_eq(rep.warn_count(), 0)
}

///|
enum MenuTestMsg {
  MenuEv(@base.MenuEvent)
  MainBtnClick
}

///|
struct MenuTestState {
  menu : @base.MenuModel
  picked : Array[UInt32]
  closed_count : Int32
  main_clicks : Int32
}

///|
test "p29: nested menu OutsideClick, Esc pop-one, parent click, separator/disabled skip, Home/End & audit" {
  let root_menu_id = @element.hash_key_str("p29_root_menu")
  let sub_menu_id = @element.hash_key_str("p29_sub_menu")
  let anchor_key = @element.hash_key_str("p29_menu_anchor")
  let root_items : Array[@base.MenuItem] = [
    @base.menu_action(1001UL, "Copy", 10U, shortcut_label="⌘C"),
    @base.menu_separator(1002UL),
    @base.menu_action(1003UL, "Disabled", 11U, disabled=true),
    @base.menu_submenu(1004UL, "More", sub_menu_id),
    @base.menu_action(1005UL, "Quit", 12U),
  ]
  let sub_items : Array[@base.MenuItem] = [
    @base.menu_action(2001UL, "Sub A", 20U),
    @base.menu_action(2002UL, "Sub B", 21U),
  ]
  let get_items = fn(id : UInt64) -> Array[@base.MenuItem] {
    if id == root_menu_id {
      root_items
    } else if id == sub_menu_id {
      sub_items
    } else {
      []
    }
  }

  // Unit check: immutability + separator/disabled skip + Home/End
  let (m0, _) = @base.menu_update(
    @base.MenuModel::closed(),
    Open(root_menu_id),
    get_items,
  )
  assert_eq(m0.levels.length(), 1)
  assert_eq(m0.levels[0].active, 0)
  // Down from 0 proposes 1 (Separator) -> skips disabled (2) -> lands on 3 (Submenu)
  let (m1, _) = @base.menu_update(m0, SetActive(0, 1), get_items)
  assert_eq(m0.levels[0].active, 0) // original model not mutated!
  assert_eq(m1.levels[0].active, 3)
  // End proposes 4 -> lands on 4; Home proposes 0 -> lands on 0
  let (m2, _) = @base.menu_update(m1, SetActive(0, 4), get_items)
  assert_eq(m2.levels[0].active, 4)
  let (m3, _) = @base.menu_update(m2, SetActive(0, 0), get_items)
  assert_eq(m3.levels[0].active, 0)
  // Leading separator/disabled Home jump
  let lead_items : Array[@base.MenuItem] = [
    @base.menu_separator(3001UL),
    @base.menu_action(3002UL, "First", 30U),
    @base.menu_action(3003UL, "Second", 31U),
    @base.menu_action(3004UL, "DisabledEnd", 32U, disabled=true),
  ]
  let lead_get = fn(_ : UInt64) { lead_items }
  let (lm0, _) = @base.menu_update(
    @base.MenuModel::closed(),
    Open(99UL),
    lead_get,
  )
  assert_eq(lm0.levels[0].active, 1)
  // End jump from 1 to 3 (disabled) lands on 2
  let (lm1, _) = @base.menu_update(lm0, SetActive(0, 3), lead_get)
  assert_eq(lm1.levels[0].active, 2)
  // Home jump from 2 to 0 (separator) lands on 1
  let (lm2, _) = @base.menu_update(lm1, SetActive(0, 0), lead_get)
  assert_eq(lm2.levels[0].active, 1)

  // Integrated Runtime + layer_stack test
  let app : @element.App[MenuTestState, MenuTestMsg] = {
    update: fn(st, msg) {
      match msg {
        MainBtnClick => { ..st, main_clicks: st.main_clicks + 1, }
        MenuEv(ev) => {
          let (next_m, out) = @base.menu_update(st.menu, ev, get_items)
          let next_p = st.picked.copy()
          let mut next_c = st.closed_count
          match out {
            Picked(c) => next_p.push(c)
            Closed => next_c = next_c + 1
            Idle => ()
          }
          { ..st, menu: next_m, picked: next_p, closed_count: next_c, }
        }
      }
    },
    view: fn(st) {
      let th = @base.Theme::dark()
      let trigger = @element.div()
        .key(anchor_key)
        .w_pt(100.0)
        .h_pt(30.0)
        .bg(th.bg_elevated)
        .focusable()
        .on_click(MenuEv(Open(root_menu_id)))
        .child(@element.text("Menu", color=th.text_primary))
      let other_btn = @element.div()
        .key_str("p29_other_btn")
        .w_pt(100.0)
        .h_pt(30.0)
        .bg(th.bg_elevated)
        .focusable()
        .on_click(MainBtnClick)
        .child(@element.text("Other", color=th.text_primary))
      let main_tree = @element.div()
        .key_str("p29_menu_main")
        .row()
        .w_pt(700.0)
        .h_pt(400.0)
        .padding(16.0)
        .gap(20.0)
        .bg(th.bg_surface)
        .children([trigger, other_btn])
      let layers = @base.menu_view(
        st.menu,
        fn(e) { MenuEv(e) },
        th,
        anchor_key,
        get_items,
        width_pt=180.0,
      )
      @element.layer_stack(main_tree, layers)
    },
    on_host: fn(_) { None },
  }
  let rt = @element.Runtime::new(
    app,
    {
      menu: @base.MenuModel::closed(),
      picked: [],
      closed_count: 0,
      main_clicks: 0,
    },
    700.0,
    400.0,
    1.0,
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let _ = rt.frame_with_host([], 1000UL, shaper, host, clip, fn(_) { Accepted })
  // Focus trigger button first so restore_focus can be verified
  let _ = rt.frame_with_host([p29_key(48U, 0U)], 2000UL, shaper, host, clip, fn(
    _,
  ) {
    Accepted
  })
  let trigger_id = rt.scene().find_unique_by_key(anchor_key)
  assert_eq(rt.scene().focused_id(), trigger_id)

  // Click trigger to open root menu
  let _ = rt.frame_with_host(
    p29_click(40.0, 30.0, 1U, 3000UL),
    3100UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().menu.levels.length(), 1)
  assert_eq(rt.state().menu.levels[0].active, 0)

  // Left on root menu is a no-op (does not close root)
  let _ = rt.frame_with_host([p29_key(123U, 0U)], 4000UL, shaper, host, clip, fn(
    _,
  ) {
    Accepted
  })
  assert_eq(rt.state().menu.levels.length(), 1)

  // Down skips separator+disabled to row 3 ("More"), Right opens submenu!
  let _ = rt.frame_with_host(
    [p29_key(125U, 0U, interps=[Selector(4U)])],
    5000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().menu.levels[0].active, 3)
  let _ = rt.frame_with_host([p29_key(124U, 0U)], 6000UL, shaper, host, clip, fn(
    _,
  ) {
    Accepted
  })
  assert_eq(rt.state().menu.levels.length(), 2)
  assert_eq(rt.state().menu.levels[1].menu_id, sub_menu_id)
  // Audit while root + submenu are both open: Pass with 0 Hard / 0 Warn!
  let rep = rt.audit_last_accepted()
  assert_true(rep.overlay_status is Pass)
  assert_eq(rep.hard_count(), 0)
  assert_eq(rep.warn_count(), 0)

  // Esc pops ONLY submenu (depth 2 -> 1)
  let _ = rt.frame_with_host(
    [p29_key(53U, 0U, interps=[Selector(10U)])],
    7000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().menu.levels.length(), 1)
  // Second Esc closes root menu and restores focus to trigger
  let _ = rt.frame_with_host(
    [p29_key(53U, 0U, interps=[Selector(10U)])],
    8000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_true(!rt.state().menu.is_open())
  assert_eq(rt.scene().focused_id(), trigger_id)

  // Re-open root + submenu, then click parent menu item "Copy" (1001UL) directly!
  let _ = rt.frame_with_host(
    p29_click(40.0, 30.0, 2U, 9000UL),
    9100UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  let _ = rt.frame_with_host(
    [p29_key(125U, 0U, interps=[Selector(4U)])],
    10000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  let _ = rt.frame_with_host([p29_key(124U, 0U)], 11000UL, shaper, host, clip, fn(
    _,
  ) {
    Accepted
  })
  assert_eq(rt.state().menu.levels.length(), 2)
  let copy_id = rt
    .scene()
    .find_unique_by_key(@base.menu_item_key(root_menu_id, 1001UL))
  assert_true(copy_id.is_present())
  // Verify submenu anchors directly to the "More" parent item row (not panel top!)
  let more_id = rt
    .scene()
    .find_unique_by_key(
      @base.menu_submenu_anchor_key(root_menu_id, 1004UL, sub_menu_id),
    )
  let sub_layer_id = rt.scene().find_unique_by_key(sub_menu_id)
  match (rt.scene().abs_rect(more_id), rt.scene().abs_rect(sub_layer_id)) {
    (Some(mr), Some(sr)) => assert_true((sr.y - mr.y).abs() < 2.0)
    _ => fail("expected More row and submenu abs_rect")
  }
  match rt.scene().abs_rect(copy_id) {
    Some(r) => {
      let _ = rt.frame_with_host(
        p29_click(r.x + 10.0, r.y + 10.0, 3U, 12000UL),
        12100UL,
        shaper,
        host,
        clip,
        fn(_) { Accepted },
      )
      assert_eq(rt.state().picked, [10U])
      assert_true(!rt.state().menu.is_open())
    }
    None => fail("expected Copy menu item abs_rect")
  }

  // Re-open root + submenu, then click outside ALL menus (over other_btn): closes entire chain, does NOT fire MainBtnClick!
  let _ = rt.frame_with_host(
    p29_click(40.0, 30.0, 4U, 13000UL),
    13100UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  let _ = rt.frame_with_host(
    [p29_key(125U, 0U, interps=[Selector(4U)])],
    14000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  let _ = rt.frame_with_host([p29_key(124U, 0U)], 15000UL, shaper, host, clip, fn(
    _,
  ) {
    Accepted
  })
  assert_eq(rt.state().menu.levels.length(), 2)
  // Click on other_btn area (outside both menus)
  let other_id = rt
    .scene()
    .find_unique_by_key(@element.hash_key_str("p29_other_btn"))
  match rt.scene().abs_rect(other_id) {
    Some(r) => {
      let _ = rt.frame_with_host(
        p29_click(r.x + 10.0, r.y + 10.0, 5U, 16000UL),
        16100UL,
        shaper,
        host,
        clip,
        fn(_) { Accepted },
      )
      assert_true(!rt.state().menu.is_open())
      assert_eq(rt.state().main_clicks, 0)
    }
    None => fail("expected other_btn abs_rect")
  }
}

///|
enum PalTestMsg {
  PalEv(@base.CommandPaletteEvent)
  SetCount(Int32)
}

///|
struct PalTestState {
  pal : @base.CommandPaletteModel
  item_count : Int32
  ran : Array[UInt32]
}

///|
fn make_palette_items(n : Int32) -> Array[@base.CommandItem] {
  let out : Array[@base.CommandItem] = Array(capacity=n)
  for i = 0; i < n; i = i + 1 {
    let title = if i == 0 {
      "Save File"
    } else if i == 1 {
      "Save All Files"
    } else if i == 2 {
      "Open Settings"
    } else if i == 3 {
      "切换主题"
    } else {
      "Command Item #\{i}"
    }
    out.push(
      @base.command_item(
        (i + 1).reinterpret_as_uint(),
        title,
        shortcut_label=if i == 0 { "⌘S" } else { "" },
      ),
    )
  }
  out
}

///|
test "p29: command_palette fuzzy match, IME non-interruption, L1a nav, query scroll reset, 200/201 threshold & audit" {
  // 1. Pure fuzzy matcher & deterministic tie-break (signature: query, target)
  let s_exact = @base.fuzzy_match_score("save", "Save").unwrap()
  let s_prefix = @base.fuzzy_match_score("save", "Save File").unwrap()
  let s_subseq = @base.fuzzy_match_score("save", "Select All Visible Elements").unwrap()
  let s_none = @base.fuzzy_match_score("save", "Open")
  assert_true(s_exact > s_prefix)
  assert_true(s_prefix > s_subseq)
  assert_true(s_subseq > 0)
  assert_eq(s_none, None)
  // CJK Unicode match
  assert_true(@base.fuzzy_match_score("主题", "切换主题").unwrap() > 0)
  // Empty query preserves original order
  let small = make_palette_items(4)
  let all_m = @base.filter_commands(small, "")
  assert_eq(all_m.length(), 4)
  assert_eq(all_m[0].index, 0)
  assert_eq(all_m[3].index, 3)
  // "save" ranks shorter "Save File" ahead of "Save All Files"
  let save_m = @base.filter_commands(small, "save")
  assert_eq(save_m.length(), 2)
  assert_eq(save_m[0].index, 0)
  assert_eq(save_m[1].index, 1)

  // 2. Integrated Runtime + layer_stack test
  let palette_id = @element.hash_key_str("p29_cmd_pal")
  let main_btn_key = @element.hash_key_str("p29_pal_main_btn")
  let shortcuts = [@base.shortcut("meta+k", 1U).unwrap()]
  let app : @element.App[PalTestState, PalTestMsg] = {
    update: fn(st, msg) {
      match msg {
        SetCount(n) => { ..st, item_count: n, }
        PalEv(ev) => {
          let items = make_palette_items(st.item_count)
          let (next_pal, out) = @base.command_palette_update(st.pal, ev, items)
          let next_ran = st.ran.copy()
          if out is Run(id) {
            next_ran.push(id)
          }
          { ..st, pal: next_pal, ran: next_ran, }
        }
      }
    },
    view: fn(st) {
      let th = @base.Theme::dark()
      let items = make_palette_items(st.item_count)
      let main_btn = @element.div()
        .key(main_btn_key)
        .w_pt(120.0)
        .h_pt(32.0)
        .bg(th.bg_elevated)
        .focusable()
        .child(@element.text("Main", color=th.text_primary))
      let main_tree = @base.bind_shortcuts(
        @element.div()
        .key_str("p29_pal_main")
        .col()
        .w_pt(720.0)
        .h_pt(520.0)
        .padding(16.0)
        .bg(th.bg_surface)
        .child(main_btn),
        shortcuts,
        fn(_) { PalEv(Open) },
      )
      let layers : Array[@element.OverlayEntry[PalTestMsg]] = []
      match
        @base.command_palette_view(
          st.pal,
          fn(e) { PalEv(e) },
          th,
          palette_id,
          items,
          width_pt=460.0,
          list_h_pt=240.0,
        ) {
        Some(entry) => layers.push(entry)
        None => ()
      }
      @element.layer_stack(main_tree, layers)
    },
    on_host: fn(_) { None },
  }
  let rt = @element.Runtime::new(
    app,
    { pal: @base.CommandPaletteModel::closed(), item_count: 200, ran: [], },
    720.0,
    520.0,
    1.0,
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()

  // Initial frame + Tab focus main_btn
  let _ = rt.frame_with_host([], 1000UL, shaper, host, clip, fn(_) { Accepted })
  let _ = rt.frame_with_host([p29_key(48U, 0U)], 2000UL, shaper, host, clip, fn(
    _,
  ) {
    Accepted
  })
  let main_btn_id = rt.scene().find_unique_by_key(main_btn_key)
  assert_eq(rt.scene().focused_id(), main_btn_id)

  // Cmd+K opens modal palette -> AutoFocus focuses search input
  let _ = rt.frame_with_host(
    [p29_key(40U, @engine.mod_meta, unmod="k")],
    3000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_true(rt.state().pal.open)
  let search_id = rt
    .scene()
    .find_unique_by_key(palette_id ^ 0x50414C5F494E5055UL)
  assert_eq(rt.scene().focused_id(), search_id)

  // D1 threshold check: with 200 items, overscan=200 -> all 200 rows mounted, audit Pass 0 Hard / 0 Warn
  let list_k0 = @base.palette_list_key(palette_id, "")
  let vl_id_200 = rt.scene().find_unique_by_key(list_k0)
  assert_true(vl_id_200.is_present())
  assert_eq(rt.scene().children_ids(vl_id_200).length(), 200)
  let rep200 = rt.audit_last_accepted()
  assert_true(rep200.overlay_status is Pass)
  assert_eq(rep200.hard_count(), 0)
  assert_eq(rep200.warn_count(), 0)

  // Switch to 201 items -> same virtual_list node (overscan=8), virtualized (< 60 mounted), audit Pass 0 Hard / 0 Warn
  rt.dispatch_msg(SetCount(201))
  let _ = rt.frame_with_host([], 4000UL, shaper, host, clip, fn(_) { Accepted })
  let vl_id_201 = rt.scene().find_unique_by_key(list_k0)
  assert_eq(vl_id_201, vl_id_200) // D1: no remount across 200/201 threshold!
  let mounted_201 = rt.scene().children_ids(vl_id_201).length()
  assert_true(mounted_201 > 0 && mounted_201 < 60)
  let rep201 = rt.audit_last_accepted()
  assert_true(rep201.overlay_status is Pass)
  assert_eq(rep201.hard_count(), 0)
  assert_eq(rep201.warn_count(), 0)

  // Navigate down 15 rows so VL scrolls (sy > 0)
  let mut t = 5000UL
  for _i = 0; _i < 15; _i = _i + 1 {
    let _ = rt.frame_with_host(
      [p29_key(125U, 0U, interps=[Selector(4U)])],
      t,
      shaper,
      host,
      clip,
      fn(_) { Accepted },
    )
    t = t + 1000UL
  }
  assert_eq(rt.state().pal.active, 15)
  match rt.scene().scroll_offset_d(vl_id_201) {
    Some((_, sy)) => assert_true(sy > 0.0)
    None => fail("expected VL scroll offset > 0")
  }

  // Start IME composition inside search input: active/list_key/bucket unchanged; Down/Esc do NOT interrupt IME!
  let sess = rt.ime_session_id()
  let discards_before = host.discard_ime_count
  let _ = rt.frame_with_host(
    [
      p29_key(1U, 0U, unmod="s", session=sess, seq=1UL, interps=[
        SetMarkedText(-1, 0, 4, 0, "save", []),
      ]),
    ],
    t,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  t = t + 1000UL
  assert_true(rt.state().pal.query.has_marked())
  assert_eq(rt.state().pal.active, 15)
  assert_eq(rt.state().pal.query.committed_text(), "")
  // Down & Esc during composition do not navigate or dismiss
  let _ = rt.frame_with_host(
    [
      p29_key(125U, 0U, session=sess, seq=2UL, interps=[Selector(4U)]),
      p29_key(53U, 0U, session=sess, seq=3UL, interps=[Selector(10U)]),
    ],
    t,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  t = t + 1000UL
  assert_eq(rt.state().pal.active, 15)
  assert_true(rt.state().pal.open)
  assert_eq(host.discard_ime_count, discards_before)

  // Commit query "save" -> list_key changes -> VL remounts cleanly with scroll == 0 without request_scroll!
  let _ = rt.frame_with_host(
    [
      p29_key(36U, 0U, session=sess, seq=4UL, interps=[
        InsertText(-1, 0, "save"),
        UnmarkText,
      ]),
    ],
    t,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  t = t + 1000UL
  assert_true(!rt.state().pal.query.has_marked())
  assert_eq(rt.state().pal.query.committed_text(), "save")
  assert_eq(rt.state().pal.active, 0)
  assert_eq(host.discard_ime_count, discards_before)
  let list_k_save = @base.palette_list_key(palette_id, "save")
  assert_true(list_k_save != list_k0)
  let vl_id_save = rt.scene().find_unique_by_key(list_k_save)
  assert_true(vl_id_save.is_present())
  assert_eq(rt.scene().scroll_offset_d(vl_id_save), Some((0.0, 0.0)))

  // Non-composing Ctrl+N (Sel 4) selects 2nd match ("Save All Files", id=2UL), Return (Sel 7) runs it once and closes palette + restores focus!
  let _ = rt.frame_with_host(
    [
      p29_key(45U, @engine.mod_ctrl, unmod="n", session=sess, seq=5UL, interps=[
        Selector(4U),
      ]),
    ],
    t,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  t = t + 1000UL
  assert_eq(rt.state().pal.active, 1)
  let _ = rt.frame_with_host(
    [p29_key(36U, 0U, session=sess, seq=6UL, interps=[Selector(7U)])],
    t,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().ran, [2U])
  assert_true(!rt.state().pal.open)
  assert_eq(rt.scene().focused_id(), main_btn_id)
}

///|
enum P29RegMsg {
  RegPalEv(@base.CommandPaletteEvent)
  RegReverseItems
  RegRemoveFirst
  RegMenuEv(@base.MenuEvent)
  RegSwapMenu
  RegReplaceMoreWithSep
  RegRestoreMore
}

///|
struct P29RegState {
  pal : @base.CommandPaletteModel
  pal_items : Array[@base.CommandItem]
  pal_ran : Array[UInt32]
  menu : @base.MenuModel
  menu_swapped : Bool
  menu_more_removed : Bool
  menu_picked : Array[UInt32]
}

///|
test "p29 regression: same-batch edit+Return reads fresh AD, click reorder uses stable ID, orphaned submenu pruned" {
  let palette_id = @element.hash_key_str("p29_reg_pal")
  let root_menu_id = @element.hash_key_str("p29_reg_root_menu")
  let sub_menu_id = @element.hash_key_str("p29_reg_sub_menu")
  let anchor_key = @element.hash_key_str("p29_reg_anchor")

  let get_menu_items = fn(
    swapped : Bool,
    more_removed : Bool,
    id : UInt64,
  ) -> Array[@base.MenuItem] {
    if id == root_menu_id {
      let more_entry = if more_removed {
        @base.menu_separator(1004UL)
      } else {
        @base.menu_submenu(1004UL, "More", sub_menu_id)
      }
      if swapped {
        [
          @base.menu_action(1005UL, "Quit", 12U),
          more_entry,
          @base.menu_action(1001UL, "Copy", 10U),
        ]
      } else {
        [
          @base.menu_action(1001UL, "Copy", 10U),
          more_entry,
          @base.menu_action(1005UL, "Quit", 12U),
        ]
      }
    } else if id == sub_menu_id {
      [@base.menu_action(2001UL, "Sub A", 20U)]
    } else {
      []
    }
  }

  let app : @element.App[P29RegState, P29RegMsg] = {
    update: fn(st, msg) {
      match msg {
        RegPalEv(ev) => {
          let (next_pal, out) = @base.command_palette_update(
            st.pal,
            ev,
            st.pal_items,
          )
          let next_ran = st.pal_ran.copy()
          if out is Run(id) {
            next_ran.push(id)
          }
          { ..st, pal: next_pal, pal_ran: next_ran, }
        }
        RegReverseItems => {
          let rev : Array[@base.CommandItem] = []
          for i = st.pal_items.length() - 1; i >= 0; i = i - 1 {
            rev.push(st.pal_items[i])
          }
          { ..st, pal_items: rev, }
        }
        RegRemoveFirst => {
          let kept : Array[@base.CommandItem] = []
          for it in st.pal_items {
            if it.id != 1U {
              kept.push(it)
            }
          }
          { ..st, pal_items: kept, }
        }
        RegMenuEv(ev) => {
          let getter = fn(id) {
            get_menu_items(st.menu_swapped, st.menu_more_removed, id)
          }
          let (next_m, out) = @base.menu_update(st.menu, ev, getter)
          let next_p = st.menu_picked.copy()
          if out is Picked(c) {
            next_p.push(c)
          }
          { ..st, menu: next_m, menu_picked: next_p, }
        }
        RegSwapMenu => { ..st, menu_swapped: !st.menu_swapped, }
        RegReplaceMoreWithSep => { ..st, menu_more_removed: true, }
        RegRestoreMore => { ..st, menu_more_removed: false, }
      }
    },
    view: fn(st) {
      let th = @base.Theme::dark()
      let getter = fn(id) {
        get_menu_items(st.menu_swapped, st.menu_more_removed, id)
      }
      let trigger = @element.div()
        .key(anchor_key)
        .w_pt(100.0)
        .h_pt(30.0)
        .bg(th.bg_elevated)
        .focusable()
        .on_click(RegMenuEv(Open(root_menu_id)))
        .child(@element.text("Menu", color=th.text_primary))
      let main_tree = @element.div()
        .key_str("p29_reg_main")
        .col()
        .w_pt(720.0)
        .h_pt(520.0)
        .padding(16.0)
        .bg(th.bg_surface)
        .child(trigger)
      let layers = @base.menu_view(
        st.menu,
        fn(e) { RegMenuEv(e) },
        th,
        anchor_key,
        getter,
        width_pt=180.0,
      )
      match
        @base.command_palette_view(
          st.pal,
          fn(e) { RegPalEv(e) },
          th,
          palette_id,
          st.pal_items,
          width_pt=460.0,
          list_h_pt=240.0,
        ) {
        Some(entry) => layers.push(entry)
        None => ()
      }
      @element.layer_stack(main_tree, layers)
    },
    on_host: fn(_) { None },
  }

  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()

  // --- Regression A (Codex P1 #2): same-batch InsertText("save") + separate Key Return ---
  let rt = @element.Runtime::new(
    app,
    {
      pal: @base.CommandPaletteModel::closed(),
      pal_items: make_palette_items(201),
      pal_ran: [],
      menu: @base.MenuModel::closed(),
      menu_swapped: false,
      menu_more_removed: false,
      menu_picked: [],
    },
    720.0,
    520.0,
    1.0,
  )
  rt.dispatch_msg(RegPalEv(Open))
  let _ = rt.frame_with_host([], 1000UL, shaper, host, clip, fn(_) { Accepted })
  let mut t = 2000UL
  for _i = 0; _i < 15; _i = _i + 1 {
    let _ = rt.frame_with_host(
      [p29_key(125U, 0U, interps=[Selector(4U)])],
      t,
      shaper,
      host,
      clip,
      fn(_) { Accepted },
    )
    t = t + 1000UL
  }
  assert_eq(rt.state().pal.active, 15)
  let sess = rt.ime_session_id()
  // Two separate Keys in ONE frame: InsertText("save") narrows 201->2 (active=0), then Return activates id=1U!
  let _ = rt.frame_with_host(
    [
      p29_key(1U, 0U, unmod="s", session=sess, seq=1UL, interps=[
        InsertText(-1, 0, "save"),
      ]),
      p29_key(36U, 0U, session=sess, seq=2UL, interps=[Selector(7U)]),
    ],
    t,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().pal_ran, [1U])
  assert_true(!rt.state().pal.open)

  // --- Regression B (Codex P1 #3 Palette): Down on row 0 (id=1U) -> reorder -> Retry -> Up at same point ---
  let rt2 = @element.Runtime::new(
    app,
    {
      pal: @base.CommandPaletteModel::closed(),
      pal_items: [
        @base.command_item(1U, "Save File"),
        @base.command_item(2U, "Save All"),
      ],
      pal_ran: [],
      menu: @base.MenuModel::closed(),
      menu_swapped: false,
      menu_more_removed: false,
      menu_picked: [],
    },
    720.0,
    520.0,
    1.0,
  )
  rt2.dispatch_msg(RegPalEv(Open))
  let _ = rt2.frame_with_host([], 1000UL, shaper, host, clip, fn(_) { Accepted })
  let list_id = rt2
    .scene()
    .find_unique_by_key(@base.palette_list_key(palette_id, ""))
  let row0_id = rt2.scene().children_ids(list_id)[0]
  let row0_r = rt2.scene().abs_rect(row0_id).unwrap()
  let click_x = row0_r.x + 20.0
  let click_y = row0_r.y + 10.0
  // Down on row 0 ("Save File", id=1U)
  let _ = rt2.frame_with_host(
    [Pointer(1U, 2000UL, 1U, Down, Primary, 0U, click_x, click_y)],
    2000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  // Reorder items ([Save All (2U), Save File (1U)]) and get Retry
  rt2.dispatch_msg(RegReverseItems)
  let _ = rt2.frame_with_host([], 2500UL, shaper, host, clip, fn(_) { Retry })
  // Up at exact same coordinates -> MUST execute 1U ("Save File"), NEVER 2U ("Save All")!
  let _ = rt2.frame_with_host(
    [Pointer(1U, 3000UL, 1U, Up, Primary, 0U, click_x, click_y)],
    3000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt2.state().pal_ran, [1U])

  // Also verify: if pressed item (id=1U) is deleted before Up, Up does NOT execute id=2U!
  rt2.dispatch_msg(RegReverseItems) // restore [1U, 2U]
  rt2.dispatch_msg(RegPalEv(Open))
  let _ = rt2.frame_with_host([], 4000UL, shaper, host, clip, fn(_) { Accepted })
  let _ = rt2.frame_with_host(
    [Pointer(1U, 5000UL, 2U, Down, Primary, 0U, click_x, click_y)],
    5000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  rt2.dispatch_msg(RegRemoveFirst)
  let _ = rt2.frame_with_host([], 5500UL, shaper, host, clip, fn(_) { Retry })
  let _ = rt2.frame_with_host(
    [Pointer(1U, 6000UL, 2U, Up, Primary, 0U, click_x, click_y)],
    6000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt2.state().pal_ran, [1U]) // unchanged; id=2U was NOT executed!

  // --- Regression C (Codex P1 #3 Menu + P1 #4 orphaned submenu): ---
  let rt3 = @element.Runtime::new(
    app,
    {
      pal: @base.CommandPaletteModel::closed(),
      pal_items: [],
      pal_ran: [],
      menu: @base.MenuModel::closed(),
      menu_swapped: false,
      menu_more_removed: false,
      menu_picked: [],
    },
    720.0,
    520.0,
    1.0,
  )
  rt3.dispatch_msg(RegMenuEv(Open(root_menu_id)))
  let _ = rt3.frame_with_host([], 1000UL, shaper, host, clip, fn(_) { Accepted })
  let copy_id = rt3
    .scene()
    .find_unique_by_key(@base.menu_item_key(root_menu_id, 1001UL))
  let copy_r = rt3.scene().abs_rect(copy_id).unwrap()
  let mx = copy_r.x + 15.0
  let my = copy_r.y + 10.0
  // Down on "Copy" (row 0, cmd=10U)
  let _ = rt3.frame_with_host(
    [Pointer(1U, 2000UL, 1U, Down, Primary, 0U, mx, my)],
    2000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  // Swap menu so "Quit" (cmd=12U) is now at row 0 -> Retry -> Up at same point -> MUST pick 10U (Copy), NEVER 12U!
  rt3.dispatch_msg(RegSwapMenu)
  let _ = rt3.frame_with_host([], 2500UL, shaper, host, clip, fn(_) { Retry })
  let _ = rt3.frame_with_host(
    [Pointer(1U, 3000UL, 1U, Up, Primary, 0U, mx, my)],
    3000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt3.state().menu_picked, [10U])

  // P1 #4: Open root -> Down to "More" -> Right opens submenu -> replace "More" with Separator -> Accepted -> Return must NOT run Sub A (20U)!
  rt3.dispatch_msg(RegSwapMenu) // restore [Copy, More, Quit]
  rt3.dispatch_msg(RegMenuEv(Open(root_menu_id)))
  let _ = rt3.frame_with_host([], 4000UL, shaper, host, clip, fn(_) { Accepted })
  let _ = rt3.frame_with_host(
    [p29_key(125U, 0U, interps=[Selector(4U)])],
    5000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  let _ = rt3.frame_with_host([p29_key(124U, 0U)], 6000UL, shaper, host, clip, fn(
    _,
  ) {
    Accepted
  })
  assert_eq(rt3.state().menu.levels.length(), 2)
  assert_true(rt3.scene().find_unique_by_key(sub_menu_id).is_present())
  // Replace "More" with Separator (keeping same ID 1004UL!) WITHOUT calling menu_reconcile or sending any MenuEvent
  rt3.dispatch_msg(RegReplaceMoreWithSep)
  let _ = rt3.frame_with_host([], 7000UL, shaper, host, clip, fn(_) { Accepted })
  // Submenu overlay is pruned AND MenuModel.levels is PERMANENTLY truncated via AnchorLost in the same frame!
  assert_true(!rt3.scene().find_unique_by_key(sub_menu_id).is_present())
  assert_eq(rt3.state().menu.levels.length(), 1)
  let rep_pruned = rt3.audit_last_accepted()
  assert_true(rep_pruned.overlay_status is Pass)
  assert_eq(rep_pruned.hard_count(), 0)
  assert_eq(rep_pruned.warn_count(), 0)
  // Restore "More" externally WITHOUT any MenuEvent -> submenu MUST stay closed (no zombie resurrection!)
  rt3.dispatch_msg(RegRestoreMore)
  let _ = rt3.frame_with_host([], 7500UL, shaper, host, clip, fn(_) { Accepted })
  assert_eq(rt3.state().menu.levels.length(), 1)
  assert_true(!rt3.scene().find_unique_by_key(sub_menu_id).is_present())
  // Pressing Return (or delivering stale Activate(1, 0) / ActivateItem) MUST NOT execute Sub A (20U)!
  let _ = rt3.frame_with_host(
    [p29_key(36U, 0U, interps=[Selector(7U)])],
    8000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt3.state().menu_picked, [10U])
  // Direct synchronous `menu_reconcile` helper unit check
  let stale_model : @base.MenuModel = {
    levels: [
      { menu_id: root_menu_id, active: 1, parent_item_id: 0UL, },
      { menu_id: sub_menu_id, active: 0, parent_item_id: 1004UL, },
    ],
  }
  let (reconciled, rec_out) = @base.menu_reconcile(stale_model, fn(id) {
    get_menu_items(false, true, id)
  })
  assert_eq(reconciled.levels.length(), 1)
  assert_eq(rec_out, Idle)
  // Idempotent when already valid
  let (reconciled2, _) = @base.menu_reconcile(reconciled, fn(id) {
    get_menu_items(false, false, id)
  })
  assert_eq(reconciled2, reconciled)
}
