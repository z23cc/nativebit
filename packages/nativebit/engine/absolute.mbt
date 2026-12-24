///|
#derive(Eq, Debug)
priv struct Insets {
  top : Dim
  right : Dim
  bottom : Dim
  left : Dim
  start : Dim
  end : Dim
  z : Int32
}

///|
priv struct Absolute {
  edges : Insets
  equal : (Insets, Insets) -> Bool
  arrange : (
    Scene,
    Int32,
    Float,
    Float,
    (Int32, Float, Float, Float, Float, Float) -> (Float, Float),
    (Int32, Float, Float, Float, Float, Float, Float) -> Unit,
  ) -> Unit
}

///|
/// Leave flow and resolve against the parent's padding box. Logical start/end
/// override physical edges on the same side. An indefinite percent is Auto.
/// Opposing insets stretch Auto sizes. Higher z paints last, ties use tree order.
pub fn LayoutStyle::with_absolute(
  self : LayoutStyle,
  top~ : Dim = Auto,
  right~ : Dim = Auto,
  bottom~ : Dim = Auto,
  left~ : Dim = Auto,
  start~ : Dim = Auto,
  end~ : Dim = Auto,
  z~ : Int32 = 0,
) -> LayoutStyle {
  let edges = { top, right, bottom, left, start, end, z, }
  {
    ..self,
    grid: {
      ..self.grid,
      absolute: Some({
        edges,
        equal: (a, b) => a == b,
        arrange: arrange_absolute,
      }),
    },
  }
}

///|
fn inset(d : Dim, basis : Float) -> Float? {
  match d {
    Pt(x) => Some(@nb.sanitize_float(x))
    Pct(p) if basis >= 0 => Some(basis * @nb.sanitize_float(p) / 100)
    _ => None
  }
}

///|
fn arrange_absolute(
  s : Scene,
  slot : Int32,
  w : Float,
  h : Float,
  measure : (Int32, Float, Float, Float, Float, Float) -> (Float, Float),
  place : (Int32, Float, Float, Float, Float, Float, Float) -> Unit,
) -> Unit {
  let cache = s.measure_cache[slot]
  let rtl = cache.rtl
  let border = @nb.sanitize_float(s.layouts[slot].border_width).max(0)
  let pw = (w - 2 * border).max(0)
  let ph = (h - 2 * border).max(0)
  let order : Array[Int32] = []
  let floating : Array[(Int32, Int32, Int32)] = []
  for i = s.first_child[slot]; i >= 0; i = s.next_sibling[i] {
    if s.layouts[i].grid.absolute is Some(a) {
      floating.push((a.edges.z, floating.length(), i))
    } else {
      order.push(i)
    }
  }
  floating.sort()
  let mut cw = s.rects[slot].content_w
  let mut ch = s.rects[slot].content_h
  for (_, _, i) in floating {
    order.push(i)
    let st = s.layouts[i]
    let e = st.grid.absolute.unwrap().edges
    let l = if rtl { e.end } else { e.start }
    let r = if rtl { e.start } else { e.end }
    let left = inset(if l is Auto { e.left } else { l }, pw)
    let right = inset(if r is Auto { e.right } else { r }, pw)
    let top = inset(e.top, ph)
    let bottom = inset(e.bottom, ph)
    let ml = @nb.sanitize_float(st.margin_l)
    let mr = @nb.sanitize_float(st.margin_r)
    let mt = @nb.sanitize_float(st.margin_t)
    let mb = @nb.sanitize_float(st.margin_b)
    let aw = (pw - ml - mr - left.unwrap_or(0) - right.unwrap_or(0)).max(0)
    let ah = (ph - mt - mb - top.unwrap_or(0) - bottom.unwrap_or(0)).max(0)
    let forced = if st.w() is Auto && left is Some(_) && right is Some(_) {
      clamp_min_max(aw, st.min_w(), st.max_w(), pw)
    } else {
      -1
    }
    let (width, measured) = measure(i, aw, ah, pw, ph, forced)
    let height = if st.h() is Auto && top is Some(_) && bottom is Some(_) {
      clamp_min_max(ah, st.min_h(), st.max_h(), ph)
    } else {
      measured
    }
    let x = border +
      (if (rtl && right is Some(_)) ||
        (left is None && (rtl || right is Some(_))) {
        pw - right.unwrap_or(0) - mr - width
      } else {
        left.unwrap_or(0) + ml
      })
    let y = border +
      (if top is None && bottom is Some(b) {
        ph - b - mb - height
      } else {
        top.unwrap_or(0) + mt
      })
    place(i, x, y, width, height, pw, ph)
    cw = cw.max(x + width + mr + border)
    ch = ch.max(y + height + mb + border)
    if y < 0 {
      s.cull_layout_ordered = false
    }
  }
  cache.order = Some(order)
  s.children_y_sorted[slot] = false
  s.rects[slot] = { ..s.rects[slot], content_w: cw, content_h: ch, }.sanitize()
}
