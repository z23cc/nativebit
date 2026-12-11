///|
test "p32_menu_codec_roundtrip_and_strict_validation" {
  let snap : @element.MenuSnapshot = {
    revision: 7UL,
    items: [
      @element.MenuRow::submenu(1U, 0U, "NativeBit"),
      @element.MenuRow::action(
        2U,
        1U,
        "Hide NativeBit",
        shortcut=@element.MenuShortcut::system("h", @engine.mod_meta),
        role=AppHide,
      ),
      @element.MenuRow::separator(1U),
      @element.MenuRow::action(
        3U,
        1U,
        "Quit NativeBit",
        shortcut=@element.MenuShortcut::system("q", @engine.mod_meta),
        role=AppQuit,
      ),
      @element.MenuRow::submenu(10U, 0U, "File"),
      @element.MenuRow::action(
        11U,
        10U,
        "Open...",
        shortcut=@element.MenuShortcut::system("o", @engine.mod_meta),
      ),
      @element.MenuRow::action(
        12U,
        10U,
        "Save...",
        shortcut=@element.MenuShortcut::system("s", @engine.mod_meta),
        checked=true,
      ),
      @element.MenuRow::action(
        13U,
        10U,
        "Toggle Menu (Cmd+M)",
        shortcut=@element.MenuShortcut::runtime_only(),
      ),
      @element.MenuRow::action(14U, 10U, "Disabled Item", enabled=false),
    ],
  }
  let wire = @element.encode_menu_snapshot(snap)
  let decoded = @element.decode_menu_snapshot(wire)
  assert_eq(decoded, snap)

  // Parent-before-child violation rejected
  let bad_parent : @element.MenuSnapshot = {
    revision: 1UL,
    items: [@element.MenuRow::action(1U, 99U, "Orphan")],
  }
  let mut err_parent = false
  let _ = @element.encode_menu_snapshot(bad_parent) catch {
    InvalidParentId(0, 99U) => {
      err_parent = true
      FixedArray::make(0, b'\x00')
    }
    _ => FixedArray::make(0, b'\x00')
  }
  assert_true(err_parent)

  // Duplicate non-zero ID rejected
  let dup_id : @element.MenuSnapshot = {
    revision: 1UL,
    items: [
      @element.MenuRow::submenu(1U, 0U, "File"),
      @element.MenuRow::action(1U, 1U, "Dup"),
    ],
  }
  let mut err_dup_id = false
  let _ = @element.encode_menu_snapshot(dup_id) catch {
    DuplicateItemId(1, 1U) => {
      err_dup_id = true
      FixedArray::make(0, b'\x00')
    }
    _ => FixedArray::make(0, b'\x00')
  }
  assert_true(err_dup_id)

  // Duplicate system shortcut (case-insensitive) rejected (H2 single owner)
  let dup_sc : @element.MenuSnapshot = {
    revision: 1UL,
    items: [
      @element.MenuRow::submenu(1U, 0U, "File"),
      @element.MenuRow::action(
        2U,
        1U,
        "Save",
        shortcut=@element.MenuShortcut::system("s", @engine.mod_meta),
      ),
      @element.MenuRow::action(
        3U,
        1U,
        "Save Dup",
        shortcut=@element.MenuShortcut::system("S", @engine.mod_meta),
      ),
    ],
  }
  let mut err_dup_sc = false
  let _ = @element.encode_menu_snapshot(dup_sc) catch {
    DuplicateSystemShortcut(2, _) => {
      err_dup_sc = true
      FixedArray::make(0, b'\x00')
    }
    _ => FixedArray::make(0, b'\x00')
  }
  assert_true(err_dup_sc)

  // Runtime shortcut encoded with empty native keyEquivalent even if caller fills fields
  let rt_snap : @element.MenuSnapshot = {
    revision: 2UL,
    items: [
      @element.MenuRow::submenu(1U, 0U, "Edit"),
      @element.MenuRow::action(2U, 1U, "Copy", shortcut={
        key: "c",
        modifiers: @engine.mod_meta,
        owner: Runtime,
      }),
    ],
  }
  let rt_wire = @element.encode_menu_snapshot(rt_snap)
  let rt_dec = @element.decode_menu_snapshot(rt_wire)
  assert_eq(
    rt_dec.items[1].shortcut,
    Some(@element.MenuShortcut::runtime_only()),
  )

  // Invalid UTF-8 rejected by decoder
  let bad_utf8 = wire.copy()
  bad_utf8[40] = b'\xFF'
  let mut err_utf8 = false
  let _ = @element.decode_menu_snapshot(bad_utf8) catch {
    InvalidUtf8(0) => {
      err_utf8 = true
      @element.MenuSnapshot::empty()
    }
    _ => @element.MenuSnapshot::empty()
  }
  assert_true(err_utf8)

  // Trailing byte rejected
  let trailing = FixedArray::makei(wire.length() + 1, fn(i) {
    if i < wire.length() {
      wire[i]
    } else {
      b'\x00'
    }
  })
  let mut err_trailing = false
  let _ = @element.decode_menu_snapshot(trailing) catch {
    TrailingBytes(1) => {
      err_trailing = true
      @element.MenuSnapshot::empty()
    }
    _ => @element.MenuSnapshot::empty()
  }
  assert_true(err_trailing)
}

