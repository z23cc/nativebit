///|
fn persist_parity_frame(d : @signal.SceneDriver) -> Unit {
  let out = d.begin_frame_ext(
    400.0,
    400.0,
    1.0,
    @nb.Color::rgb(0, 0, 0),
    @engine.DeterministicMetricsShaper::new(),
  )
  if out is Staged(_) {
    d.on_submit_result_ext(Accepted)
  }
}

///|
fn mount_plain_scroll_box(
  sc : @signal.Scope,
  scene : @engine.Scene,
  parent : @signal.NodeHandle,
  key : UInt64,
) -> @signal.NodeHandle {
  let box = @signal.NodeHandle::box(sc, scene, key, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(160.0)).with_h(Pt(100.0)),
    direction: Column,
    overflow: Clip,
    flex_shrink: 0.0,
  })
  let tall = @signal.NodeHandle::box(sc, scene, 0UL, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(400.0)).with_h(Pt(600.0)),
    flex_shrink: 0.0,
  })
  ignore(box.append(tall))
  ignore(parent.append(box))
  box
}

///|
test "persist_parity: codec escaping, malformed/corrupt bundles, version mismatch, and hooks.restore=false drop whole bundle" {
  // Escape / unescape backslash, LF, CR with exact scroll bit patterns.
  let sx = 13.375
  let sy = 42.1
  let slice : @engine.UiPersistSlice = {
    version: @engine.ui_persist_slice_version,
    focused_key: 0xDEAD_BEEFUL,
    scrolls: [
      PlainScroll(
        0x11UL,
        sx.reinterpret_as_uint64(),
        sy.reinterpret_as_uint64(),
      ),
    ],
  }
  let raw_payload = "line1\nline2\r\npath\\to\\file"
  let encoded = @signal_persist.encode_persist_bundle(7, raw_payload, slice)
  let (ver, dec_payload, dec_slice) = @signal_persist.decode_persist_bundle(
    encoded,
  ).unwrap()
  assert_eq(ver, 7)
  assert_eq(dec_payload, raw_payload)
  assert_eq(dec_slice, slice)

  // Corrupted/malformed bundles all decode to None.
  assert_true(@signal_persist.decode_persist_bundle("") is None)
  assert_true(
    @signal_persist.decode_persist_bundle("NBPS 2 7 1 0 0\nA ok") is None,
  )
  assert_true(
    @signal_persist.decode_persist_bundle("NBPS 1 7 99 0 0\nA ok") is None,
  )
  assert_true(
    @signal_persist.decode_persist_bundle("NBPS 1 7 1 0 1\nA ok") is None,
  )
  assert_true(
    @signal_persist.decode_persist_bundle("NBPS 1 7 1 zzzz 0\nA ok") is None,
  )
  assert_true(
    @signal_persist.decode_persist_bundle("NBPS 1 7 1 0 1\nX 1 2 3\nA ok")
    is None,
  )
  assert_true(
    @signal_persist.decode_persist_bundle("NBPS 1 7 1 0 0\nA bad\\x") is None,
  )
  assert_true(
    @signal_persist.decode_persist_bundle("NBPS 1 7 1 0 0\nA trail\\") is None,
  )

  // SignalPersist drops whole bundle when version differs OR hooks.restore returns false.
  let d = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=400.0,
    viewport_h=400.0,
  )
  let root = d.mount_root(1UL).unwrap()
  let ext = @signal.WorkbenchExt::new(d)
  let scroll_box = mount_plain_scroll_box(root.scope(), d.scene(), root, 0x11UL)
  let app = Ref("keep")
  let persist = @signal_persist.SignalPersist::new(ext, hooks={
    version: 7,
    persist: () => app.val,
    restore: s => {
      if s == "accept" {
        app.val = s
        true
      } else {
        false
      }
    },
  })
  assert_true(ext.install())
  persist_parity_frame(d)

  // hooks.restore rejects payload -> version_mismatch=true, plain scroll NOT applied.
  let rep_reject = persist.restore(encoded)
  assert_true(rep_reject.version_mismatch)
  assert_false(rep_reject.app_restored)
  assert_eq(app.val, "keep")
  assert_false(d.ext_needs_frame())
  persist_parity_frame(d)
  assert_eq(d.scene().scroll_offset_d(scroll_box.id()), Some((0.0, 0.0)))

  // Foreign app version -> dropped whole.
  let wrong_ver = @signal_persist.encode_persist_bundle(8, "accept", slice)
  assert_true(persist.restore(wrong_ver).version_mismatch)
  assert_eq(app.val, "keep")
}

