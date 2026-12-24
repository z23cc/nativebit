///|
/// Apply clip, filter, mask, opacity and blend mode around the content of `n`.
fn SvgJob::effects(
  j : SvgJob,
  n : Node,
  v : View,
  opacity : Double,
) -> Unit raise SvgError {
  let alpha = opacity * unit_of(n.attrs, "opacity")
  if alpha <= 0 {
    return
  }
  guard j.reference(n, "clip-path", v.at.chain)
    is Some({ tag: "clipPath", .. } as target) else {
    j.painted(n, v, alpha, false)
    return
  }
  let mask = j.mask_for(v.canvas)
  j.run([
    j => j.clip(target, v, j => j.object_box(n, v.at), v.clip, mask),
    // Children that share a soft edge are clipped as one picture.
    j => {
      let whole = mask.soft && n.tag != "image" && !n.paints_once(v.style)
      j.painted(n, { ..v, clip: Some(mask), }, alpha, whole)
    },
    _ => v.canvas.masks.push(mask),
  ])
}

///|
fn unit_of(a : Map[String, String], key : String) -> Double {
  match a.get(key) {
    Some(s) => opacity(s).unwrap_or(1)
    None => 1
  }
}

///|
/// The element that `key` refers to. A missing one or one that is being drawn is no reference.
fn SvgJob::reference(
  j : SvgJob,
  n : Node,
  key : String,
  chain : Chain,
) -> Node? raise SvgError {
  guard n.attrs.get(key) is Some(s) &&
    url(s) is Some((id, "")) &&
    j.svg.ids.get(id) is Some(target) &&
    !chain.has(target) else {
    return None
  }
  j.spend(64 + target.cost)
  Some(target)
}

///|
/// Add the shapes of a `clipPath` to `mask`, each inside of `base`.
fn SvgJob::clip(
  j : SvgJob,
  target : Node,
  v : View,
  bounds : Bounds,
  base : Mask?,
  mask : Mask,
) -> Unit raise SvgError {
  if target.matrix.invert() is None {
    return
  }
  // Its transform moves the box, in user space, as in browsers.
  let m = v.matrix.multiply(target.matrix)
  let m = if attr(target.attrs, "clipPathUnits") == "objectBoundingBox" {
    guard unit_box(bounds(j)) is Some(t) else { return }
    m.multiply(t)
  } else {
    m
  }
  let inner = {
    ..v,
    matrix: m,
    style: target.outer.style(j.color),
    at: v.at.within(target),
  }
  let shapes = (j : SvgJob, base : Mask?) => {
    j.run(
      target.children.map(k => j => j.clip_node(k, inner, base, mask, false)),
    )
  }
  match j.reference(target, "clip-path", inner.at.chain) {
    Some({ tag: "clipPath", .. } as next) => {
      let outer = j.mask_for(v.canvas)
      j.run([
        j => {
          j.clip(next, { ..v, at: v.at.within(target), }, bounds, base, outer)
        },
        j => shapes(j, Some(outer)),
        _ => v.canvas.masks.push(outer),
      ])
    }
    _ => shapes(j, base)
  }
}

///|
fn SvgJob::clip_node(
  j : SvgJob,
  n : Node,
  v : View,
  base : Mask?,
  mask : Mask,
  used : Bool,
) -> Unit raise SvgError {
  if !n.shown {
    return
  }
  j.spend(128 + n.cost)
  n.lay_out(v.at.space)
  let v = {
    ..v,
    matrix: v.matrix.multiply(n.matrix),
    style: v.style.with_props(n.props),
  }
  let add : (SvgJob, Mask?) -> Unit raise SvgError = (j, base) => {
    n.lay_out(v.at.space)
    j.svg.place(j.work, n, v.at)
    if n.path is Some(p) {
      if v.style.visible {
        j.clip_shape(v.canvas, p, v.style.clip_rule, v.matrix, base, mask)
      }
    } else if n.tag == "use" &&
      !used &&
      j.svg.inside(n, v.at) is Some({ nodes, matrix, at, .. }) {
      let v = { ..v, matrix: v.matrix.multiply(matrix), at, }
      j.clip_node(nodes[0], v, base, mask, true)
    } else if n.tag is ("text" | "tspan") {
      j.run(n.children.map(k => j => j.clip_node(k, v, base, mask, true)))
    }
  }
  match j.reference(n, "clip-path", v.at.chain) {
    Some({ tag: "clipPath", .. } as next) => {
      let own = j.mask_for(v.canvas)
      j.run([
        j => j.clip(next, v, j => j.object_box(n, v.at), base, own),
        j => add(j, Some(own)),
        _ => v.canvas.masks.push(own),
      ])
    }
    _ => add(j, base)
  }
}