///|
priv struct P32CtxState {
  clicks : Int32
  ctx_hits : Array[(String, Float, Float, UInt32)]
  show_popover : Bool
  dismiss_count : Int32
}

///|
priv enum P32CtxMsg {
  P32Clicked
  P32CtxMenu(String, Float, Float, UInt32)
  P32DismissOverlay
}

///|
test "p32_context_menu_hit_and_cancel_pointer_capture_clears_stuck_press" {
  let app : @element.App[P32CtxState, P32CtxMsg] = {
    update: fn(st, msg) {
      match msg {
        P32Clicked => { ..st, clicks: st.clicks + 1, }
        P32CtxMenu(tag, x, y, seq) => {
          let next = st.ctx_hits.copy()
          next.push((tag, x, y, seq))
          { ..st, ctx_hits: next, }
        }
        P32DismissOverlay =>
          { ..st, show_popover: false, dismiss_count: st.dismiss_count + 1, }
      }
    },
    view: fn(st) {
      let main_layer = @element.div()
        .key(1UL)
        .w_pt(300.0)
        .h_pt(200.0)
        .col()
        .on_context_menu(fn(x, y, seq) { P32CtxMenu("panel", x, y, seq) })
        .child(
          @element.div()
          .key(2UL)
          .w_pt(120.0)
          .h_pt(40.0)
          .on_click(P32Clicked)
          .state(
            @engine.StateMask::active(),
            @engine.patch().bg(@nb.Color::rgba(50, 100, 230, 255)),
          ),
        )
        .child(
          @element.div()
          .key(3UL)
          .w_pt(120.0)
          .h_pt(40.0)
          .on_context_menu(fn(x, y, seq) { P32CtxMenu("inner", x, y, seq) }),
        )
      let overlays : Array[@element.OverlayEntry[P32CtxMsg]] = []
      if st.show_popover {
        overlays.push(
          @element.overlay_entry(
            10UL,
            @element.div()
            .key(10UL)
            .w_pt(100.0)
            .h_pt(80.0)
            .bg(@nb.Color::rgba(38, 38, 46, 255)),
            modal=false,
            dismiss_on_outside=true,
            placement=ViewportOffset(160.0, 10.0),
            on_dismiss=fn(_) { P32DismissOverlay },
          ),
        )
      }
      @element.layer_stack(main_layer, overlays)
    },
    on_host: fn(_) { None },
  }
  let rt = @element.Runtime::new(
    app,
    { clicks: 0, ctx_hits: [], show_popover: false, dismiss_count: 0, },
    300.0,
    200.0,
    1.0,
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.NoopHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let _ = rt.frame_with_host([], 0UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })

  // 1. Primary click on button works even though parent has on_context_menu (ctrl_scroll_only).
  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Pointer(
        1U,
        16_000_000UL,
        1U,
        Down,
        Primary,
        0U,
        20.0,
        20.0,
      ),
      @engine.HostEvent::Pointer(
        1U,
        16_500_000UL,
        1U,
        Up,
        Primary,
        0U,
        20.0,
        20.0,
      ),
    ],
    16_000_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_eq(rt.state().clicks, 1)

  // 2. Left button held down on Button (seq=2), then Right-click (seq=3) on inner target.
  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Pointer(
        1U,
        32_000_000UL,
        2U,
        Down,
        Primary,
        0U,
        20.0,
        20.0,
      ),
      @engine.HostEvent::Pointer(
        1U,
        32_500_000UL,
        3U,
        Down,
        Secondary,
        0U,
        20.0,
        60.0,
      ),
    ],
    32_000_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_true(rt.scene().captured_pointer().is_present())
  assert_eq(rt.state().ctx_hits.length(), 1)
  assert_eq(rt.state().ctx_hits[0], ("inner", 20.0, 60.0, 3U))

  // Outer safe point cancels pointer capture BEFORE native activePointerSeqs clear & popup!
  let prev_seq = rt.cancel_pointer_capture()
  assert_eq(prev_seq, 2U)
  assert_true(!rt.scene().captured_pointer().is_present())
  assert_true(!rt.scene().hovered_id().is_present())

  // Late Primary Up (seq=2) must NOT fire a phantom click on Button.
  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Pointer(
        1U,
        48_000_000UL,
        2U,
        Up,
        Primary,
        0U,
        20.0,
        20.0,
      ),
    ],
    48_000_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_eq(rt.state().clicks, 1)

  // Right-click on Button (no context_menu on button itself) bubbles to parent "panel".
  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Pointer(
        1U,
        64_000_000UL,
        4U,
        Down,
        Secondary,
        0U,
        20.0,
        20.0,
      ),
    ],
    64_000_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_eq(rt.state().ctx_hits.length(), 2)
  assert_eq(rt.state().ctx_hits[1], ("panel", 20.0, 20.0, 4U))

  // Non-modal overlay: right-click INSIDE overlay does NOT leak through to main "panel".
  let rt_ov = @element.Runtime::new(
    app,
    { clicks: 0, ctx_hits: [], show_popover: true, dismiss_count: 0, },
    300.0,
    200.0,
    1.0,
  )
  let _ = rt_ov.frame_with_host([], 0UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  let _ = rt_ov.frame_with_host(
    [
      @engine.HostEvent::Pointer(
        1U,
        16_000_000UL,
        10U,
        Down,
        Secondary,
        0U,
        180.0,
        30.0,
      ),
    ],
    16_000_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_eq(rt_ov.state().ctx_hits.length(), 0)
  assert_eq(rt_ov.state().dismiss_count, 0)
  // Right-click OUTSIDE popover at (20, 20): dismisses popover, does NOT open context menu.
  let _ = rt_ov.frame_with_host(
    [
      @engine.HostEvent::Pointer(
        1U,
        32_000_000UL,
        11U,
        Down,
        Secondary,
        0U,
        20.0,
        20.0,
      ),
    ],
    32_000_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_eq(rt_ov.state().dismiss_count, 1)
  assert_eq(rt_ov.state().ctx_hits.length(), 0)
}

///|
test "p32_deterministic_dialog_port_lifecycle_and_window_close_preservation" {
  let port = @element.DeterministicDialogPort::new()
  let spec = @element.FileDialogSpec::new(title="Open File", allowed_extensions=[
    "mbt", "md",
  ])
  let req1 = match port.begin_file_dialog(1U, OpenOne, spec) {
    Ok(id) => id
    Err(_) => abort("expected req1")
  }
  assert_eq(req1, 1UL)
  assert_true(port.is_pending(req1))
  assert_true(port.begin_file_dialog(1U, Save, spec) is Err("dialog_busy"))
  let req2 = match port.begin_file_dialog(2U, OpenMany, spec) {
    Ok(id) => id
    Err(_) => abort("expected req2")
  }
  assert_eq(req2, 2UL)

  // Finalize req1 as Selected, then close window 1 -> MUST NOT overwrite Selected!
  assert_true(port.complete_selected(req1, ["/tmp/a.mbt"]))
  assert_true(!port.is_pending(req1))
  assert_true(!port.on_window_closed(1U))
  assert_true(!port.cancel_file_dialog(req1))
  assert_eq(port.result_of(req1), Some(Selected(["/tmp/a.mbt"])))

  // Close window 2 while req2 is still Pending -> cancels Pending, stale completion ignored!
  assert_true(port.on_window_closed(2U))
  assert_true(!port.complete_selected(req2, ["/tmp/stale.mbt"]))
  assert_eq(port.result_of(req2), Some(Cancelled))

  let cmds = port.drain_commands()
  assert_eq(cmds.length(), 2)
  assert_eq(cmds[0], DialogCompleted(1UL, Selected(["/tmp/a.mbt"])))
  assert_eq(cmds[1], DialogCompleted(2UL, Cancelled))
  assert_eq(port.drain_commands().length(), 0)

  // Window 1 can open a fresh dialog after req1 finalized; ID never reused
  let req3 = match port.begin_file_dialog(1U, Save, spec) {
    Ok(id) => id
    Err(_) => abort("expected req3")
  }
  assert_eq(req3, 3UL)
  assert_true(port.cancel_file_dialog(req3))
  assert_eq(port.drain_commands(), [DialogCompleted(3UL, Cancelled)])
}

///|
test "p32_h2_system_shortcut_whitelist_forbids_cmd_m_and_non_ascii" {
  // System Cmd+M MUST be rejected (strictly Runtime-owned per §2.2.1).
  let cmd_m : @element.MenuSnapshot = {
    revision: 1UL,
    items: [
      @element.MenuRow::submenu(1U, 0U, "Window"),
      @element.MenuRow::action(
        2U,
        1U,
        "Minimize",
        shortcut=@element.MenuShortcut::system("m", @engine.mod_meta),
      ),
    ],
  }
  let mut err_m = false
  let _ = @element.encode_menu_snapshot(cmd_m) catch {
    InvalidShortcut(1, _) => {
      err_m = true
      FixedArray::make(0, b'\x00')
    }
    _ => FixedArray::make(0, b'\x00')
  }
  assert_true(err_m)

  // Non-ASCII É / é MUST be rejected identically to native C validator.
  let non_ascii : @element.MenuSnapshot = {
    revision: 1UL,
    items: [
      @element.MenuRow::submenu(1U, 0U, "File"),
      @element.MenuRow::action(
        2U,
        1U,
        "Accent",
        shortcut=@element.MenuShortcut::system("É", @engine.mod_meta),
      ),
    ],
  }
  let mut err_accent = false
  let _ = @element.encode_menu_snapshot(non_ascii) catch {
    InvalidShortcut(1, _) => {
      err_accent = true
      FixedArray::make(0, b'\x00')
    }
    _ => FixedArray::make(0, b'\x00')
  }
  assert_true(err_accent)

  // Bare key without Cmd MUST be rejected.
  let bare_q : @element.MenuSnapshot = {
    revision: 1UL,
    items: [
      @element.MenuRow::submenu(1U, 0U, "App"),
      @element.MenuRow::action(
        2U,
        1U,
        "Quit",
        shortcut=@element.MenuShortcut::system("q", 0U),
      ),
    ],
  }
  let mut err_bare = false
  let _ = @element.encode_menu_snapshot(bare_q) catch {
    InvalidShortcut(1, _) => {
      err_bare = true
      FixedArray::make(0, b'\x00')
    }
    _ => FixedArray::make(0, b'\x00')
  }
  assert_true(err_bare)
}

///|
test "p32_context_menu_overlapping_siblings_bubbles_to_parent_not_covered_sibling" {
  // Parent P has on_context_menu("parent"); Back sibling B has on_context_menu("back");
  // Front sibling F (translated over B) has on_click only -> right-click on overlap MUST
  // bubble from F to P ("parent"), NEVER leaking through F into covered sibling B!
  let app : @element.App[P32CtxState, P32CtxMsg] = {
    update: fn(st, msg) {
      match msg {
        P32Clicked => { ..st, clicks: st.clicks + 1, }
        P32CtxMenu(tag, x, y, seq) => {
          let next = st.ctx_hits.copy()
          next.push((tag, x, y, seq))
          { ..st, ctx_hits: next, }
        }
        P32DismissOverlay => st
      }
    },
    view: fn(_st) {
      @element.div()
      .key(1UL)
      .w_pt(200.0)
      .h_pt(200.0)
      .col()
      .on_context_menu(fn(x, y, seq) { P32CtxMenu("parent", x, y, seq) })
      .child(
        @element.div()
        .key(2UL)
        .w_pt(100.0)
        .h_pt(50.0)
        .on_context_menu(fn(x, y, seq) { P32CtxMenu("covered_back", x, y, seq) }),
      )
      .child(
        @element.div()
        .key(3UL)
        .w_pt(100.0)
        .h_pt(50.0)
        .translate(0.0, -50.0)
        .on_click(P32Clicked),
      )
    },
    on_host: fn(_) { None },
  }
  let rt = @element.Runtime::new(
    app,
    { clicks: 0, ctx_hits: [], show_popover: false, dismiss_count: 0, },
    200.0,
    200.0,
    1.0,
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.NoopHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let _ = rt.frame_with_host([], 0UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  // Primary click at (25, 25) hits front sibling F (translated onto y=0..50).
  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Pointer(
        1U,
        10_000_000UL,
        1U,
        Down,
        Primary,
        0U,
        25.0,
        25.0,
      ),
      @engine.HostEvent::Pointer(
        1U,
        10_500_000UL,
        1U,
        Up,
        Primary,
        0U,
        25.0,
        25.0,
      ),
    ],
    10_500_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_eq(rt.state().clicks, 1)

  // Secondary Down at the exact same overlap point (25, 25) MUST hit "parent", NOT "covered_back"!
  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Pointer(
        1U,
        20_000_000UL,
        2U,
        Down,
        Secondary,
        0U,
        25.0,
        25.0,
      ),
    ],
    20_000_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_eq(rt.state().ctx_hits.length(), 1)
  assert_eq(rt.state().ctx_hits[0], ("parent", 25.0, 25.0, 2U))
}

///|
priv struct P32EditState {
  ed : @engine.TextEditState
}

///|
priv enum P32EditMsg {
  P32EditChanged(@engine.TextEditState)
}

///|
test "p32_standard_edit_menu_actions_select_copy_cut_paste" {
  let app : @element.App[P32EditState, P32EditMsg] = {
    update: fn(_st, msg) {
      match msg {
        P32EditChanged(ed) => { ed, }
      }
    },
    view: fn(st) {
      @element.div()
      .key(1UL)
      .w_pt(300.0)
      .h_pt(100.0)
      .child(
        @element.text_input(
          st.ed,
          fn(next) { P32EditChanged(next) },
          multiline=true,
        )
        .key(2UL)
        .w_pt(280.0)
        .h_pt(60.0),
      )
    },
    on_host: fn(_) { None },
  }
  let rt = @element.Runtime::new(
    app,
    { ed: @engine.TextEditState::new(text="Hello World"), },
    300.0,
    100.0,
    1.0,
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.NoopHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let _ = rt.frame_with_host([], 0UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  // Focus text input via primary click
  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Pointer(
        1U,
        10_000_000UL,
        1U,
        Down,
        Primary,
        0U,
        20.0,
        20.0,
      ),
      @engine.HostEvent::Pointer(
        1U,
        10_500_000UL,
        1U,
        Up,
        Primary,
        0U,
        20.0,
        20.0,
      ),
    ],
    10_500_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_true(rt.apply_standard_edit(SelectAll, host, clip))
  assert_eq(rt.state().ed.selected_text(), "Hello World")
  assert_true(rt.apply_standard_edit(Copy, host, clip))
  assert_eq(@element.ClipboardPort::get_text(clip), "Hello World")
  assert_true(rt.apply_standard_edit(Cut, host, clip))
  assert_eq(rt.state().ed.text, "")
  assert_true(@element.ClipboardPort::set_text(clip, "NativeBit"))
  assert_true(rt.apply_standard_edit(Paste, host, clip))
  assert_eq(rt.state().ed.text, "NativeBit")
}