///|
test "persist_parity: plain scroll bitwise exact round-trip, focus restore, and var list without duplicate PlainScroll" {
  let plain_key = 0x101UL
  let focus_key = 0x102UL
  let vl_key = 0x103UL
  let exact_sx = 17.3
  let exact_sy = 142.1

  // Source window: plain scroll + focus + var list.
  let d1 = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=400.0,
    viewport_h=400.0,
  )
  let r1 = d1
    .mount_root(1UL, layout={
      ..@engine.LayoutStyle::default().with_w(Pt(400.0)).with_h(Pt(400.0)),
      direction: Column,
    })
    .unwrap()
  let ext1 = @signal.WorkbenchExt::new(d1)
  let sb1 = mount_plain_scroll_box(r1.scope(), d1.scene(), r1, plain_key)
  let btn1 = @signal.NodeHandle::box(
    r1.scope(),
    d1.scene(),
    focus_key,
    layout=@engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(30.0)),
  )
  ignore(d1.scene().set_control_flags(btn1.id(), @engine.ctrl_focusable))
  ignore(r1.append(btn1))
  let vl1 = @signal.mount_var_list(
    ext1,
    r1.scope(),
    r1,
    vl_key,
    viewport_h=200.0,
    () => 120,
    (sc, row, i) => {
      let cell = @signal.NodeHandle::box(
        sc,
        d1.scene(),
        0UL,
        layout=@engine.LayoutStyle::default().with_h(
          Pt(Float::from_int(30 + i % 4 * 15)),
        ),
      )
      ignore(row.append(cell))
    },
  )
  let p1 = @signal_persist.SignalPersist::new(ext1)
  p1.track_var_list(vl1)
  assert_true(ext1.install())
  persist_parity_frame(d1)

  ignore(d1.scene().apply_scroll_request(sb1.id(), exact_sx, exact_sy))
  assert_true(d1.focus_id(btn1.id()))
  vl1.restore_anchor(25, 11.5)
  persist_parity_frame(d1)
  persist_parity_frame(d1)

  let bundle = p1.export_bundle()
  let (_, _, ui_slice) = @signal_persist.decode_persist_bundle(bundle).unwrap()
  assert_eq(ui_slice.focused_key, focus_key)
  let mut var_count = 0
  let mut vl_plain_dup = 0
  for sc in ui_slice.scrolls {
    match sc {
      VirtualListAnchor(k, _, _, rh) if k == vl_key => {
        assert_eq(rh, 0UL)
        var_count = var_count + 1
      }
      PlainScroll(k, _, _) if k == vl_key => vl_plain_dup = vl_plain_dup + 1
      _ => ()
    }
  }
  assert_eq(var_count, 1)
  assert_eq(vl_plain_dup, 0)

  // Target cold-boot window: verify bitwise exact plain scroll, focus, and var list anchor.
  let d2 = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=400.0,
    viewport_h=400.0,
  )
  let r2 = d2
    .mount_root(1UL, layout={
      ..@engine.LayoutStyle::default().with_w(Pt(400.0)).with_h(Pt(400.0)),
      direction: Column,
    })
    .unwrap()
  let ext2 = @signal.WorkbenchExt::new(d2)
  let sb2 = mount_plain_scroll_box(r2.scope(), d2.scene(), r2, plain_key)
  let btn2 = @signal.NodeHandle::box(
    r2.scope(),
    d2.scene(),
    focus_key,
    layout=@engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(30.0)),
  )
  ignore(d2.scene().set_control_flags(btn2.id(), @engine.ctrl_focusable))
  ignore(r2.append(btn2))
  let vl2 = @signal.mount_var_list(
    ext2,
    r2.scope(),
    r2,
    vl_key,
    viewport_h=200.0,
    () => 120,
    (sc, row, i) => {
      let cell = @signal.NodeHandle::box(
        sc,
        d2.scene(),
        0UL,
        layout=@engine.LayoutStyle::default().with_h(
          Pt(Float::from_int(30 + i % 4 * 15)),
        ),
      )
      ignore(row.append(cell))
    },
  )
  let p2 = @signal_persist.SignalPersist::new(ext2)
  p2.track_var_list(vl2)
  assert_true(ext2.install())

  let rep0 = p2.restore(bundle)
  assert_false(rep0.version_mismatch)
  persist_parity_frame(d2)
  persist_parity_frame(d2)

  let done = p2.last_restore_report().unwrap()
  assert_true(done.focus_restored)
  assert_eq(d2.scene().focused_id(), btn2.id())
  assert_eq(done.applied_scrolls, 2)
  assert_eq(done.pending_vl_scrolls, 0)
  assert_eq(done.missing_keys, 0)
  assert_eq(done.duplicate_keys, 0)
  let (got_sx, got_sy) = d2.scene().scroll_offset_d(sb2.id()).unwrap()
  assert_eq(got_sx.reinterpret_as_uint64(), exact_sx.reinterpret_as_uint64())
  assert_eq(got_sy.reinterpret_as_uint64(), exact_sy.reinterpret_as_uint64())
  let (got_row, got_off) = vl2.anchor()
  assert_eq(got_row, 25)
  assert_true((got_off - 11.5).abs() <= 0.05)
}

