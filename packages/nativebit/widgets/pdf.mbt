///|
priv struct PrintText {
  text : String
  style : @engine.TextStyle
  runs : Array[@engine.TextRun]
  links : Array[(Int32, Int32, String)]
}

///|
fn PrintText::line(
  t : PrintText,
  p : @pdf.Page,
  l : @engine.ShapedLine,
  x : Float,
  y : Float,
  ink : @nb.Color,
) -> Unit raise @pdf.PdfError {
  let end = l.utf16_start + l.utf16_len
  let mut left = (x + l.x_pt).to_double()
  let mut i = l.utf16_start
  while i < end {
    let run = t.runs.iter().find_first(r => r.end > i && r.start < end)
    let (stop, format, color, size) = match run {
      Some(r) if r.start <= i =>
        (
          end.min(r.end),
          r.face(t.style.format),
          r.color().unwrap_or(ink),
          t.style.font_size_pt * r.scale,
        )
      _ =>
        (
          run.map_or(end, r => r.start),
          t.style.format,
          ink,
          t.style.font_size_pt,
        )
    }
    let s = t.text[i:stop].trim_end(chars="\r\n").to_owned()
    let width = p.text(s, left, y.to_double(), size.to_double(), color, format~)
    for link in t.links {
      if link.0 <= i && i < link.1 {
        p.link(
          {
            x: Float::from_double(left),
            y: y - l.ascent_pt,
            w: Float::from_double(width),
            h: l.ascent_pt + l.descent_pt,
          },
          link.2,
        )
      }
    }
    i = stop
    left += width
  }
}

///|
/// Render a fresh widget tree at one point per layout unit.
pub fn[T : @engine.TextLayoutPort] pdf_page(
  doc : @pdf.PdfDocument,
  w : Float,
  h : Float,
  shaper : T,
  build : (Ui, @signal.Scope, @signal.NodeHandle) -> Unit,
  palette~ : Palette = Palette::light(),
) -> Unit raise @pdf.PdfError {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=w,
    viewport_h=h,
  )
  let sc = driver.root_scope()
  let scene = driver.scene()
  defer scene.release_all_shapes(shaper)
  defer sc.dispose()
  let pixels = @engine.MockPixelPort::new()
  driver.set_surface_host(
    Some(
      @signal.SurfaceHost::new(
        pixels,
        snapshot=true,
        caps=5U,
        outlines=doc.outlines,
      ),
    ),
  )
  guard driver.mount_root(1UL) is Some(root) else { raise InvalidPage }
  build(Ui::new(driver, sc, palette~), sc, root)
  guard driver.begin_frame_ext(w, h, 1, @nb.Color::rgb(255, 255, 255), shaper)
    is Staged(_) else {
    raise InvalidPage
  }
  defer driver.on_submit_result_ext(Accepted)
  let (bytes, side, _) = scene.encode_ext(
    w,
    h,
    1,
    @nb.Color::rgb(255, 255, 255),
    5U,
  ) catch {
    _ => raise InvalidPage
  }
  let (pkt, extra) = @engine.decode_sidecar_ext(bytes, side, 5U) catch {
    _ => raise InvalidPage
  }
  let texts = Map([])
  fn walk(id : @engine.StableId) -> Unit {
    if scene.shaped_paragraph(id) is Some(shape) &&
      scene.text_of(id) is Some((text, style)) {
      let source : PrintText = {
        text,
        style,
        runs: scene.text_runs(id),
        links: [],
      }
      texts[shape.shape_id] = (source, shape.lines)
    }
    for child in scene.children_ids(id) {
      walk(child)
    }
  }
  walk(root.id())
  let surfaces = Map([])
  let clips : Map[UInt32, (@nb.Rect, (Float, Float, Float, Float))] = Map([])
  if extra is Some(e) {
    for entry in e.entries {
      match entry {
        SurfaceQuad(i, id, gen, _, _) =>
          surfaces[i.reinterpret_as_int()] = pixels.buffer({ id, gen, })
        RoundedClip(i, x, y, w, h, a, b, c, d) =>
          clips[i] = ({ x, y, w, h, }, (a, b, c, d))
        _ => raise MissingResource
      }
    }
  }
  let page = doc.page(w, h)
  for i, cmd in pkt.cmds {
    match cmd {
      PushClip(x, y, w, h, _) =>
        if clips.get(i.reinterpret_as_uint()) is Some((r, radii)) {
          page.box(r, @nb.Color::transparent(), radii~, clip=true)
        } else {
          page.clip({
            x: Float::from_int(x),
            y: Float::from_int(y),
            w: Float::from_int(w),
            h: Float::from_int(h),
          })
        }
      PopClip => page.restore()
      DrawQuadRange(start, count) =>
        for
          j in start.reinterpret_as_int()..<(start + count).reinterpret_as_int() {
          let q = pkt.quads[j]
          let r : @nb.Rect = { x: q.x, y: q.y, w: q.w, h: q.h, }
          let radii = (q.r_tl, q.r_tr, q.r_br, q.r_bl)
          page.box(r, q.fill, radii~, border=(q.border_width, q.border))
          if surfaces.get(i) is Some(img) {
            guard img is Some(data) else { raise MissingResource }
            page.image(r, data)
          }
        }
      DrawShape(id, start, count, x, y, c, _, _) => {
        guard texts.get(id) is Some((source, lines)) else {
          raise MissingResource
        }
        for
          j in start.reinterpret_as_int()..<(start + count).reinterpret_as_int() {
          let line = lines[j]
          source.line(page, line, x, y + line.baseline_y_pt, c)
        }
      }
    }
  }
}
