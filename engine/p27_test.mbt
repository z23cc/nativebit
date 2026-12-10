///|
test "p27: normalize_chord, chord_char, chord_key & is_cancel_chord bit layout" {
  // Synthetic IME keycode always normalizes to 0U (never matches).
  assert_eq(
    @engine.normalize_chord(@engine.key_code_synthetic_ime, 0U, "k"),
    0U,
  )
  assert_eq(@engine.chord_key(0U, @engine.key_code_synthetic_ime), 0U)
  // Tab (48) cannot be bound as a keymap chord.
  assert_eq(@engine.chord_key(0U, 48U), 0U)
  assert_eq(@engine.chord_key(@engine.mod_shift, 48U), 0U)
  // Return (36) and Numpad Enter (76) normalize identically to KEY(36).
  let ret_chord = @engine.chord_key(0U, 36U)
  assert_eq(@engine.chord_key(0U, 76U), ret_chord)
  assert_eq(@engine.normalize_chord(36U, 0U, "\r"), ret_chord)
  assert_eq(@engine.normalize_chord(76U, 0U, "\r"), ret_chord)
  // Function keys stay in KEY namespace even if unmod_chars happens to be printable ASCII.
  let esc_chord = @engine.chord_key(0U, 53U)
  assert_eq(@engine.normalize_chord(53U, 0U, "x"), esc_chord)
  // Printable ASCII letters fold A-Z -> a-z in CHAR namespace.
  let cmd_k = @engine.chord_char(@engine.mod_meta, 'k')
  assert_eq(@engine.chord_char(@engine.mod_meta, 'K'), cmd_k)
  assert_eq(@engine.normalize_chord(40U, @engine.mod_meta, "K"), cmd_k)
  assert_eq(@engine.normalize_chord(40U, @engine.mod_meta, "k"), cmd_k)
  // CHAR and KEY namespaces never collide.
  assert_true(cmd_k != @engine.chord_key(@engine.mod_meta, 107U))
  // Non-ASCII / empty / multi-char unmod_chars falls back to KEY(keycode).
  assert_eq(
    @engine.normalize_chord(12U, @engine.mod_meta, ""),
    @engine.chord_key(@engine.mod_meta, 12U),
  )
  assert_eq(
    @engine.normalize_chord(12U, @engine.mod_meta, "ab"),
    @engine.chord_key(@engine.mod_meta, 12U),
  )
  assert_eq(
    @engine.normalize_chord(12U, @engine.mod_meta, "й"),
    @engine.chord_key(@engine.mod_meta, 12U),
  )
  // Cancel chord: strictly unmodified Esc or exact meta + '.'; never Cmd+Shift+. or Shift+Esc.
  assert_true(@engine.is_cancel_chord(esc_chord))
  assert_true(
    @engine.is_cancel_chord(@engine.normalize_chord(47U, @engine.mod_meta, ".")),
  )
  assert_false(
    @engine.is_cancel_chord(@engine.normalize_chord(53U, @engine.mod_shift, "")),
  )
  assert_false(
    @engine.is_cancel_chord(
      @engine.normalize_chord(47U, @engine.mod_meta | @engine.mod_shift, "."),
    ),
  )
  assert_false(
    @engine.is_cancel_chord(
      @engine.normalize_chord(47U, @engine.mod_meta | @engine.mod_shift, ">"),
    ),
  )
}

