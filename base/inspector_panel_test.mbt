///|
test "p211_inspector_panel_model_json_roundtrip_and_updates" {
  let m0 = @base.InspectorPanelModel::new()
  assert_eq(m0.selected_idx, 0)
  assert_eq(m0.active_tab, 0)
  assert_eq(m0.scroll_bucket, 0)

  let snap : @engine.InspectorSnapshot = {
    accepted_frame_id: 7U,
    stale: false,
    negotiated_caps: @engine.host_cap_all,
    node_count: 3,
    hit_count: 2,
    layer_count: 1,
    active_spring_count: 1,
    audit_hard_count: 0,
    audit_warn_count: 0,
    nodes: [
      {
        id: { idx: 0, gen: 1U, },
        key: 10UL,
        parent_idx: -1,
        depth: 0,
        layer_idx: 0,
        exiting: false,
        inert: false,
        kind: Box,
        has_icon: false,
        has_surface: false,
        rounded_clip: true,
        layout_rect: { x: 0.0, y: 0.0, w: 300.0, h: 200.0, },
        presented_rect: { x: 0.0, y: 0.0, w: 300.0, h: 200.0, },
        clip_rect: { x: 0.0, y: 0.0, w: 300.0, h: 200.0, },
        rclip_start: 0,
        rclip_len: 1,
        state_mask: 0U,
        control_flags: @engine.ctrl_clip_rounded,
        active_springs: 0,
        text_preview: "",
      },
      {
        id: { idx: 1, gen: 1U, },
        key: 11UL,
        parent_idx: 0,
        depth: 1,
        layer_idx: 0,
        exiting: false,
        inert: false,
        kind: Text,
        has_icon: false,
        has_surface: false,
        rounded_clip: false,
        layout_rect: { x: 8.0, y: 8.0, w: 120.0, h: 20.0, },
        presented_rect: { x: 8.0, y: 8.0, w: 120.0, h: 20.0, },
        clip_rect: { x: 0.0, y: 0.0, w: 300.0, h: 200.0, },
        rclip_start: 0,
        rclip_len: 1,
        state_mask: 0U,
        control_flags: 0U,
        active_springs: 1,
        text_preview: "Hello Inspector",
      },
    ],
    rclip_floats: [0.0, 0.0, 300.0, 200.0, 8.0, 8.0, 8.0, 8.0],
  }

  let m1 = @base.inspector_panel_update(m0, SelectTab(2), Some(snap))
  assert_eq(m1.active_tab, 2)
  let m2 = @base.inspector_panel_update(m1, SelectTab(99), Some(snap))
  assert_eq(m2.active_tab, 2)
  let m3 = @base.inspector_panel_update(m2, SelectNode(99), Some(snap))
  assert_eq(m3.selected_idx, 1)
  let m4 = @base.inspector_panel_update(m3, ScrollBucketChanged(-3), Some(snap))
  assert_eq(m4.scroll_bucket, 0)
  let m5 = @base.inspector_panel_update(m4, ScrollBucketChanged(4), Some(snap))
  assert_eq(m5.scroll_bucket, 4)

  let encoded = @json.ToJson::to_json(m5).stringify()
  let parsed_json = @json.parse(encoded)
  let decoded : @base.InspectorPanelModel = @json.from_json(parsed_json)
  assert_eq(decoded, m5)
}