///|
test "persist_parity: async VL wait into empty BottomAnchor list and max_vl_wait_frames expiry" {
  let vl_key = 0x201UL
  let slice : @engine.UiPersistSlice = {
    version: @engine.ui_persist_slice_version,
    focused_key: 0UL,
    scrolls: [
      VirtualListAnchor(vl_key, 10, (0.0 : Double).reinterpret_as_uint64(), 0UL),
    ],
  }
  let bundle = @signal_persist.encode_persist_bundle(0, "", slice)

  // 1. Starts empty with BottomAnchor; waits 2 frames, then loads 100x60pt -> restores row 10 (~600pt), NOT bottom!
  let d = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=400.0,
    viewport_h=400.0,
  )
  let root = d.mount_root(1UL).unwrap()
  let ext = @signal.WorkbenchExt::new(d)
  let total = root.scope().signal(0)
  let list = @signal.mount_var_list(
    ext,
    root.scope(),
    root,
    vl_key,
    viewport_h=400.0,
    () => total.get(),
    (sc, row, _i) => {
      let cell = @signal.NodeHandle::box(
        sc,
        d.scene(),
        0UL,
        layout=@engine.LayoutStyle::default().with_h(Pt(60.0)),
      )
      ignore(row.append(cell))
    },
    initial_est_pt=60.0,
    anchor_mode=BottomAnchor,
  )
  let persist = @signal_persist.SignalPersist::new(ext)
  persist.track_var_list(list)
  assert_true(ext.install())
  ignore(persist.restore(bundle, max_vl_wait_frames=5))

  persist_parity_frame(d)
  assert_eq(persist.last_restore_report().unwrap().pending_vl_scrolls, 1)
  assert_true(d.ext_needs_frame())
  persist_parity_frame(d)
  assert_eq(persist.last_restore_report().unwrap().pending_vl_scrolls, 1)

  // Data arrives on frame 3.
  total.set(100)
  persist_parity_frame(d)
  while d.ext_needs_frame() {
    persist_parity_frame(d)
  }
  let done = persist.last_restore_report().unwrap()
  assert_eq(done.applied_scrolls, 1)
  assert_eq(done.pending_vl_scrolls, 0)
  assert_eq(done.expired_vl_scrolls, 0)
  assert_false(list.pinned_bottom())
  assert_true((list.scroll_y() - 600.0).abs() <= 0.5)

  // 2. Expiry when data never arrives within max_vl_wait_frames=2.
  let d_exp = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=400.0,
    viewport_h=400.0,
  )
  let r_exp = d_exp.mount_root(1UL).unwrap()
  let ext_exp = @signal.WorkbenchExt::new(d_exp)
  let vl_exp = @signal.mount_var_list(
    ext_exp,
    r_exp.scope(),
    r_exp,
    vl_key,
    viewport_h=400.0,
    () => 0,
    (_, _, _) => (),
  )
  let p_exp = @signal_persist.SignalPersist::new(ext_exp)
  p_exp.track_var_list(vl_exp)
  assert_true(ext_exp.install())
  ignore(p_exp.restore(bundle, max_vl_wait_frames=2))

  persist_parity_frame(d_exp)
  assert_eq(p_exp.last_restore_report().unwrap().pending_vl_scrolls, 1)
  assert_eq(p_exp.last_restore_report().unwrap().expired_vl_scrolls, 0)
  persist_parity_frame(d_exp)
  let rep_exp = p_exp.last_restore_report().unwrap()
  assert_eq(rep_exp.pending_vl_scrolls, 0)
  assert_eq(rep_exp.expired_vl_scrolls, 1)
  assert_true(rep_exp.warnings.length() >= 1)
  assert_false(d_exp.ext_needs_frame())
}

