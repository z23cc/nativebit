///|
#derive(Eq, Debug)
pub(all) enum WritingDirection {
  Ltr
  Rtl
}

///|
/// Use the language of the chosen translation, before any number-format fallback.
pub fn WritingDirection::for_language(tag : String) -> WritingDirection {
  let parts = tag.to_lower().replace_all(old="_", new="-").split("-").to_array()
  match parts {
    [_, script, ..] if script.length() == 4 =>
      match script {
        "arab"
        | "hebr"
        | "thaa"
        | "nkoo"
        | "adlm"
        | "syrc"
        | "rohg"
        | "samr"
        | "mand" => Rtl
        _ => Ltr
      }
    [
      "ar"
      | "he"
      | "iw"
      | "fa"
      | "ur"
      | "ps"
      | "yi"
      | "ji"
      | "dv"
      | "ckb"
      | "sd"
      | "ug"
      | "syr"
      | "nqo"
      | "arc"
      | "bal"
      | "ks"
      | "bgn",
      ..,
    ] => Rtl
    _ => Ltr
  }
}

///|
/// Convert a distance from the inline start to a physical offset, or vice versa.
pub fn WritingDirection::offset(
  self : WritingDirection,
  distance : Double,
  limit : Double,
) -> Double {
  if self is Rtl {
    limit - distance
  } else {
    distance
  }
}

///|
/// Unspecified edges retain their physical values.
pub fn LayoutStyle::with_inline(
  self : LayoutStyle,
  direction : WritingDirection,
  pad_start? : Float,
  pad_end? : Float,
  margin_start? : Float,
  margin_end? : Float,
) -> LayoutStyle {
  let rtl = direction is Rtl
  {
    ..self,
    pad_l: (if rtl { pad_end } else { pad_start }).unwrap_or(self.pad_l),
    pad_r: (if rtl { pad_start } else { pad_end }).unwrap_or(self.pad_r),
    margin_l: (if rtl { margin_end } else { margin_start }).unwrap_or(
      self.margin_l,
    ),
    margin_r: (if rtl { margin_start } else { margin_end }).unwrap_or(
      self.margin_r,
    ),
  }
}

///|
priv struct WritingSlot {
  gen : UInt32
  mut binding : WritingDirection?
  mut direction : WritingDirection?
  mut previous : WritingDirection
  mut limit : Double
}

///|
/// Optional, one per retained scene. Slot reuse discards both the override and scroll origin.
struct WritingFlow {
  scene : Scene
  slots : Map[Int32, WritingSlot]
  mut base : WritingDirection?
  mut visual : ((&TextLayoutPort, ShapedParagraph, String, Int32) -> VisualRow?)?
}

///|
pub fn WritingFlow::new(scene : Scene) -> WritingFlow {
  { scene, slots: {}, base: None, visual: None, }
}

///|
fn WritingFlow::slot(self : WritingFlow, i : Int32) -> WritingSlot {
  let gen = self.scene.slot_gen[i]
  if self.slots.get(i) is Some(entry) && entry.gen == gen {
    return entry
  }
  let entry : WritingSlot = {
    gen,
    binding: None,
    direction: None,
    previous: Ltr,
    limit: 0,
  }
  self.slots[i] = entry
  entry
}

///|
/// None as the root sets the window default. A missing direction restores inheritance.
pub fn WritingFlow::set(
  self : WritingFlow,
  root : StableId?,
  direction : WritingDirection?,
) -> Unit {
  let scene = self.scene
  let id = match root {
    Some(id) => {
      guard scene.is_valid(id) else { return }
      let entry = self.slot(id.idx)
      guard entry.binding != direction else { return }
      entry.binding = direction
      id
    }
    None => {
      let next = direction
      guard self.base != next else { return }
      self.base = next
      scene.root
    }
  }
  if scene.is_valid(id) {
    scene.invalidate_measure_chain(id.idx)
    scene.mark_dirty(dirty_layout | dirty_paint | dirty_hit)
  }
}

///|
priv struct WritingPort {
  flow : WritingFlow
  host : &TextLayoutPort
  mut paragraph : WritingDirection?
}

///|
pub fn WritingFlow::port(
  self : WritingFlow,
  host : &TextLayoutPort,
) -> &TextLayoutPort {
  let port : WritingPort = { flow: self, host, paragraph: None, }
  port
}

///|
impl TextLayoutPort with fn flow_box(_, _, _, _) {
  ()
}

///|
impl TextLayoutPort with fn flow_placement(_, _, placement) {
  placement
}

///|
impl TextLayoutPort for WritingPort with fn flow_placement(
  self,
  slot,
  placement,
) {
  guard self.flow.slots.get(slot) is Some(entry) && entry.direction is Some(Rtl) else {
    return placement
  }
  match placement {
    BottomStart => BottomEnd
    BottomEnd => BottomStart
    TopStart => TopEnd
    TopEnd => TopStart
    LeftStart => RightStart
    LeftEnd => RightEnd
    RightStart => LeftStart
    RightEnd => LeftEnd
    Center | ViewportOffset(_, _) => placement
  }
}