///|
test "p27: accepted_keymap ignores clip culling, bubbles up to Trap, and falls back to last Trap" {
  let scene = @engine.Scene::new()
  let arena = @engine.FrameArena::new()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let cmd_k = @engine.chord_char(@engine.mod_meta, 'k')
  let cmd_s = @engine.chord_char(@engine.mod_meta, 's')
  let esc = @engine.chord_key(0U, 53U)

  // Root (keymap Cmd+K -> 1, Cmd+S -> 2)
  //   ├── Zero-clipped panel (keymap Cmd+S -> 20) -- would be culled from accepted_hits!
  //   │     └── Child focusable button (key 101)
  //   └── Modal Trap + Dismissible (keymap Cmd+K -> 10)
  //         └── Modal button (key 201)
  let root = arena.push_box(
    -1,
    1UL,
    @engine.LayoutStyle::default().with_w(Pt(400.0)).with_h(Pt(300.0)),
    None,
    0,
    0,
  )
  arena.set_keymap_bindings(root, [(cmd_k, 1U), (cmd_s, 2U)])

  let zero_clip = arena.push_box(
    root,
    2UL,
    {
      ..@engine.LayoutStyle::default().with_w(Pt(0.0)).with_h(Pt(0.0)),
      overflow: Clip,
    },
    None,
    0,
    1,
  )
  arena.set_keymap_bindings(zero_clip, [(cmd_s, 20U)])
  let _ = arena.push_box(
    zero_clip,
    101UL,
    @engine.LayoutStyle::default().with_w(Pt(50.0)).with_h(Pt(30.0)),
    None,
    -1,
    -1,
    control_flags=@engine.ctrl_focusable,
  )

  let modal = arena.push_box(
    root,
    3UL,
    @engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(150.0)),
    None,
    0,
    2,
  )
  arena.set_focus_scope(modal, @engine.scope_trap | @engine.scope_dismissible)
  arena.set_keymap_bindings(modal, [(cmd_k, 10U)])
  let _ = arena.push_box(
    modal,
    201UL,
    @engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(30.0)),
    None,
    -1,
    -1,
    control_flags=@engine.ctrl_focusable,
  )
  arena.set_root(root)
  let pf1 = scene.focused_id()
  scene.reconcile(arena)
  scene.sync_cold_after_reconcile(arena, pf1)
  scene.layout(400.0, 300.0, shaper)
  let _ = scene.encode(400.0, 300.0, 1.0, @nb.Color::rgb(0, 0, 0))
  scene.on_submit_result(Accepted, 400.0, 300.0)
  scene.publish_accepted_keymap()

  // All 5 nodes are in accepted_keymap (including the zero-clipped subtree!).
  assert_eq(scene.accepted_keymap_node_count(), 5)

  // Focus is invalid/outside Trap -> falls back to active Trap (modal):
  // Cmd+K hits modal (cmd 10); Cmd+S stops at modal Trap and does NOT leak to root (cmd 2)!
  let modal_id = scene.find_by_key(3UL)
  assert_eq(scene.resolve_keymap_dispatch(cmd_k), Command(modal_id, 0, 2, 10U))
  assert_eq(scene.resolve_keymap_dispatch(cmd_s), NoMatch)
  assert_eq(scene.resolve_keymap_dispatch(esc), Dismiss(modal_id, 0, 2))
  // Cmd+Shift+. does NOT dismiss.
  assert_eq(
    scene.resolve_keymap_dispatch(
      @engine.normalize_chord(47U, @engine.mod_meta | @engine.mod_shift, "."),
    ),
    NoMatch,
  )
  // Cmd+. DOES dismiss.
  assert_eq(
    scene.resolve_keymap_dispatch(
      @engine.normalize_chord(47U, @engine.mod_meta, "."),
    ),
    Dismiss(modal_id, 0, 2),
  )

  // Now remove the modal and make zero_clip visible first so Tab focuses child (101),
  // then shrink zero_clip back to 0x0 Clip (simulating a focused node scrolled/clipped out).
  arena.clear()
  let root2 = arena.push_box(
    -1,
    1UL,
    @engine.LayoutStyle::default().with_w(Pt(400.0)).with_h(Pt(300.0)),
    None,
    0,
    0,
  )
  arena.set_keymap_bindings(root2, [(cmd_k, 1U), (cmd_s, 2U)])
  let vis_panel = arena.push_box(
    root2,
    2UL,
    {
      ..@engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(40.0)),
      overflow: Clip,
    },
    None,
    0,
    1,
  )
  arena.set_keymap_bindings(vis_panel, [(cmd_s, 20U)])
  let _ = arena.push_box(
    vis_panel,
    101UL,
    @engine.LayoutStyle::default().with_w(Pt(50.0)).with_h(Pt(30.0)),
    None,
    -1,
    -1,
    control_flags=@engine.ctrl_focusable,
  )
  arena.set_root(root2)
  let pf1 = scene.focused_id()
  scene.reconcile(arena)
  scene.sync_cold_after_reconcile(arena, pf1)
  scene.layout(400.0, 300.0, shaper)
  assert_true(scene.apply_tab_in_scope(false, 400.0, 300.0))
  let child_id = scene.find_by_key(101UL)
  assert_eq(scene.focused_id(), child_id)

  // Shrink panel to 0x0 Clip while keeping the same StableId focused!
  arena.clear()
  let root3 = arena.push_box(
    -1,
    1UL,
    @engine.LayoutStyle::default().with_w(Pt(400.0)).with_h(Pt(300.0)),
    None,
    0,
    0,
  )
  arena.set_keymap_bindings(root3, [(cmd_k, 1U), (cmd_s, 2U)])
  let zero_clip2 = arena.push_box(
    root3,
    2UL,
    {
      ..@engine.LayoutStyle::default().with_w(Pt(0.0)).with_h(Pt(0.0)),
      overflow: Clip,
    },
    None,
    0,
    1,
  )
  arena.set_keymap_bindings(zero_clip2, [(cmd_s, 20U)])
  let _ = arena.push_box(
    zero_clip2,
    101UL,
    @engine.LayoutStyle::default().with_w(Pt(50.0)).with_h(Pt(30.0)),
    None,
    -1,
    -1,
    control_flags=@engine.ctrl_focusable,
  )
  arena.set_root(root3)
  let pf1 = scene.focused_id()
  scene.reconcile(arena)
  scene.sync_cold_after_reconcile(arena, pf1)
  scene.layout(400.0, 300.0, shaper)
  let _ = scene.encode(400.0, 300.0, 1.0, @nb.Color::rgb(0, 0, 0))
  scene.on_submit_result(Accepted, 400.0, 300.0)
  scene.publish_accepted_keymap()

  let zero_clip_id = scene.find_by_key(2UL)
  let root_id = scene.find_by_key(1UL)
  assert_eq(scene.focused_id(), child_id)
  // Even though zero_clip2 has 0x0 clip (culled from accepted_hits), child still bubbles!
  assert_eq(
    scene.resolve_keymap_dispatch(cmd_s),
    Command(zero_clip_id, 0, 1, 20U),
  )
  assert_eq(scene.resolve_keymap_dispatch(cmd_k), Command(root_id, 0, 0, 1U))
}

