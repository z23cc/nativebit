///|
/// The read-only Inspector panel on the Signal frontend: a header with the
/// shown frame and its freshness, and three pages over one immutable
/// `InspectorSnapshot` (the node tree, the selected node's box and props, and
/// the frame's performance and audit counts). It reads the snapshot only
/// through `snapshot`, a reactive read the caller feeds from its window's
/// `signal_inspector` capture, so this package depends on neither.

///|
let inspector_tab_tree : UInt64 = 0x494E535054524545UL

///|
let inspector_tab_props : UInt64 = 0x494E535050524F50UL

///|
let inspector_tab_perf : UInt64 = 0x494E535050455246UL

///|
/// The capabilities a frame was negotiated with, as the panel names them.
pub fn inspector_caps_label(caps : UInt32) -> String {
  let parts : Array[String] = []
  if (caps & @engine.host_cap_rounded_clip) != 0U {
    parts.push("RCLIP")
  }
  if (caps & @engine.host_cap_r8_icon_atlas) != 0U {
    parts.push("ICON")
  }
  if (caps & @engine.host_cap_offscreen_surface) != 0U {
    parts.push("SURF")
  }
  if parts.is_empty() {
    "BASE"
  } else {
    parts.join("+")
  }
}

///|
fn inspector_rect(r : @nb.Rect) -> String {
  "(\{r.x.to_int()}, \{r.y.to_int()}, \{r.w.to_int()}x\{r.h.to_int()})"
}

///|
fn inspector_kind(n : @engine.InspectorNode) -> String {
  if n.has_icon {
    "Icon"
  } else if n.has_surface {
    "Surface"
  } else {
    match n.kind {
      Box => "Box"
      Text => "Text"
    }
  }
}

///|
/// One tree row: indented by depth, with the node's kind, slot, key and the
/// marks that matter when reading a frame (rounded clip, exiting, inert,
/// active springs, text).
pub fn inspector_tree_label(n : @engine.InspectorNode) -> String {
  let buf = StringBuilder()
  for _ in 0..<n.depth.clamp(min=0, max=12) {
    buf.write_string("  ")
  }
  buf.write_string("\{inspector_kind(n)} #\{n.id.idx}")
  if n.key != 0UL {
    buf.write_string(" k=\{n.key}")
  }
  if n.rounded_clip {
    buf.write_string(" [rclip]")
  }
  if n.exiting {
    buf.write_string(" [exit]")
  }
  if n.inert {
    buf.write_string(" [inert]")
  }
  if n.active_springs > 0 {
    buf.write_string(" [sp:\{n.active_springs}]")
  }
  if n.text_preview.length() > 0 {
    buf.write_string(" \"\{n.text_preview}\"")
  }
  buf.to_string()
}

///|
/// The header's two status lines: the frame and its freshness, then the
/// frame's counts. A window with no snapshot yet says it is waiting.
pub fn inspector_status(snap : @engine.InspectorSnapshot?) -> (String, String) {
  match snap {
    None =>
      (
        "Waiting for next Accepted frame…", "No accepted snapshot captured yet",
      )
    Some(s) => {
      let fresh = if s.stale { "STALE" } else { "FRESH" }
      (
        "Frame #\{s.accepted_frame_id} [\{fresh}] · caps=\{inspector_caps_label(s.negotiated_caps)}",
        "nodes=\{s.node_count} hits=\{s.hit_count} layers=\{s.layer_count} springs=\{s.active_spring_count} audit=\{s.audit_hard_count}/\{s.audit_warn_count}",
      )
    }
  }
}

///|
/// The rows of the box-and-props page for node `n`.
pub fn inspector_props(n : @engine.InspectorNode) -> Array[(String, String)] {
  [
    ("StableId", "idx=\{n.id.idx} gen=\{n.id.gen}"),
    ("Key / Kind", "\{n.key} / \{inspector_kind(n)}"),
    (
      "Depth / Layer",
      "d=\{n.depth} layer=\{n.layer_idx} exit=\{n.exiting} inert=\{n.inert}",
    ),
    ("Layout Rect", inspector_rect(n.layout_rect)),
    ("Presented Rect", inspector_rect(n.presented_rect)),
    ("Clip Rect", inspector_rect(n.clip_rect)),
    ("Rounded Clip", "own=\{n.rounded_clip} chain_len=\{n.rclip_len}"),
    (
      "Flags / State",
      "state=\{n.state_mask} ctrl=\{n.control_flags} springs=\{n.active_springs}",
    ),
    (
      "Text Preview",
      if n.text_preview.length() > 0 {
        n.text_preview
      } else {
        "(none)"
      },
    ),
  ]
}

///|
/// The rows of the performance-and-audit page.
pub fn inspector_perf(s : @engine.InspectorSnapshot) -> Array[(String, String)] {
  [
    ("Accepted Frame", "#\{s.accepted_frame_id}"),
    (
      "Snapshot State",
      if s.stale {
        "STALE (mutated/rejected)"
      } else {
        "FRESH (in sync)"
      },
    ),
    (
      "Negotiated Caps",
      "\{inspector_caps_label(s.negotiated_caps)} (\{s.negotiated_caps})",
    ),
    ("Scene Nodes / Hits", "\{s.node_count} nodes / \{s.hit_count} hits"),
    (
      "Layers / Springs",
      "\{s.layer_count} layers / \{s.active_spring_count} active springs",
    ),
    (
      "Audit (Hard / Warn)",
      "\{s.audit_hard_count} hard / \{s.audit_warn_count} warn",
    ),
    ("Frozen RClip Floats", "\{s.rclip_floats.length()}"),
  ]
}

