///|
/// Read-only interactive geometry miniature for the Inspector's Box & Props
/// page. Draws the selected node's layout, presented and clip outlines against
/// a proportional miniature of the snapshot's viewport, with a compact themed
/// legend, within a bounded 390x210pt footprint and a fixed node count.

///|
let geom_max_w : Float = 390.0

///|
let geom_min_w : Float = 120.0

///|
let geom_panel_chrome_w : Float = 30.0

///|
let geom_total_h : Float = 210.0

///|
let geom_gap : Float = 6.0

///|
let geom_legend_h : Float = 22.0

///|
let geom_stage_h : Float = 182.0

///|
let geom_stage_pad : Float = 4.0

///|
let geom_stage_border : Float = 1.0

///|
let geom_vp_border : Float = 1.0

///|
let geom_min_outline_pt : Float = 2.0

///|
let geom_key_stage : UInt64 = 0x53544147UL

///|
let geom_key_viewport : UInt64 = 0x56504F52UL

///|
let geom_key_clip_wrap : UInt64 = 0x434C5752UL

///|
let geom_key_clip : UInt64 = 0x434C4950UL

///|
let geom_key_layout_wrap : UInt64 = 0x4C415752UL

///|
let geom_key_layout : UInt64 = 0x4C41594FUL

///|
let geom_key_presented_wrap : UInt64 = 0x50525752UL

///|
let geom_key_presented : UInt64 = 0x50524553UL

///|
let geom_key_legend : UInt64 = 0x4C45474EUL

///|
/// Pure projection of one `InspectorSnapshot` and selected node index into
/// miniature viewport coordinates.
#derive(Eq, Debug)
pub(all) struct InspectorGeometryLayout {
  has_snapshot : Bool
  has_selection : Bool
  scene_viewport : @nb.Rect
  viewport_w : Float
  viewport_h : Float
  scale : Float
  layout_rect : @nb.Rect?
  presented_rect : @nb.Rect?
  clip_rect : @nb.Rect?
}

///|
fn geom_clean_rect(r : @nb.Rect) -> @nb.Rect? {
  let s = r.sanitize()
  if s.w > (0.0 : Float) && s.h > (0.0 : Float) {
    Some(s)
  } else {
    None
  }
}

///|
fn geom_scene_viewport(snap : @engine.InspectorSnapshot) -> @nb.Rect? {
  if snap.nodes.is_empty() {
    return None
  }
  let root = snap.nodes[0]
  if geom_clean_rect(root.layout_rect) is Some(r) {
    return Some(r)
  }
  if geom_clean_rect(root.cover) is Some(r) {
    return Some(r)
  }
  if geom_clean_rect(root.clip_cover) is Some(r) {
    return Some(r)
  }
  let mut found = false
  let mut min_x : Float = 0.0
  let mut min_y : Float = 0.0
  let mut max_x : Float = 0.0
  let mut max_y : Float = 0.0
  let include_rect = (r : @nb.Rect) => {
    if geom_clean_rect(r) is Some(cr) {
      let rx = cr.x + cr.w
      let ry = cr.y + cr.h
      if !found {
        found = true
        min_x = cr.x
        min_y = cr.y
        max_x = rx
        max_y = ry
      } else {
        if cr.x < min_x {
          min_x = cr.x
        }
        if cr.y < min_y {
          min_y = cr.y
        }
        if rx > max_x {
          max_x = rx
        }
        if ry > max_y {
          max_y = ry
        }
      }
    }
  }
  for n in snap.nodes {
    include_rect(n.layout_rect)
    include_rect(n.cover)
  }
  if found && max_x > min_x && max_y > min_y {
    Some(@nb.Rect::new(min_x, min_y, max_x - min_x, max_y - min_y))
  } else {
    None
  }
}

///|
fn geom_project_rect(
  r : @nb.Rect,
  scene_vp : @nb.Rect,
  scale : Float,
) -> @nb.Rect? {
  guard geom_clean_rect(r) is Some(cr) else { return None }
  let x = @nb.sanitize_float((cr.x - scene_vp.x) * scale)
  let y = @nb.sanitize_float((cr.y - scene_vp.y) * scale)
  let w = @nb.sanitize_float(cr.w * scale).max(geom_min_outline_pt)
  let h = @nb.sanitize_float(cr.h * scale).max(geom_min_outline_pt)
  Some(@nb.Rect::new(x, y, w, h))
}