///|
/// Whether a node paints its pixels once, so that opacity can go into the paint.
fn Node::paints_once(n : Node, s : Style) -> Bool {
  n.path is Some(_) &&
  (s.fill is NoInk || s.stroke is NoInk) &&
  s.marker_start == "" &&
  s.marker_mid == "" &&
  s.marker_end == ""
}

///|
/// The content of `n` with everything but its clip.
fn SvgJob::painted(
  j : SvgJob,
  n : Node,
  v : View,
  alpha : Double,
  whole : Bool,
) -> Unit raise SvgError {
  let mode = blend_mode(attr(n.attrs, "mix-blend-mode"))
  let mask = j.reference(n, "mask", v.at.chain)
  if mask is Some(target) && target.tag != "mask" {
    return
  }
  let space = filter_space(v.matrix)
  guard j.filters(n, space, v) is Some(filters) else { return }
  let isolate = whole || attr(n.attrs, "isolation") == "isolate"
  if mask is None &&
    mode is Normal &&
    !isolate &&
    filters.is_empty() &&
    (alpha == 1 || n.paints_once(v.style)) {
    j.content(n, v, alpha)
    return
  }
  let content : Draw = (j, inner) => j.content(n, inner, 1)
  let finish : Draw = (j, inner) => {
    let steps : Array[Step] = []
    if mask is Some(target) {
      let alpha = masks_by_alpha(n, target)
      steps.push(j => j.masked(target, inner, j => j.object_box(n, v.at), alpha))
    }
    steps.push(j => j.composite(inner, v, alpha, mode))
    steps.push(j => j.release(inner.canvas))
    j.run(steps)
  }
  if !filters.is_empty() {
    j.filtered(n, v, space, filters, content, finish)
    return
  }
  guard j.painted_box(n, v) is Some(box) && j.layer(v, box) is Some(inner) else {
    return
  }
  j.run([j => content(j, inner), j => finish(j, inner)])
}

///|
/// An empty canvas over the part of `box` that can reach the pixels of `v`.
fn SvgJob::layer(
  j : SvgJob,
  v : View,
  box : VectorRect,
) -> View? raise SvgError {
  let b = v.canvas.bitmap
  let (top, bottom) = match v.clip {
    Some(k) => (k.top.min(b.height_px), k.bottom)
    None => (0, b.height_px)
  }
  let x = box.x.floor().to_int().max(0)
  let y = box.y.floor().to_int().max(top)
  let w = (box.x + box.w).ceil().to_int().min(b.width_px) - x
  let h = (box.y + box.h).ceil().to_int().min(bottom) - y
  if w <= 0 || h <= 0 {
    return None
  }
  Some(j.layer_at(v, x, y, w, h))
}

///|
fn SvgJob::layer_at(
  j : SvgJob,
  v : View,
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
) -> View raise SvgError {
  let shift = Affine::translate(-x.to_double(), -y.to_double())
  {
    ..v,
    canvas: j.surface(v.canvas, w, h),
    base: shift.multiply(v.base),
    matrix: shift.multiply(v.matrix),
    clip: None,
  }
}