///|
/// A label/value page of `rows` fixed rows, each row's text read from `row`.
fn Ui::inspector_kv_page(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  rows : Int32,
  row : (Int32) -> (String, String)?,
) -> @signal.NodeHandle {
  let page = self.add_box(sc, parent, key, layout={
    ..@engine.LayoutStyle::default(),
    direction: Column,
    flex_grow: 1.0,
    gap: 2.0,
  })
  for i in 0..<rows {
    let line = self.add_box(sc, page, part_key(key, i.to_uint64() + 1UL), layout={
      ..@engine.LayoutStyle::default().with_h(Pt(22.0)),
      direction: Row,
      justify_content: SpaceBetween,
      align_items: Center,
      flex_shrink: 0.0,
    })
    self.add_text(
      sc,
      line,
      0UL,
      () => row(i).map(r => r.0).unwrap_or(""),
      size=m => m.label_size_pt,
      color=p => p.text_muted,
    )
    |> ignore
    self.add_text(
      sc,
      line,
      0UL,
      () => row(i).map(r => r.1).unwrap_or(""),
      size=m => m.label_size_pt,
      color=p => p.text_primary,
    )
    |> ignore
  }
  page
}

///|
/// The Inspector panel in `parent`, `height` points tall, followed as it changes. `snapshot` is a
/// reactive read of the window's latest snapshot; `selected` the tree row
/// shown on the props page, owned by the caller so it survives a remount.
/// Without `focusable` its tabs answer clicks only, for a panel in a window that never becomes
/// key.
pub fn Ui::inspector_panel(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  snapshot : () -> @engine.InspectorSnapshot?,
  selected~ : @signal.Signal[Int32],
  height~ : () -> Double = () => 620.0,
  focusable~ : Bool = true,
) -> @signal.NodeHandle {
  let layout = () => {
    ..@engine.LayoutStyle::default().with_h(Pt(Float::from_double(height()))),
    direction: Column,
    gap: 8.0,
  }
  let root = self.add_box(sc, parent, key, layout=sc.graph().untrack(layout))
  root.bind_layout(layout)
  root.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), bg: self.palette.get().bg_surface, })
  })
  let status = sc.memo(() => inspector_status(snapshot()))
  let head = self.add_box(sc, root, part_key(key, 0x48454144UL), layout={
    ..@engine.LayoutStyle::default(),
    direction: Column,
    gap: 2.0,
    flex_shrink: 0.0,
  })
  self.text(
    sc,
    head,
    () => "NativeBit Inspector (Read-Only)",
    size=self.metrics.peek().font_size_pt,
    color=p => p.text_primary,
  )
  |> ignore
  self.text(
    sc,
    head,
    () => status.get().0,
    size=self.metrics.peek().label_size_pt,
    color=p => p.accent,
  )
  |> ignore
  self.text(sc, head, () => status.get().1, size=11.0, color=p => p.text_muted)
  |> ignore
  let tab = sc.signal(inspector_tab_tree)
  let body = self.tabs(
    sc,
    root,
    part_key(key, 0x54414253UL),
    "Inspector pages",
    [
      { key: inspector_tab_tree, label: "Tree", disabled: false, },
      { key: inspector_tab_props, label: "Box & Props", disabled: false, },
      { key: inspector_tab_perf, label: "Perf & Audit", disabled: false, },
    ],
    () => tab.get(),
    k => tab.set(k),
    focusable~,
  )
  let node_count = () => {
    match snapshot() {
      Some(s) => s.nodes.length()
      None => 0
    }
  }
  // The selected node of the current snapshot, held inside it.
  let picked = () => {
    match snapshot() {
      Some(s) if s.nodes.length() > 0 =>
        Some(s.nodes[selected.get().clamp(min=0, max=s.nodes.length() - 1)])
      _ => None
    }
  }
  // Tree page.
  let tree = self.add_box(sc, body, part_key(key, 0x54524545UL), layout={
    ..@engine.LayoutStyle::default(),
    direction: Column,
    flex_grow: 1.0,
    gap: 4.0,
  })
  let active = sc.signal(-1)
  let tree_viewport_h = () => {
    let h = height()
    if h > 240.0 {
      h - 200.0
    } else {
      40.0
    }
  }
  let tree_list = self.list(
    sc,
    tree,
    part_key(key, 0x4C495354UL),
    node_count,
    viewport_h=sc.graph().untrack(tree_viewport_h),
    active~,
    selected~,
    (rs, row, i, _) => {
      self.text(
        rs,
        row,
        () => {
          match snapshot() {
            Some(s) if i < s.nodes.length() => inspector_tree_label(s.nodes[i])
            _ => ""
          }
        },
        size=11.0,
        color=p => p.text_primary,
      )
      |> ignore
    },
    label="Scene nodes",
  )
  sc.effect(() => tree_list.set_viewport_h(tree_viewport_h()) |> ignore)
  self.text(
    sc,
    tree,
    () => {
      match picked() {
        Some(n) =>
          "Selected #\{n.id.idx} (\{inspector_kind(n)}) pres=\{inspector_rect(n.presented_rect)}"
        None => "No nodes in snapshot"
      }
    },
    size=11.0,
    color=p => p.text_muted,
  )
  |> ignore
  // Props and perf pages.
  let props = self.inspector_kv_page(sc, body, part_key(key, 0x50524F50UL), 9, i => {
    picked().map(n => inspector_props(n)[i])
  })
  let perf = self.inspector_kv_page(sc, body, part_key(key, 0x50455246UL), 7, i => {
    snapshot().map(s => inspector_perf(s)[i])
  })
  sc.effect(() => {
    let t = tab.get()
    self.driver.set_hidden(tree, t != inspector_tab_tree) |> ignore
    self.driver.set_hidden(props, t != inspector_tab_props) |> ignore
    self.driver.set_hidden(perf, t != inspector_tab_perf) |> ignore
  })
  root
}
