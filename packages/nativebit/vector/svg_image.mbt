///|
/// A PNG, JPEG or other pixel image inside of a document.
///
/// This package has no decoders. Decode `bytes` and give the pixels to `set` before drawing; an
/// image without pixels is left out.
pub struct SvgPicture {
  mime : String
  bytes : Bytes
  priv mut bitmap : Bitmap?
}

///|
pub fn SvgPicture::set(p : SvgPicture, bitmap : Bitmap) -> Unit {
  p.bitmap = Some(bitmap)
}

///|
priv enum Picture {
  Pixels(SvgPicture)
  Drawing(Svg)
}

///|
/// The media type and the bytes of a `data:` URI.
fn data_uri(s : String) -> (String, Bytes)? {
  guard s.trim().strip_prefix("data:") is Some(rest) &&
    rest.split_once(",") is Some((head, body)) else {
    return None
  }
  let mime = head.split(";").head().unwrap_or("").trim().to_lower().to_owned()
  let body = @percent.decode_lossy(body)
  let bytes = if head.contains(";base64") {
    @base64.decode(body, ignore_whitespace=true) catch {
      _ => return None
    }
  } else {
    @utf8.encode(body)
  }
  Some((mime, bytes))
}

///|
/// Read the image of `n`. Only what the document itself contains is used.
fn Builder::picture(b : Builder, n : Node) -> Picture? raise SvgError {
  guard n.attrs.get("href") is Some(href) else { return None }
  guard data_uri(href) is Some((mime, bytes)) else {
    report(b.unsupported, "image: not in the file")
    return None
  }
  let packed = bytes.length() > 1 && bytes[0] == b'\x1f' && bytes[1] == b'\x8b'
  if packed {
    report(b.unsupported, "image: compressed SVG")
    return None
  }
  if mime
    is ("image/png" | "image/jpeg" | "image/jpg" | "image/gif" | "image/webp") ||
    !is_markup(bytes) {
    let picture : SvgPicture = { mime, bytes, bitmap: None, }
    b.pictures.push(picture)
    return Some(Pixels(picture))
  }
  if b.depth >= 4 {
    raise Limit(n.pos, "images nested deeper than 4")
  }
  let svg = parse_within(@utf8.decode_lossy(bytes), b.work, b.depth + 1) catch {
    // A broken image leaves the rest of the document alone.
    Invalid(_) => return None
    Limit(_, reason) => raise Limit(n.pos, reason)
  }
  for name in svg.unsupported {
    report(b.unsupported, name)
  }
  b.pictures.append(svg.pictures)
  Some(Drawing(svg))
}

///|
fn is_markup(bytes : Bytes) -> Bool {
  for k in bytes {
    if k > b' ' && k < b'\x80' {
      return k == b'<'
    }
  }
  false
}

///|
/// The size of the image, the area for it and the space of its pixels or units in that area.
fn Node::image_place(n : Node) -> (VectorRect, VectorRect, Affine)? {
  let (w, h) = match n.picture {
    Some(Pixels({ bitmap: Some(b), .. })) =>
      (b.width_px.to_double(), b.height_px.to_double())
    Some(Drawing(svg)) => (svg.width, svg.height)
    _ => return None
  }
  if w <= 0 || h <= 0 {
    return None
  }
  let (aw, ah) = match (n.length("width"), n.length("height")) {
    (Some(a), Some(b)) => (a, b)
    (Some(a), None) => (a, h * a / w)
    (None, Some(b)) => (w * b / h, b)
    _ => (w, h)
  }
  if aw <= 0 || ah <= 0 {
    return None
  }
  let size : VectorRect = { x: 0, y: 0, w, h, }
  let area : VectorRect = { x: n.num("x"), y: n.num("y"), w: aw, h: ah, }
  Some((size, area, viewport(size, area, attr(n.attrs, "preserveAspectRatio"))))
}

///|
fn SvgJob::image(
  j : SvgJob,
  n : Node,
  v : View,
  alpha : Double,
) -> Unit raise SvgError {
  guard v.style.visible && n.image_place() is Some((size, area, place)) else {
    return
  }
  let clip = if attr(n.attrs, "preserveAspectRatio").contains("slice") {
    Some(area)
  } else {
    None
  }
  match n.picture {
    Some(Drawing(svg)) =>
      j.clipped(v, Some(clip.unwrap_or(place.map_box(size))), (j, v) => {
        let outer = j.svg
        let color = j.color
        j.svg = svg
        // A picture of its own does not see the color around it.
        j.color = @nb.Color::rgb(0, 0, 0)
        j.push(j => {
          j.svg = outer
          j.color = color
        })
        let v = {
          ..v,
          matrix: v.matrix.multiply(place),
          style: Style::new(j.color),
          chain: Link(svg.root, End),
          context: None,
        }
        j.document(svg, v, size, alpha)
      })
    Some(Pixels({ bitmap: Some(b), .. })) =>
      j.clipped(v, clip, (j, v) => {
        let filter : Filter = if v.style.smooth { Linear } else { Nearest }
        j.bitmap(v, b, size, v.matrix.multiply(place), filter, alpha)
      })
    _ => ()
  }
}

///|
/// Draw all of `b`, which is `size` large, with `matrix` on the canvas of `v`.
fn SvgJob::bitmap(
  j : SvgJob,
  v : View,
  b : Bitmap,
  size : VectorRect,
  matrix : Affine,
  filter : Filter,
  opacity : Double,
) -> Unit raise SvgError {
  guard matrix.invert() is Some(inv) else { return }
  j.lend(v.canvas)
  let c = v.canvas
  c.state = { matrix, opacity, clip: v.clip, }
  let p = Path::new()
  p.rect(size)
  for contour in c.flat(p) {
    c.add_edges(contour.points)
  }
  let s = c.shape(NonZero, bitmap_shader(b, size, size, filter, inv))
  j.shape_rows(c, s, s.top)
}