///|
test "persist_parity: duplicate keys and missing keys counted across plain scroll, VL, and focus" {
  let dup_scroll_key = 0x301UL
  let dup_focus_key = 0x302UL
  let dup_vl_key = 0x303UL
  let missing_scroll_key = 0x399UL
  let missing_focus_key = 0x398UL

  let d = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=400.0,
    viewport_h=400.0,
  )
  let root = d.mount_root(1UL).unwrap()
  let ext = @signal.WorkbenchExt::new(d)
  // Duplicate plain scroll key, duplicate focus key, duplicate VL key.
  ignore(mount_plain_scroll_box(root.scope(), d.scene(), root, dup_scroll_key))
  ignore(mount_plain_scroll_box(root.scope(), d.scene(), root, dup_scroll_key))
  for _ in 0..<2 {
    let f = @signal.NodeHandle::box(
      root.scope(),
      d.scene(),
      dup_focus_key,
      layout=@engine.LayoutStyle::default().with_w(Pt(20.0)).with_h(Pt(20.0)),
    )
    ignore(d.scene().set_control_flags(f.id(), @engine.ctrl_focusable))
    ignore(root.append(f))
  }
  let vl = @signal.mount_var_list(
    ext,
    root.scope(),
    root,
    dup_vl_key,
    viewport_h=100.0,
    () => 10,
    (sc, row, _) => {
      let c = @signal.NodeHandle::box(
        sc,
        d.scene(),
        0UL,
        layout=@engine.LayoutStyle::default().with_h(Pt(20.0)),
      )
      ignore(row.append(c))
    },
  )
  // Shadow dup_vl_key with a second node sharing the same key.
  ignore(
    root.append(
      @signal.NodeHandle::box(
        root.scope(),
        d.scene(),
        dup_vl_key,
        layout=@engine.LayoutStyle::default().with_w(Pt(10.0)).with_h(Pt(10.0)),
      ),
    ),
  )
  let persist = @signal_persist.SignalPersist::new(ext)
  persist.track_var_list(vl)
  assert_true(ext.install())

  // 1. All three duplicate keys skipped + 1 missing plain scroll key counted.
  let b1 = @signal_persist.encode_persist_bundle(0, "", {
    version: @engine.ui_persist_slice_version,
    focused_key: dup_focus_key,
    scrolls: [
      PlainScroll(dup_scroll_key, 0UL, (20.0 : Double).reinterpret_as_uint64()),
      PlainScroll(
        missing_scroll_key,
        0UL,
        (30.0 : Double).reinterpret_as_uint64(),
      ),
      VirtualListAnchor(dup_vl_key, 2, 0UL, 0UL),
    ],
  })
  ignore(persist.restore(b1, max_vl_wait_frames=3))
  persist_parity_frame(d)
  let rep1 = persist.last_restore_report().unwrap()
  assert_eq(rep1.duplicate_keys, 3)
  assert_eq(rep1.missing_keys, 1)
  assert_eq(rep1.applied_scrolls, 0)
  assert_false(rep1.focus_restored)
  assert_eq(rep1.warnings.length(), 3)

  // 2. Missing focus key counted.
  let b2 = @signal_persist.encode_persist_bundle(0, "", {
    version: @engine.ui_persist_slice_version,
    focused_key: missing_focus_key,
    scrolls: [],
  })
  ignore(persist.restore(b2))
  persist_parity_frame(d)
  let rep2 = persist.last_restore_report().unwrap()
  assert_eq(rep2.missing_keys, 1)
  assert_false(rep2.focus_restored)
}