///|
test "p211_inspector_panel_view_waiting_and_tabs_mouse_only" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let icon_port = @engine.DeterministicIconPort::new()
  let host = @element.NoopHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let theme = @base.Theme::dark()

  // Start in waiting state (snapshot = None), then switch to Some(snap) and click tabs & rows.
  let snap_ref : Ref[@engine.InspectorSnapshot?] = { val: None, }
  let app : @element.App[@base.InspectorPanelModel, @base.InspectorPanelEvent] = {
    update: fn(m, ev) { @base.inspector_panel_update(m, ev, snap_ref.val) },
    view: fn(m) {
      @base.inspector_panel_view(
        m,
        snap_ref.val,
        fn(ev) { ev },
        theme,
        width_pt=420.0,
        height_pt=480.0,
      )
    },
    on_host: fn(_) { None },
  }
  let rt = @element.Runtime::new(
    app,
    @base.InspectorPanelModel::new(),
    420.0,
    480.0,
    1.0,
  )
  rt.set_host_caps(@engine.host_cap_all)
  let r0 = rt.frame_with_host_ext(
    [],
    1_000_000UL,
    shaper,
    icon_port,
    host,
    clip,
    fn(_, _) { Accepted },
  )
  assert_true(r0 is Some(Accepted))
  assert_eq(rt.audit_last_accepted().hard_count(), 0)
  // Waiting state has zero focusable nodes (pure mouse-only).
  assert_true(rt.scene().focused_id().is_present() == false)

  // Provide an Accepted snapshot and verify Tree / Box & Props / Perf & Audit all render cleanly.
  let snap : @engine.InspectorSnapshot = {
    accepted_frame_id: 3U,
    stale: false,
    negotiated_caps: @engine.host_cap_all,
    node_count: 2,
    hit_count: 1,
    layer_count: 1,
    active_spring_count: 0,
    audit_hard_count: 0,
    audit_warn_count: 0,
    nodes: [
      {
        id: { idx: 0, gen: 1U, },
        key: 1UL,
        parent_idx: -1,
        depth: 0,
        layer_idx: 0,
        exiting: false,
        inert: false,
        kind: Box,
        has_icon: false,
        has_surface: false,
        rounded_clip: true,
        layout_rect: { x: 0.0, y: 0.0, w: 200.0, h: 100.0, },
        presented_rect: { x: 0.0, y: 0.0, w: 200.0, h: 100.0, },
        clip_rect: { x: 0.0, y: 0.0, w: 200.0, h: 100.0, },
        rclip_start: 0,
        rclip_len: 1,
        state_mask: 0U,
        control_flags: @engine.ctrl_clip_rounded,
        active_springs: 0,
        text_preview: "",
      },
      {
        id: { idx: 1, gen: 1U, },
        key: 2UL,
        parent_idx: 0,
        depth: 1,
        layer_idx: 0,
        exiting: false,
        inert: false,
        kind: Box,
        has_icon: true,
        has_surface: false,
        rounded_clip: false,
        layout_rect: { x: 10.0, y: 10.0, w: 16.0, h: 16.0, },
        presented_rect: { x: 10.0, y: 10.0, w: 16.0, h: 16.0, },
        clip_rect: { x: 0.0, y: 0.0, w: 200.0, h: 100.0, },
        rclip_start: 0,
        rclip_len: 1,
        state_mask: 0U,
        control_flags: 0U,
        active_springs: 0,
        text_preview: "",
      },
    ],
    rclip_floats: [0.0, 0.0, 200.0, 100.0, 8.0, 8.0, 8.0, 8.0],
  }
  snap_ref.val = Some(snap)
  rt.dispatch_msg(SelectNode(1))
  let r1 = rt.frame_with_host_ext(
    [],
    2_000_000UL,
    shaper,
    icon_port,
    host,
    clip,
    fn(_, _) { Accepted },
  )
  assert_true(r1 is Some(Accepted))
  assert_eq(rt.state().selected_idx, 1)
  assert_eq(rt.audit_last_accepted().hard_count(), 0)

  // Click Tab 1 ("Box & Props") via mouse pointer event (header y=8..74, gap 8 -> tabs y=82..110)
  let click_evs = p29_click(210.0, 96.0, 1U, 3_000_000UL)
  let r2 = rt.frame_with_host_ext(
    click_evs,
    3_200_000UL,
    shaper,
    icon_port,
    host,
    clip,
    fn(_, _) { Accepted },
  )
  assert_true(r2 is Some(Accepted))
  assert_eq(rt.state().active_tab, 1)
  assert_true(rt.scene().focused_id().is_present() == false)
  assert_eq(rt.audit_last_accepted().hard_count(), 0)

  // Click Tab 2 ("Perf & Audit") at x ~ 350, y ~ 96
  let click_evs2 = p29_click(350.0, 96.0, 2U, 4_000_000UL)
  let r3 = rt.frame_with_host_ext(
    click_evs2,
    4_200_000UL,
    shaper,
    icon_port,
    host,
    clip,
    fn(_, _) { Accepted },
  )
  assert_true(r3 is Some(Accepted))
  assert_eq(rt.state().active_tab, 2)
  assert_eq(rt.audit_last_accepted().hard_count(), 0)
}
