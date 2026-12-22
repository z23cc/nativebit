///|
fn persist_frame(d : @signal.SceneDriver) -> Unit {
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
test "persist round-trips a var list anchor and app payload, rejects bad bundles" {
  let d = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=400.0,
    viewport_h=400.0,
  )
  let root = d.mount_root(1UL).unwrap()
  let ext = @signal.WorkbenchExt::new(d)
  let list = @signal.mount_var_list(
    ext,
    root.scope(),
    root,
    0x77UL,
    viewport_h=400.0,
    () => 1000,
    (sc, row, i) => {
      let cell = @signal.NodeHandle::box(
        sc,
        d.scene(),
        0UL,
        layout=@engine.LayoutStyle::default().with_h(
          Pt(Float::from_int(30 + i % 3 * 20)),
        ),
      )
      ignore(row.append(cell))
    },
  )
  let app = Ref("draft")
  let persist = @signal_persist.SignalPersist::new(ext, hooks={
    version: 3,
    persist: () => app.val,
    restore: s => {
      app.val = s
      true
    },
  })
  persist.track_var_list(list)
  assert_true(ext.install())
  persist_frame(d)
  list.restore_anchor(321, 12.0)
  persist_frame(d)
  persist_frame(d)
  assert_eq(list.anchor().0, 321)
  let bundle = persist.export_bundle()
  list.scroll_to(0.0)
  app.val = "other"
  persist_frame(d)
  persist_frame(d)
  assert_eq(list.anchor().0, 0)
  let rep = persist.restore(bundle)
  assert_false(rep.version_mismatch)
  assert_true(rep.app_restored)
  assert_eq(app.val, "draft")
  persist_frame(d)
  persist_frame(d)
  let (row, off) = list.anchor()
  assert_eq(row, 321)
  assert_true((off - 12.0).abs() < 0.01)
  let done = persist.last_restore_report().unwrap()
  assert_eq(done.applied_scrolls, 1)
  assert_eq(done.pending_vl_scrolls, 0)
  // Malformed and foreign-version bundles are dropped whole.
  assert_true(persist.restore("garbage").version_mismatch)
  assert_true(
    persist.restore(bundle.replace(old="NBPS 1 3", new="NBPS 1 4")).version_mismatch,
  )
  assert_eq(app.val, "draft")
}

///|
test "persist counts one frame of waiting per frame, however often it lays out" {
  let d = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=400.0,
    viewport_h=400.0,
  )
  let root = d
    .mount_root(
      1UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(400.0)).with_h(Pt(400.0)),
    )
    .unwrap()
  let ext = @signal.WorkbenchExt::new(d)
  // A list with rows remounts after its first layout, so the frame lays out
  // again; the other list has no rows yet.
  let _ready = @signal.mount_var_list(
    ext,
    root.scope(),
    root,
    0x6101UL,
    viewport_h=150.0,
    () => 50,
    (sc, row, _) => {
      ignore(
        row.append(
          @signal.NodeHandle::box(
            sc,
            d.scene(),
            0UL,
            layout=@engine.LayoutStyle::default().with_h(Pt(30.0)),
          ),
        ),
      )
    },
  )
  let loading = @signal.mount_var_list(
    ext,
    root.scope(),
    root,
    0x6102UL,
    viewport_h=150.0,
    () => 0,
    (_, _, _) => (),
  )
  let p = @signal_persist.SignalPersist::new(ext)
  p.track_var_list(loading)
  assert_true(ext.install())
  let bundle = @signal_persist.encode_persist_bundle(0, "", {
    version: @engine.ui_persist_slice_version,
    focused_key: 0UL,
    scrolls: [VirtualListAnchor(0x6102UL, 5, 0UL, 0UL)],
  })
  ignore(p.restore(bundle, max_vl_wait_frames=2))
  persist_frame(d)
  let rep = p.last_restore_report().unwrap()
  assert_eq(rep.pending_vl_scrolls, 1)
  assert_eq(rep.expired_vl_scrolls, 0)
  d.scene().mark_dirty(@engine.dirty_paint)
  persist_frame(d)
  let done = p.last_restore_report().unwrap()
  assert_eq(done.pending_vl_scrolls, 0)
  assert_eq(done.expired_vl_scrolls, 1)
}