///|
impl TextLayoutPort for WritingPort with fn flow_box(self, s, slot, placed) {
  let flow = self.flow
  guard physical_equal(flow.scene, s) && slot >= 0 && slot < s.slot_gen.length() else {
    return
  }
  let entry = flow.slot(slot)
  if !placed {
    // Parent placement precedes its children. A layer stack skips its synthetic root.
    let next = match entry.binding {
      Some(dir) => Some(dir)
      None => {
        let parent = s.parents[slot]
        if parent < 0 || (parent == s.root.idx && s.has_layer_stack()) {
          flow.base
        } else {
          flow.slot(parent).direction
        }
      }
    }
    if entry.direction != next {
      entry.direction = next
      // A change of paragraph direction can affect wrapping. Retire the old shape
      // before either measurement or final placement can reuse it.
      s.measure_cache[slot] = MeasureCache2::empty()
      if s.kinds[slot] is Text {
        s.retire_shape(slot)
      }
    }
    s.measure_cache[slot].rtl = next is Some(Rtl)
    self.paragraph = next
    return
  }
  let dir = entry.direction.unwrap_or(Ltr)
  let old = entry.previous
  entry.previous = dir
  if dir is Ltr && old is Ltr {
    return
  }
  // Convert before the engine clamps the old physical offset to the new width.
  let max_x = s.max_scroll_d(slot).0
  let start = old.offset(s.scroll_x[slot], entry.limit)
  s.scroll_x[slot] = dir.offset(start, max_x)
  entry.limit = max_x
  let st = s.layouts[slot]
  let (pl, pr, _, _, pad, _) = box_edges(st)
  let rect = s.rects[slot]
  if s.kinds[slot] is Text {
    let align = s.text_styles[slot].format.align()
    let physical = match (dir, align) {
      (Rtl, Start) => TextAlign::End
      (Rtl, End) => Start
      _ => align
    }
    let reserve = if (s.control_flags[slot] & ctrl_editable_text) != 0U {
      2.0F
    } else {
      0.0F
    }
    place_aligned_lines(
      s,
      slot,
      rect.w - pad - reserve,
      q => self.host.line_spans(q),
      physical,
    )
  } else if dir is Rtl {
    // Visible overflow extends beyond the inline end. Only a scroller shifts its origin.
    let extent = rect.w + Float::from_double(max_x) + pl - pr
    for c = s.first_child[slot]; c >= 0; c = s.next_sibling[c] {
      let r = s.rects[c]
      let child = s.layouts[c]
      if child.grid.absolute is Some(_) {
        continue
      }
      let diff = if st.grid.tracks is Some(_) {
        0.0F
      } else {
        @nb.sanitize_float(child.margin_l) - @nb.sanitize_float(child.margin_r)
      }
      s.rects[c] = { ..r, x: extent - r.x - r.w + diff, }
    }
  }
}

///|
impl TextLayoutPort for WritingPort with fn font_epoch(self) {
  self.host.font_epoch()
}

///|
impl TextLayoutPort for WritingPort with fn shape_paragraph(
  self,
  text,
  size,
  width,
) {
  guard self.paragraph is Some(dir) else {
    return self.host.shape_paragraph(text, size, width)
  }
  let style = { ..TextStyle::default(), font_size_pt: size, wrap: width >= 0, }
  self.host.shape_styled(StyledText::new(text, style, width, direction=dir))
}

///|
impl TextLayoutPort for WritingPort with fn shape_styled(self, req) {
  guard self.paragraph is Some(direction) else {
    return self.host.shape_styled(req)
  }
  let directed = { ..req, direction: Some(direction), }
  if req.runs.any(r => (r.attrs & RunBoxBit) != 0U) {
    let boxes = req.runs.filter_map(r => {
      if (r.attrs & RunBoxBit) != 0U {
        Some(r.start)
      } else {
        None
      }
    })
    self.host.shape_styled(directed.place_boxes(boxes))
  } else {
    self.host.shape_styled(directed)
  }
}

///|
impl TextLayoutPort for WritingPort with fn release_shape(self, id) {
  self.host.release_shape(id)
}

///|
impl TextLayoutPort for WritingPort with fn caret_x_for_utf16(
  self,
  id,
  line,
  pos,
) {
  self.host.caret_x_for_utf16(id, line, pos)
}

///|
impl TextLayoutPort for WritingPort with fn utf16_for_x(self, id, line, x) {
  self.host.utf16_for_x(id, line, x)
}

///|
impl TextLayoutPort for WritingPort with fn glyph_utf16_for_x(self, id, line, x) {
  self.host.glyph_utf16_for_x(id, line, x)
}

///|
impl TextLayoutPort for WritingPort with fn line_spans(self, q) {
  self.host.line_spans(q)
}

///|
/// Direction of the most recent layout, including overrides on ancestors.
pub fn WritingFlow::direction_at(
  self : WritingFlow,
  id : StableId,
) -> WritingDirection {
  if self.scene.is_valid(id) {
    self.slot(id.idx).direction.unwrap_or(Ltr)
  } else {
    Ltr
  }
}
