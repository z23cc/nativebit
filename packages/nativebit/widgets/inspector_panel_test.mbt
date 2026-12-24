///|
fn insp_node(
  idx : Int32,
  depth : Int32,
  text : String,
) -> @engine.InspectorNode {
  let r = @nb.Rect::new(0.0, 0.0, 10.0, 10.0)
  {
    id: { idx, gen: 1U, },
    key: 0UL,
    parent_idx: idx - 1,
    depth,
    layer_idx: 0,
    exiting: false,
    inert: false,
    kind: if text.length() > 0 {
      Text
    } else {
      Box
    },
    has_icon: false,
    has_surface: false,
    rounded_clip: false,
    layout_rect: r,
    cover: r,
    clip_cover: r,
    turned: None,
    rclip_start: 0,
    rclip_len: 0,
    state_mask: 0U,
    control_flags: 0U,
    active_springs: 0,
    text_preview: text,
  }
}

///|
fn insp_snapshot(fid : UInt32, n : Int32) -> @engine.InspectorSnapshot {
  {
    accepted_frame_id: fid,
    stale: false,
    negotiated_caps: @engine.host_cap_rounded_clip,
    node_count: n,
    hit_count: 1,
    layer_count: 0,
    active_spring_count: 0,
    audit_hard_count: 0,
    skipped_effects: (0, 0, 0),
    audit_warn_count: 0,
    nodes: Array::makei(n, i => {
      insp_node(i, i % 3, if i == 1 { "hi" } else { "" })
    }),
    rclip_floats: [],
  }
}

///|
test "inspector panel shows waiting, then the snapshot tree and its status" {
  let f = fx()
  let snap : @signal.Signal[@engine.InspectorSnapshot?] = f.scope.signal(None)
  let selected = f.scope.signal(0)
  f.ui.inspector_panel(f.scope, f.root, 0x1A5UL, () => snap.get(), selected~)
  |> ignore
  f.frame()
  assert_eq(
    @widgets.inspector_status(None).0,
    "Waiting for next Accepted frame…",
  )
  snap.set(Some(insp_snapshot(7U, 40)))
  f.frame()
  assert_eq(
    @widgets.inspector_status(snap.peek()).0,
    "Frame #7 [FRESH] · caps=RCLIP",
  )
  assert_eq(
    @widgets.inspector_tree_label(insp_node(1, 1, "hi")),
    "  Text #1 \"hi\"",
  )
  assert_eq(
    @widgets.inspector_caps_label(@engine.host_cap_all),
    "RCLIP+ICON+SURF",
  )
  assert_eq(@widgets.inspector_props(insp_node(3, 0, ""))[0].1, "idx=3 gen=1")
}
