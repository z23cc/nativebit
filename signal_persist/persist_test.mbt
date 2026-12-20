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
