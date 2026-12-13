///|
test "progress renders a clipped themed fill and exposes one passive status as the app changes its value" {
  let theme = @base.Theme::light()
  let key = @element.hash_key_str("test-progress")
  let app : @element.App[Float, Float] = {
    update: fn(_, value) { value },
    view: fn(value) {
      @element.div()
      .w_pt(128.0)
      .child(@base.progress("Render", value, theme, key))
    },
    on_host: fn(_) { None },
  }
  let h = ControlsHarness::new(app, 0.0)
  let scene = h.rt.scene()
  let cases : Array[(Float, Float, String)] = [
    (0.375, 48.0, "Render: 38%"),
    (0.3125, 40.0, "Render: 31%"),
    (-0.25, 0.0, "Render: 0%"),
    (1.25, 128.0, "Render: 100%"),
    (Float::from_double(0.0 / 0.0), 0.0, "Render: 0%"),
  ]
  for case in cases {
    let (value, expected_width, expected_label) = case
    h.rt.dispatch_msg(value)
    h.frame([])
    let track_id = h.id(key)
    let track = h.rect(key)
    assert_eq(track.w, 128.0)
    assert_true(track.h > 0.0)
    assert_eq(scene.resolved_paint(track_id).unwrap().bg, theme.bg_input)
    let fills = scene
      .children_ids(track_id)
      .filter(id => scene.resolved_paint(id).unwrap().bg == theme.accent)
    assert_eq(fills.length(), 1)
    let fill = scene.abs_rect(fills[0]).unwrap()
    assert_eq(
      (fill.x, fill.y, fill.w, fill.h),
      (track.x, track.y, expected_width, track.h),
    )

    let ax = h.rt.capture_ax_snapshot().unwrap()
    assert_eq(ax.nodes.map(node => node.role), [Group, Status])
    let status = ax.nodes[1]
    assert_eq(status.label, expected_label)
    assert_false(status.focused || status.pressable || status.settable)
    assert_true(h.rt.ax_focusable_ids(ax).is_empty())
  }

  h.rt.dispatch_msg(0.375)
  h.frame([])
  let track = h.rect(key)
  let (_, sidecar) = @engine.decode_sidecar_ext(
    h.rt.last_accepted_packet().unwrap(),
    h.rt.last_accepted_sidecar(),
    @engine.host_cap_all,
  )
  assert_true(
    sidecar.unwrap().entries.any(entry => {
      match entry {
        RoundedClip(_, x, y, w, height, tl, _, _, _) =>
          x == track.x &&
          y == track.y &&
          w == track.w &&
          height == track.h &&
          tl > 0.0
        _ => false
      }
    }),
  )
}