///|
fn geom_available_width(viewport_w : Float) -> Float {
  let vw = @nb.sanitize_float(viewport_w)
  if vw <= (0.0 : Float) {
    geom_max_w
  } else {
    (vw - geom_panel_chrome_w).clamp(min=geom_min_w, max=geom_max_w)
  }
}

///|
/// Computes the proportional miniature viewport and projected layout, presented
/// and clip outlines for `selected_idx` within `max_w x max_h` logical points.
pub fn inspector_geometry_layout(
  snap : @engine.InspectorSnapshot?,
  selected_idx : Int32,
  max_w : Float,
  max_h : Float,
) -> InspectorGeometryLayout {
  let empty = (has_snapshot : Bool) => {
    has_snapshot,
    has_selection: false,
    scene_viewport: @nb.Rect::zero(),
    viewport_w: 0.0,
    viewport_h: 0.0,
    scale: 0.0,
    layout_rect: None,
    presented_rect: None,
    clip_rect: None,
  }
  let mw = @nb.sanitize_float(max_w)
  let mh = @nb.sanitize_float(max_h)
  guard snap is Some(s) else { return empty(false) }
  guard mw > (0.0 : Float) && mh > (0.0 : Float) else { return empty(true) }
  guard geom_scene_viewport(s) is Some(sv) else { return empty(true) }
  let sx = mw / sv.w
  let sy = mh / sv.h
  let scale = @nb.sanitize_float(if sx < sy { sx } else { sy })
  guard scale > (0.0 : Float) else { return empty(true) }
  let viewport_w = (sv.w * scale).clamp(min=(1.0 : Float), max=mw)
  let viewport_h = (sv.h * scale).clamp(min=(1.0 : Float), max=mh)
  let idx = selected_idx.clamp(min=0, max=s.nodes.length() - 1)
  let node = s.nodes[idx]
  {
    has_snapshot: true,
    has_selection: true,
    scene_viewport: sv,
    viewport_w,
    viewport_h,
    scale,
    layout_rect: geom_project_rect(node.layout_rect, sv, scale),
    presented_rect: geom_project_rect(node.cover, sv, scale),
    clip_rect: geom_project_rect(node.clip_cover, sv, scale),
  }
}

///|
/// Maps a point `(local_x, local_y)` inside the miniature viewport back to
/// snapshot scene coordinates, runs `InspectorSnapshot::pick_node_at`, and
/// returns the matching index in `snap.nodes`.
pub fn inspector_geometry_pick(
  snap : @engine.InspectorSnapshot,
  layout : InspectorGeometryLayout,
  local_x : Float,
  local_y : Float,
) -> Int32? {
  guard layout.has_snapshot &&
    layout.scale > (0.0 : Float) &&
    layout.viewport_w > (0.0 : Float) &&
    layout.viewport_h > (0.0 : Float) &&
    !snap.nodes.is_empty() else {
    return None
  }
  if local_x.is_nan() ||
    local_y.is_nan() ||
    local_x.is_inf() ||
    local_y.is_inf() {
    return None
  }
  if local_x < (0.0 : Float) ||
    local_x > layout.viewport_w ||
    local_y < (0.0 : Float) ||
    local_y > layout.viewport_h {
    return None
  }
  let scene_x = layout.scene_viewport.x + local_x / layout.scale
  let scene_y = layout.scene_viewport.y + local_y / layout.scale
  let picked = snap.pick_node_at(scene_x, scene_y)
  guard picked.is_present() else { return None }
  for i in 0..<snap.nodes.length() {
    if snap.nodes[i].id == picked {
      return Some(i)
    }
  }
  None
}

///|
fn geom_layout_color(p : Palette) -> @nb.Color {
  mix_color(p.text_muted, p.focus_ring, 96)
}

///|
fn geom_presented_color(p : Palette) -> @nb.Color {
  p.accent
}

///|
fn geom_clip_color(p : Palette) -> @nb.Color {
  p.border_error
}

///|
fn geom_status_text(g : InspectorGeometryLayout) -> String {
  if !g.has_snapshot {
    "Waiting…"
  } else if !g.has_selection {
    "Empty"
  } else {
    "\{g.scene_viewport.w.round().to_int()}×\{g.scene_viewport.h.round().to_int()}"
  }
}

