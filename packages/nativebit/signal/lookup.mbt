///|
/// Install the system dictionary. The last argument asks for a native context menu.
pub fn SceneDriver::set_dictionary(
  self : SceneDriver,
  show : (String, Float, Float, UInt32, Float, Bool) -> Unit,
) -> Unit {
  self.dictionary = Some((x, y) => {
    let top = self.hit_accepted(x, y, false)
    guard top.is_present() &&
      self.pointer_ok(top) &&
      self.text_shaper is Some(shaper) else {
      return None
    }
    let scene = self.scene
    let (id, offset, term) = match self.fields.get(pack_id(top)) {
      Some(Plain(buf, _)) => {
        guard !buf.is_composing() &&
          self.publish is Some(p) &&
          (p.text_geom)(top) is Some(g) &&
          g.text == buf.text() &&
          scene.accepted_text(top) is Some(at) else {
          return None
        }
        let (px, py) = at.unmap_point(x, y)
        guard @engine.hit_test_glyph_visual_text(
            shaper,
            g.text,
            g.shape,
            g.font_size,
            px,
            py,
          )
          is Some(i) else {
          return None
        }
        let (a, b) = buf.selection()
        let (start, end) = if i >= a && i < b {
          (a, b)
        } else {
          code_unit_range(g.text, 1, i)
        }
        (top, i, g.text[start:end].to_owned())
      }
      Some(_) => return None
      None => {
        guard self.selecting is Some(h) &&
          self.region_of(h, top, skips=true) is Some(r) else {
          return None
        }
        let items = r.text_items()
        let shown = (items.shown)()
        guard r.text_unit_at(items, x, y, 1) is Some((i, a, b)) &&
          shown.search_by(t => t.0 == i) is Some(j) else {
          return None
        }
        let id = shown[j].1
        let word = match r.live() {
          Some((_, _, (l, start), (u, end))) if (i > l || (i == l && b > start)) &&
            (i < u || (i == u && a < end)) => r.selected_text()
          _ => (items.text)(i)[a:b].to_owned()
        }
        (id, a, word)
      }
    }
    guard !term.trim().is_empty() &&
      scene.text_face_at(id, offset) is Some((face, size)) &&
      scene.accepted_node(id) is Some(at) else {
      return None
    }
    let (_, scale) = at.map.scale()
    Some(menu => {
      if scene.is_valid(id) {
        show(term, x, y, face, size * Float::from_double(scale.abs()), menu)
      }
    })
  })
}

///|
/// Capture the word before a context menu takes focus.
pub fn SceneDriver::dictionary_action(
  self : SceneDriver,
  x : Float,
  y : Float,
) -> ((Bool) -> Unit)? {
  match self.dictionary {
    Some(f) => f(x, y)
    None => None
  }
}