///|
test "p27: apply_tab_in_scope Trap wrapping, empty Trap, and Roving single-stop + arrows" {
  let scene = @engine.Scene::new()
  let arena = @engine.FrameArena::new()
  let shaper = @engine.DeterministicMetricsShaper::new()

  // Root -> BtnA (10) -> RovingH [Tab1 (21), Tab2 (22), Tab3 (23)] -> BtnB (30)
  let root = arena.push_box(
    -1,
    1UL,
    {
      ..@engine.LayoutStyle::default().with_w(Pt(400.0)).with_h(Pt(300.0)),
      direction: Column,
    },
    None,
    -1,
    -1,
  )
  let _ = arena.push_box(
    root,
    10UL,
    @engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(24.0)),
    None,
    -1,
    -1,
    control_flags=@engine.ctrl_focusable,
  )
  let toolbar = arena.push_box(
    root,
    20UL,
    {
      ..@engine.LayoutStyle::default().with_w(Pt(240.0)).with_h(Pt(24.0)),
      direction: Row,
    },
    None,
    -1,
    -1,
  )
  arena.set_focus_group(toolbar, @engine.focus_group_roving_h)
  for k in [21UL, 22UL, 23UL] {
    let _ = arena.push_box(
      toolbar,
      k,
      @engine.LayoutStyle::default().with_w(Pt(60.0)).with_h(Pt(24.0)),
      None,
      -1,
      -1,
      control_flags=@engine.ctrl_focusable,
    )
  }
  let _ = arena.push_box(
    root,
    30UL,
    @engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(24.0)),
    None,
    -1,
    -1,
    control_flags=@engine.ctrl_focusable,
  )
  arena.set_root(root)
  let pf1 = scene.focused_id()
  scene.reconcile(arena)
  scene.sync_cold_after_reconcile(arena, pf1)
  scene.layout(400.0, 300.0, shaper)

  let btn_a = scene.find_by_key(10UL)
  let t1 = scene.find_by_key(21UL)
  let t2 = scene.find_by_key(22UL)
  let t3 = scene.find_by_key(23UL)
  let btn_b = scene.find_by_key(30UL)

  // Tab: None -> BtnA -> Tab1 -> (Right -> Tab2 -> End -> Tab3 -> Home -> Tab1 -> Right -> Tab2) -> BtnB -> BtnA -> Tab2 (remembered!)
  assert_true(scene.apply_tab_in_scope(false, 400.0, 300.0))
  assert_eq(scene.focused_id(), btn_a)
  assert_true(scene.apply_tab_in_scope(false, 400.0, 300.0))
  assert_eq(scene.focused_id(), t1)
  // Up/Down ignored by horizontal roving group
  assert_false(scene.apply_roving_arrow(125U, 400.0, 300.0))
  assert_false(scene.apply_roving_arrow(126U, 400.0, 300.0))
  // Right -> Tab2, End -> Tab3, Home -> Tab1, Right -> Tab2
  assert_true(scene.apply_roving_arrow(124U, 400.0, 300.0))
  assert_eq(scene.focused_id(), t2)
  assert_true(scene.apply_roving_arrow(119U, 400.0, 300.0))
  assert_eq(scene.focused_id(), t3)
  assert_true(scene.apply_roving_arrow(115U, 400.0, 300.0))
  assert_eq(scene.focused_id(), t1)
  assert_true(scene.apply_roving_arrow(124U, 400.0, 300.0))
  assert_eq(scene.focused_id(), t2)
  // Tab exits roving group directly to BtnB (single Tab stop)
  assert_true(scene.apply_tab_in_scope(false, 400.0, 300.0))
  assert_eq(scene.focused_id(), btn_b)
  // Shift+Tab returns to remembered Tab2 (not Tab1!)
  assert_true(scene.apply_tab_in_scope(true, 400.0, 300.0))
  assert_eq(scene.focused_id(), t2)

  // Now mount an empty Trap scope: Tab must be consumed without escaping to BtnA/BtnB!
  arena.clear()
  let r2 = arena.push_box(
    -1,
    1UL,
    {
      ..@engine.LayoutStyle::default().with_w(Pt(400.0)).with_h(Pt(300.0)),
      direction: Column,
    },
    None,
    -1,
    -1,
  )
  let _ = arena.push_box(
    r2,
    10UL,
    @engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(24.0)),
    None,
    -1,
    -1,
    control_flags=@engine.ctrl_focusable,
  )
  let empty_trap = arena.push_box(
    r2,
    99UL,
    @engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(100.0)),
    None,
    -1,
    -1,
  )
  arena.set_focus_scope(empty_trap, @engine.scope_trap)
  arena.set_root(r2)
  let pf1 = scene.focused_id()
  scene.reconcile(arena)
  scene.sync_cold_after_reconcile(arena, pf1)
  scene.layout(400.0, 300.0, shaper)
  let _ = scene.settle_focus_scopes(400.0, 300.0)
  // Focus pulled out of outside nodes into invalid (since Trap has 0 focusables)
  assert_false(scene.focused_id().is_present())
  // Tab inside empty Trap is consumed and does NOT escape to BtnA
  assert_true(scene.apply_tab_in_scope(false, 400.0, 300.0))
  assert_false(scene.focused_id().is_present())
}