///|
/// Interactive read-only miniature for the Inspector's Box & Props page.
/// Shows the selected node's layout, presented and clip outlines inside a
/// proportional viewport frame with a small legend, sized within 390x210pt.
/// Clicking inside the miniature picks via `InspectorSnapshot::pick_node_at`
/// and updates `selected` to the matching index in `snapshot.nodes`.
pub fn Ui::inspector_geometry(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  snapshot : () -> @engine.InspectorSnapshot?,
  selected~ : @signal.Signal[Int32],
) -> @signal.NodeHandle {
  let avail_w = sc.memo(() => {
    geom_available_width(self.driver.watch_viewport().0)
  })
  let geom = sc.memo(() => {
    let inset = (geom_stage_pad + geom_stage_border + geom_vp_border) * 2.0
    let max_w = (avail_w.get() - inset).max(1.0)
    let max_h = (geom_stage_h - inset).max(1.0)
    inspector_geometry_layout(snapshot(), selected.get(), max_w, max_h)
  })
  let root_layout = () => {
    ..@engine.LayoutStyle::default()
    .with_w(Pt(avail_w.get()))
    .with_h(Pt(geom_total_h)),
    direction: Column,
    gap: geom_gap,
    flex_shrink: 0.0,
  }
  let root = self.add_box(
    sc,
    parent,
    key,
    layout=sc.graph().untrack(root_layout),
  )
  root.bind_layout(root_layout)
  let stage_layout = () => {
    ..@engine.LayoutStyle::default()
    .with_w(Pt(avail_w.get()))
    .with_h(Pt(geom_stage_h)),
    direction: Column,
    align_items: Center,
    justify_content: Center,
    flex_shrink: 0.0,
    border_width: geom_stage_border,
    pad_t: geom_stage_pad,
    pad_r: geom_stage_pad,
    pad_b: geom_stage_pad,
    pad_l: geom_stage_pad,
    overflow: Clip,
  }
  let stage = self.add_box(
    sc,
    root,
    part_key(key, geom_key_stage),
    layout=sc.graph().untrack(stage_layout),
  )
  stage.bind_layout(stage_layout)
  stage.bind_paint(() => {
    let p = self.palette.get()
    Some({
      ..@engine.PaintStyle::default(),
      bg: p.bg_input,
      border_color: p.border,
      radius: @nb.Corners::all(4.0),
    })
  })
  let vp_layout = () => {
    let g = geom.get()
    if g.has_selection {
      {
        ..@engine.LayoutStyle::default()
        .with_w(Pt(g.viewport_w + geom_vp_border * 2.0))
        .with_h(Pt(g.viewport_h + geom_vp_border * 2.0)),
        direction: Column,
        align_items: Start,
        justify_content: Start,
        flex_shrink: 0.0,
        border_width: geom_vp_border,
        overflow: Clip,
      }
    } else {
      {
        ..@engine.LayoutStyle::default().with_w(Pt(0.0)).with_h(Pt(0.0)),
        direction: Column,
        flex_shrink: 0.0,
        overflow: Clip,
      }
    }
  }
  let vp_box = self.add_box(
    sc,
    stage,
    part_key(key, geom_key_viewport),
    layout=sc.graph().untrack(vp_layout),
  )
  vp_box.bind_layout(vp_layout)
  vp_box.bind_paint(() => {
    let p = self.palette.get()
    if geom.get().has_selection {
      Some({
        ..@engine.PaintStyle::default(),
        bg: p.bg_surface,
        border_color: p.border,
      })
    } else {
      Some(@engine.PaintStyle::default())
    }
  })
  let add_outline = (
    wrap_salt : UInt64,
    box_salt : UInt64,
    border_w : Float,
    rect_of : (InspectorGeometryLayout) -> @nb.Rect?,
    stroke : (Palette) -> @nb.Color,
    fill : (Palette) -> @nb.Color,
  ) => {
    let wrap = self.add_box(sc, vp_box, part_key(key, wrap_salt), layout={
      ..@engine.LayoutStyle::default().with_w(Pt(0.0)).with_h(Pt(0.0)),
      direction: Column,
      align_items: Start,
      justify_content: Start,
      flex_shrink: 0.0,
      overflow: Visible,
    })
    let box_node = self.add_box(sc, wrap, part_key(key, box_salt))
    box_node.bind_layout(() => {
      match rect_of(geom.get()) {
        Some(r) =>
          {
            ..@engine.LayoutStyle::default().with_w(Pt(r.w)).with_h(Pt(r.h)),
            flex_shrink: 0.0,
            border_width: border_w,
            margin_l: r.x,
            margin_t: r.y,
          }
        None =>
          {
            ..@engine.LayoutStyle::default().with_w(Pt(0.0)).with_h(Pt(0.0)),
            flex_shrink: 0.0,
          }
      }
    })
    box_node.bind_paint(() => {
      let p = self.palette.get()
      match rect_of(geom.get()) {
        Some(_) =>
          Some({
            ..@engine.PaintStyle::default(),
            bg: fill(p),
            border_color: stroke(p),
          })
        None => Some(@engine.PaintStyle::default())
      }
    })
  }
  add_outline(
    geom_key_clip_wrap,
    geom_key_clip,
    1.5,
    g => g.clip_rect,
    geom_clip_color,
    p => geom_clip_color(p).with_opacity(0.06),
  )
  add_outline(
    geom_key_layout_wrap,
    geom_key_layout,
    1.5,
    g => g.layout_rect,
    geom_layout_color,
    p => geom_layout_color(p).with_opacity(0.08),
  )
  add_outline(
    geom_key_presented_wrap,
    geom_key_presented,
    2.0,
    g => g.presented_rect,
    geom_presented_color,
    p => geom_presented_color(p).with_opacity(0.16),
  )
  self.driver.on_drag(vp_box, touch_x=true, touch_y=true, ev => {
    if ev.phase is Up {
      let inside = ev.x >= ev.rect.x &&
        ev.x <= ev.rect.x + ev.rect.w &&
        ev.y >= ev.rect.y &&
        ev.y <= ev.rect.y + ev.rect.h
      if inside {
        if snapshot() is Some(s) {
          let g = geom.get()
          let local_x = (ev.x - (ev.rect.x + geom_vp_border)).clamp(
            min=(0.0 : Float),
            max=g.viewport_w,
          )
          let local_y = (ev.y - (ev.rect.y + geom_vp_border)).clamp(
            min=(0.0 : Float),
            max=g.viewport_h,
          )
          if inspector_geometry_pick(s, g, local_x, local_y) is Some(idx) {
            selected.set_if_changed(idx) |> ignore
          }
        }
      }
    }
  })
  |> ignore
  self.driver.set_ax_role(vp_box, Some(Group)) |> ignore
  self.bind_ax_label(sc, vp_box, () => {
    let g = geom.get()
    if !g.has_snapshot {
      "Geometry miniature: waiting for snapshot"
    } else if !g.has_selection {
      "Geometry miniature: empty snapshot"
    } else {
      "Geometry miniature (\{geom_status_text(g)})"
    }
  })
  let legend = self.add_box(sc, root, part_key(key, geom_key_legend), layout={
    ..@engine.LayoutStyle::default().with_h(Pt(geom_legend_h)),
    direction: Row,
    align_items: Center,
    justify_content: SpaceBetween,
    flex_shrink: 0.0,
  })
  let swatches = self.add_box(sc, legend, 0UL, layout={
    ..@engine.LayoutStyle::default(),
    direction: Row,
    align_items: Center,
    gap: 10.0,
    flex_shrink: 0.0,
  })
  let add_legend_item = (
    label : String,
    stroke : (Palette) -> @nb.Color,
    fill : (Palette) -> @nb.Color,
  ) => {
    let item = self.add_box(sc, swatches, 0UL, layout={
      ..@engine.LayoutStyle::default(),
      direction: Row,
      align_items: Center,
      gap: 4.0,
      flex_shrink: 0.0,
    })
    let swatch = self.add_box(sc, item, 0UL, layout={
      ..@engine.LayoutStyle::default().with_w(Pt(8.0)).with_h(Pt(8.0)),
      flex_shrink: 0.0,
      border_width: 1.5,
    })
    swatch.bind_paint(() => {
      let p = self.palette.get()
      Some({
        ..@engine.PaintStyle::default(),
        bg: fill(p),
        border_color: stroke(p),
        radius: @nb.Corners::all(2.0),
      })
    })
    self.driver.set_ax_hidden(swatch, true) |> ignore
    self.text(sc, item, () => label, size=10.0, color=p => p.text_muted)
    |> ignore
  }
  add_legend_item("Layout", geom_layout_color, p => {
    geom_layout_color(p).with_opacity(0.08)
  })
  add_legend_item("Presented", geom_presented_color, p => {
    geom_presented_color(p).with_opacity(0.16)
  })
  add_legend_item("Clip", geom_clip_color, p => {
    geom_clip_color(p).with_opacity(0.06)
  })
  self.text(sc, legend, () => geom_status_text(geom.get()), size=10.0, color=p => {
    p.text_muted
  })
  |> ignore
  root
}