///|
/// Draw the layer `inner` onto the canvas of `v`.
fn SvgJob::composite(
  j : SvgJob,
  inner : View,
  v : View,
  opacity : Double,
  mode : Blend,
) -> Unit raise SvgError {
  let src = inner.canvas
  guard src.dirty is Some(d) else { return }
  let dst = v.canvas.bitmap
  // A layer is moved by whole pixels.
  let ox = (v.base.e - inner.base.e).round().to_int()
  let oy = (v.base.f - inner.base.f).round().to_int()
  let x0 = d.x.to_int().max(-ox)
  let x1 = (d.x + d.w).to_int().min(dst.width_px - ox)
  let y0 = d.y.to_int().max(-oy)
  let y1 = (d.y + d.h).to_int().min(dst.height_px - oy)
  if x0 >= x1 || y0 >= y1 {
    return
  }
  v.canvas.mark(ox + x0, oy + y0, ox + x1, oy + y1)
  let bytes = src.bitmap.bytes
  let price = if mode is Normal { 1 } else { 3 }
  j.rows(y0, y1, (x1 - x0) * price, (top, bottom) => {
    for y in top..<bottom {
      for x in x0..<x1 {
        let from = y * src.bitmap.stride + x * 4
        if bytes[from + 3] == 0 {
          continue
        }
        let at = (y + oy) * dst.width_px + x + ox
        let k = match v.clip {
          Some(mask) => opacity * mask.bytes[at].to_int().to_double() / 255
          None => opacity
        }
        if k <= 0 {
          continue
        }
        let p = src.bitmap.read(x, y, false)
        if mode is Normal {
          dst.blend(at * 4, p, k)
        } else {
          let under = dst.read(x + ox, y + oy, false)
          dst.write(at * 4, mode.mix(under, p, k))
        }
      }
    }
  })
}

///|
/// `mask-mode` of the masked element goes before `mask-type` of the mask. It is a list for the
/// layers of a mask, of which there is only one here.
fn masks_by_alpha(n : Node, mask : Node) -> Bool {
  let modes = attr(n.attrs, "mask-mode")
    .split(",")
    .map(w => w.trim())
    .to_array()
  if modes.all(w => w is ("alpha" | "luminance" | "match-source")) &&
    modes[0] is ("alpha" | "luminance") {
    modes[0] is "alpha"
  } else {
    attr(mask.attrs, "mask-type") == "alpha"
  }
}

///|
/// Multiply the layer of `v` with the mask `target`.
fn SvgJob::masked(
  j : SvgJob,
  target : Node,
  v : View,
  bounds : Bounds,
  alpha : Bool,
) -> Unit raise SvgError {
  let a = target.attrs
  let user = attr(a, "maskUnits") == "userSpaceOnUse"
  let relative = attr(a, "maskContentUnits") == "objectBoundingBox"
  let view = v.at.space.view
  let get = (key, fallback) => {
    j.svg.coordinate(target, key, user, fallback, view)
  }
  let area : VectorRect = {
    x: get("x", "-10%"),
    y: get("y", "-10%"),
    w: get("width", "120%"),
    h: get("height", "120%"),
  }
  let box = if user && !relative {
    Some(Affine::identity())
  } else {
    unit_box(bounds(j))
  }
  let at = v.at.within(target)
  let next = j.reference(target, "mask", at.chain)
  // A mask that cannot be drawn lets nothing through.
  guard box is Some(box) &&
    area.w > 0 &&
    area.h > 0 &&
    !(next is Some({ tag, .. }) && tag != "mask") else {
    v.canvas.clear()
    return
  }
  let bitmap = v.canvas.bitmap
  let inner = {
    ..j.layer_at(v, 0, 0, bitmap.width_px, bitmap.height_px),
    style: target.outer.style(j.color),
    context: None,
    at,
  }
  let area = if user { area } else { box.map_box(area) }
  let steps : Array[Step] = [
    j => {
      j.clipped(inner, Some(area), true, (j, v) => {
        let matrix = if relative { v.matrix.multiply(box) } else { v.matrix }
        j.each(target.children, 0, { ..v, matrix, })
      })
    },
  ]
  if next is Some(next) {
    steps.push(j => j.masked(next, inner, bounds, masks_by_alpha(target, next)))
  }
  steps.push(j => {
    let mask = inner.canvas.bitmap.bytes
    let bytes = bitmap.bytes
    j.rows(0, bitmap.height_px, bitmap.width_px, (top, bottom) => {
      for i = top * bitmap.stride; i < bottom * bitmap.stride; i = i + 4 {
        if bytes[i + 3] == 0 {
          continue
        }
        let k = if alpha {
          mask[i + 3].to_int().to_double()
        } else {
          0.0721 * mask[i].to_int().to_double() +
          0.7154 * mask[i + 1].to_int().to_double() +
          0.2125 * mask[i + 2].to_int().to_double()
        }
        for z in i..<(i + 4) {
          bytes[z] = byte(bytes[z].to_int().to_double() * k / 255)
        }
      }
    })
  })
  steps.push(j => j.release(inner.canvas))
  j.run(steps)
}