///|
test "persist_parity: fixed/var VL anchor kind mismatch warnings in both directions and fixed VL exact restore" {
  let var_key = 0x401UL
  let fixed_key = 0x402UL

  let d = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=400.0,
    viewport_h=400.0,
  )
  let root = d
    .mount_root(1UL, layout={
      ..@engine.LayoutStyle::default().with_w(Pt(400.0)).with_h(Pt(400.0)),
      direction: Column,
    })
    .unwrap()
  let ext = @signal.WorkbenchExt::new(d)
  let var_vl = @signal.mount_var_list(
    ext,
    root.scope(),
    root,
    var_key,
    viewport_h=150.0,
    () => 50,
    (sc, row, _) => {
      let c = @signal.NodeHandle::box(
        sc,
        d.scene(),
        0UL,
        layout=@engine.LayoutStyle::default().with_h(Pt(30.0)),
      )
      ignore(row.append(c))
    },
  )
  let fixed_vl = @signal.mount_virtual_list(
    root.scope(),
    root,
    fixed_key,
    row_h=20.0,
    viewport_h=150.0,
    () => 100_000,
    (sc, row, _) => {
      let c = @signal.NodeHandle::box(
        sc,
        d.scene(),
        0UL,
        layout=@engine.LayoutStyle::default().with_h(Pt(20.0)),
      )
      ignore(row.append(c))
    },
  )
  d.track_virtual_list(fixed_vl)
  let persist = @signal_persist.SignalPersist::new(ext)
  persist.track_var_list(var_vl)
  assert_true(ext.install())
  persist_parity_frame(d)

  // 1. Mismatch in BOTH directions: fixed anchor -> var_vl AND var anchor -> fixed_vl.
  let mismatch_bundle = @signal_persist.encode_persist_bundle(0, "", {
    version: @engine.ui_persist_slice_version,
    focused_key: 0UL,
    scrolls: [
      // Fixed anchor (row_h = 20.0 != 0) targeting var_vl
      VirtualListAnchor(
        var_key,
        5,
        (0.0 : Double).reinterpret_as_uint64(),
        (20.0 : Double).reinterpret_as_uint64(),
      ),
      // Var anchor (row_h = 0) targeting fixed_vl
      VirtualListAnchor(fixed_key, 5, 0UL, 0UL),
    ],
  })
  ignore(persist.restore(mismatch_bundle, max_vl_wait_frames=3))
  persist_parity_frame(d)
  let rep_mm = persist.last_restore_report().unwrap()
  assert_eq(rep_mm.applied_scrolls, 0)
  assert_eq(rep_mm.pending_vl_scrolls, 0)
  assert_eq(rep_mm.warnings.length(), 2)
  assert_true(rep_mm.warnings[0].contains("fixed anchor on var list"))
  assert_true(rep_mm.warnings[1].contains("var anchor on fixed list"))

  // 2. Fixed VL bitwise exact round-trip at high offset (1_999_000.1).
  let big_sy = 1_999_000.1
  ignore(d.scene().apply_scroll_request(fixed_vl.id(), 0.0, big_sy))
  persist_parity_frame(d)
  let exported = persist.export_bundle()
  ignore(d.scene().apply_scroll_request(fixed_vl.id(), 0.0, 0.0))
  persist_parity_frame(d)
  ignore(persist.restore(exported))
  persist_parity_frame(d)
  let rep_ok = persist.last_restore_report().unwrap()
  assert_eq(rep_ok.pending_vl_scrolls, 0)
  assert_eq(rep_ok.applied_scrolls, 2)
  let (_, got_sy) = d.scene().scroll_offset_d(fixed_vl.id()).unwrap()
  assert_eq(got_sy.reinterpret_as_uint64(), big_sy.reinterpret_as_uint64())
}
