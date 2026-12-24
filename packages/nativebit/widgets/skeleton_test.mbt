///|
fn skeleton_frame(
  f : Fx,
  caps~ : UInt32 = 8U,
) -> Array[@engine.SidecarEntry] raise {
  assert_true(
    f.driver.begin_frame_ext(
      480,
      640,
      1,
      @nb.Color::rgb(0, 0, 0),
      @engine.DeterministicMetricsShaper::new(),
    )
    is Staged(_),
  )
  f.driver.on_submit_result_ext(Accepted)
  guard f.driver.staged_ext_packet() is Some({ base, sidecar: Some(bytes), .. }) else {
    return []
  }
  @engine.decode_sidecar_ext(base, bytes, caps).1.unwrap().entries
}

///|
test "only an animated skeleton emits a fill and its stops follow the theme" {
  let f = fx()
  let motion = @signal.WorkbenchExt::new(f.driver, host_caps=8U)
  assert_true(motion.install())
  f.ui.skeleton(f.scope, f.root, height_pt=20, width_pt=120, key=2UL) |> ignore
  assert_true(skeleton_frame(f).is_empty())
  assert_false(f.driver.ext_needs_frame())
  f.ui.skeleton(f.scope, f.root, height_pt=20, width_pt=120, key=3UL, motion~)
  |> ignore
  guard skeleton_frame(f) is [FillQuad(_, Linear(_, _, _), light)] else {
    fail("missing light skeleton")
  }
  assert_true(f.driver.ext_needs_frame())
  f.ui.set_theme(
    @widgets.Theme::new(@widgets.Palette::dark(), @widgets.Metrics::regular()),
  )
  guard skeleton_frame(f) is [FillQuad(_, Linear(_, _, _), dark)] else {
    fail("missing dark skeleton")
  }
  assert_true(light != dark)
  motion.set_reduced_motion(true)
  assert_true(skeleton_frame(f) is [FillQuad(_, _, _)])
  assert_false(f.driver.ext_needs_frame())
}