///|
test "p27: settle_focus_scopes AutoFocus > Restore and Restore on unmount" {
  let scene = @engine.Scene::new()
  let arena = @engine.FrameArena::new()
  let shaper = @engine.DeterministicMetricsShaper::new()

  // Frame 1: outer BtnA focused
  let r1 = arena.push_box(
    -1,
    1UL,
    {
      ..@engine.LayoutStyle::default().with_w(Pt(400.0)).with_h(Pt(300.0)),
      direction: Column,
    },
    None,
    -1,
    -1,
  )
  let _ = arena.push_box(
    r1,
    10UL,
    @engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(24.0)),
    None,
    -1,
    -1,
    control_flags=@engine.ctrl_focusable,
  )
  arena.set_root(r1)
  let pf1 = scene.focused_id()
  scene.reconcile(arena)
  scene.sync_cold_after_reconcile(arena, pf1)
  scene.layout(400.0, 300.0, shaper)
  let btn_a = scene.find_by_key(10UL)
  assert_true(scene.apply_tab_in_scope(false, 400.0, 300.0))
  assert_eq(scene.focused_id(), btn_a)

  // Frame 2: mount modal (Trap | AutoFocus | Restore) containing BtnM
  arena.clear()
  let r2 = arena.push_box(
    -1,
    1UL,
    {
      ..@engine.LayoutStyle::default().with_w(Pt(400.0)).with_h(Pt(300.0)),
      direction: Column,
    },
    None,
    -1,
    -1,
  )
  let _ = arena.push_box(
    r2,
    10UL,
    @engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(24.0)),
    None,
    -1,
    -1,
    control_flags=@engine.ctrl_focusable,
  )
  let modal = arena.push_box(
    r2,
    50UL,
    @engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(100.0)),
    None,
    -1,
    -1,
  )
  arena.set_focus_scope(
    modal,
    @engine.scope_trap | @engine.scope_autofocus | @engine.scope_restore,
  )
  let _ = arena.push_box(
    modal,
    51UL,
    @engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(24.0)),
    None,
    -1,
    -1,
    control_flags=@engine.ctrl_focusable,
  )
  arena.set_root(r2)
  let pf1 = scene.focused_id()
  scene.reconcile(arena)
  scene.sync_cold_after_reconcile(arena, pf1)
  scene.layout(400.0, 300.0, shaper)
  assert_true(scene.settle_focus_scopes(400.0, 300.0))
  let btn_m = scene.find_by_key(51UL)
  assert_eq(scene.focused_id(), btn_m)

  // Frame 3: unmount modal -> Restore returns focus to BtnA!
  arena.clear()
  let r3 = arena.push_box(
    -1,
    1UL,
    {
      ..@engine.LayoutStyle::default().with_w(Pt(400.0)).with_h(Pt(300.0)),
      direction: Column,
    },
    None,
    -1,
    -1,
  )
  let _ = arena.push_box(
    r3,
    10UL,
    @engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(24.0)),
    None,
    -1,
    -1,
    control_flags=@engine.ctrl_focusable,
  )
  arena.set_root(r3)
  let pf1 = scene.focused_id()
  scene.reconcile(arena)
  scene.sync_cold_after_reconcile(arena, pf1)
  scene.layout(400.0, 300.0, shaper)
  assert_true(scene.settle_focus_scopes(400.0, 300.0))
  assert_eq(scene.focused_id(), btn_a)
}
