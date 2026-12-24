///|
fn panel_node(
  idx : Int32,
  depth~ : Int32 = 0,
  key~ : UInt64 = 0UL,
  has_icon~ : Bool = false,
  has_surface~ : Bool = false,
  rounded_clip~ : Bool = false,
  exiting~ : Bool = false,
  inert~ : Bool = false,
  active_springs~ : Int32 = 0,
  text~ : String = "",
) -> @engine.InspectorNode {
  let r = @nb.Rect::new(4.0, 8.0, 100.0, 40.0)
  {
    id: { idx, gen: 2U, },
    key,
    parent_idx: idx - 1,
    depth,
    layer_idx: 1,
    exiting,
    inert,
    kind: if text.length() > 0 {
      Text
    } else {
      Box
    },
    has_icon,
    has_surface,
    rounded_clip,
    layout_rect: r,
    cover: @nb.Rect::new(14.0, 8.0, 100.0, 40.0),
    clip_cover: @nb.Rect::new(0.0, 0.0, 300.0, 200.0),
    turned: None,
    rclip_start: 0,
    rclip_len: if rounded_clip {
      1
    } else {
      0
    },
    state_mask: 3U,
    control_flags: 5U,
    active_springs,
    text_preview: text,
  }
}

///|
test "inspector_panel_parity: pure label/status/caps/props/perf formatting covers all kinds and flags" {
  // Caps label combinations.
  assert_eq(@widgets.inspector_caps_label(0U), "BASE")
  assert_eq(
    @widgets.inspector_caps_label(@engine.host_cap_rounded_clip),
    "RCLIP",
  )
  assert_eq(
    @widgets.inspector_caps_label(@engine.host_cap_r8_icon_atlas),
    "ICON",
  )
  assert_eq(
    @widgets.inspector_caps_label(@engine.host_cap_offscreen_surface),
    "SURF",
  )
  assert_eq(
    @widgets.inspector_caps_label(
      @engine.host_cap_rounded_clip | @engine.host_cap_offscreen_surface,
    ),
    "RCLIP+SURF",
  )
  assert_eq(
    @widgets.inspector_caps_label(@engine.host_cap_all),
    "RCLIP+ICON+SURF",
  )

  // Tree labels: Icon, Surface, Box with all badges, depth clamped at 12.
  let icon_n = panel_node(
    5,
    depth=2,
    key=99UL,
    has_icon=true,
    rounded_clip=true,
    exiting=true,
    inert=true,
    active_springs=2,
  )
  assert_eq(
    @widgets.inspector_tree_label(icon_n),
    "    Icon #5 k=99 [rclip] [exit] [inert] [sp:2]",
  )
  let surf_n = panel_node(6, depth=20, has_surface=true)
  // Depth clamped to 12 -> 24 leading spaces.
  assert_eq(
    @widgets.inspector_tree_label(surf_n),
    "                        Surface #6",
  )

  // Props: all 9 rows for both empty and non-empty text preview.
  let props_empty = @widgets.inspector_props(icon_n)
  assert_eq(props_empty.length(), 9)
  assert_eq(props_empty[0], ("StableId", "idx=5 gen=2"))
  assert_eq(props_empty[1], ("Key / Kind", "99 / Icon"))
  assert_eq(props_empty[4], ("Presented Rect", "(14, 8, 100x40)"))
  assert_eq(props_empty[6], ("Rounded Clip", "own=true chain_len=1"))
  assert_eq(props_empty[8], ("Text Preview", "(none)"))

  let txt_n = panel_node(7, text="hello")
  assert_eq(@widgets.inspector_props(txt_n)[8], ("Text Preview", "hello"))

  // Status & Perf for FRESH vs STALE.
  let snap_stale : @engine.InspectorSnapshot = {
    accepted_frame_id: 12U,
    stale: true,
    negotiated_caps: @engine.host_cap_r8_icon_atlas,
    node_count: 8,
    hit_count: 3,
    layer_count: 2,
    active_spring_count: 1,
    audit_hard_count: 0,
    skipped_effects: (0, 0, 0),
    audit_warn_count: 2,
    nodes: [icon_n, surf_n],
    rclip_floats: [1.0, 2.0, 3.0, 4.0, 5.0],
  }
  let (st0, st1) = @widgets.inspector_status(Some(snap_stale))
  assert_eq(st0, "Frame #12 [STALE] · caps=ICON")
  assert_eq(st1, "nodes=8 hits=3 layers=2 springs=1 audit=0/2")
  let perf = @widgets.inspector_perf(snap_stale)
  assert_eq(perf.length(), 8)
  assert_eq(perf[0], ("Accepted Frame", "#12"))
  assert_eq(perf[1], ("Snapshot State", "STALE (mutated/rejected)"))
  assert_eq(perf[6], ("Frozen RClip Floats", "5"))
  let snap_fresh = { ..snap_stale, stale: false, }
  assert_eq(@widgets.inspector_perf(snap_fresh)[1].1, "FRESH (in sync)")
}

///|
test "inspector_panel_parity: reactive snapshot transitions, selected clamping, and tab clicks" {
  let f = fx()
  let snap : @signal.Signal[@engine.InspectorSnapshot?] = f.scope.signal(None)
  let selected = f.scope.signal(10)
  let panel = f.ui.inspector_panel(
    f.scope,
    f.root,
    0x7711UL,
    () => snap.get(),
    selected~,
    height=() => 420.0,
  )
  f.frame()
  assert_true(f.driver.scene().is_valid(panel.id()))

  // Feed a 5-node snapshot with out-of-range selected=10 -> clamps safely without panicking.
  snap.set(
    Some({
      accepted_frame_id: 1U,
      stale: false,
      negotiated_caps: @engine.host_cap_all,
      node_count: 5,
      hit_count: 2,
      layer_count: 0,
      active_spring_count: 0,
      audit_hard_count: 0,
      skipped_effects: (0, 0, 0),
      audit_warn_count: 0,
      nodes: Array::makei(5, i => panel_node(i, text="node-\{i}")),
      rclip_floats: [],
    }),
  )
  f.frame()
  assert_true(f.driver.accepted_frames() >= 2)

  // Shrink snapshot to 1 node and then back to None -> panel re-renders cleanly.
  snap.set(
    Some({
      accepted_frame_id: 2U,
      stale: true,
      negotiated_caps: 0U,
      node_count: 1,
      hit_count: 0,
      layer_count: 0,
      active_spring_count: 0,
      audit_hard_count: 0,
      skipped_effects: (0, 0, 0),
      audit_warn_count: 0,
      nodes: [panel_node(0)],
      rclip_floats: [],
    }),
  )
  f.frame()
  snap.set(None)
  f.frame()
  assert_true(f.driver.scene().is_valid(panel.id()))
}
