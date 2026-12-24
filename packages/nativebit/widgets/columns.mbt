///|
priv struct TextColumn {
  start : Int32
  text : String
  joint : String
}

///|
/// Break only between shaped lines. Move an explicit line break to the joint
/// so that it survives copying without creating a blank line at the bottom.
fn split_columns(
  source : String,
  lines : Array[@engine.ShapedLine],
  count : Int32,
) -> Array[TextColumn] {
  let n = count.min(lines.length()).max(1)
  let height = (l : @engine.ShapedLine) => {
    (l.ascent_pt + l.descent_pt + l.leading_pt + l.gap_after_pt).max(0.0F)
  }
  let mut remaining = lines.fold(init=0.0F, (sum, l) => sum + height(l))
  let uniform = lines.length() < 2 ||
    lines.all(l => height(l) == height(lines[0]))
  let mut start = 0
  let mut joint = ""
  let mut line = 0
  Array::makei(n, i => {
    let left = n - i
    if uniform || left == 1 {
      line += (lines.length() - line + left - 1) / left
    } else {
      // Mixed scripts can have different line heights. Choose the nearest
      // boundary to an equal share, reserving a line for each later column.
      let target = remaining / Float::from_int(left)
      let mut used = height(lines[line])
      line += 1
      while line <= lines.length() - left &&
            used + height(lines[line]) * 0.5F <= target {
        used += height(lines[line])
        line += 1
      }
      remaining -= used
    }
    let next = if left == 1 { source.length() } else { lines[line].utf16_start }
    let mut end = next
    if left > 1 && end > start && source[end - 1] == 10 {
      end -= 1
      if end > start && source[end - 1] == 13 {
        end -= 1
      }
    }
    let part = { start, text: source[start:end].to_owned(), joint, }
    start = next
    joint = source[end:next].to_owned()
    part
  })
}

///|
/// A static paragraph in up to 16 columns. An installed WorkbenchExt rebalances
/// whole lines on width or font changes. Without it, the paragraph stays in one column.
pub fn Ui::text_columns(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  source : String,
  columns~ : Int32,
  gap~ : Float = 16,
  size~ : Float,
  color~ : (Palette) -> @nb.Color,
  format~ : @engine.TextFormat = @engine.TextFormat::plain(),
) -> Selectable {
  let count = columns.clamp(min=1, max=16)
  let gap = gap.max(0)
  let node = self.add_box(sc, parent, key, layout={
    ..@engine.LayoutStyle::default(),
    direction: Row,
    align_items: Start,
    flex_shrink: 0,
    gap,
  })
  let driver = self.driver
  driver.set_ax_role(node, Some(Group)) |> ignore
  let parts = sc.signal(split_columns(source, [], 1))
  let width = sc.signal(0.0F)
  let children : Map[Int32, @engine.StableId] = Map([])
  @signal.for_each_in(
    sc,
    node,
    () => Array::makei(parts.get().length(), i => i.to_uint64() + 1UL),
    (child, k) => {
      let i = k.to_int() - 1
      let text = self.new_text(
        child,
        0UL,
        () => parts.get().get(i).map_or("", p => p.text),
        size=_ => size,
        color~,
        wrap=true,
        format~,
      )
      text.bind_layout(() => {
        let w = width.get()
        @engine.LayoutStyle::default().with_w(
          if w > 0 {
            Pt(w)
          } else {
            Pct(1)
          },
        )
      })
      children[i] = text.id()
      child.on_cleanup(() => children.remove(i))
      text
    },
  )
  let items = () => {
    let cols = parts.get()
    let items : @signal.TextItems = {
      count: () => cols.length(),
      key: i => i.to_uint64() + 1UL,
      index: k => {
        if k > 0UL && k <= cols.length().to_uint64() {
          Some(k.to_int() - 1)
        } else {
          None
        }
      },
      text: i => cols[i].text,
      joint: i => cols[i].joint,
      shown: () => {
        let out = []
        for i in 0..<cols.length() {
          if children.get(i) is Some(id) {
            out.push((i, id))
          }
        }
        out
      },
      copied: None,
      reveal: _ => (),
    }
    items
  }
  let region = driver.text_region(
    node,
    color=() => self.palette.get().selection(),
    items~,
  )
  let mut last = None
  let after_layout = (shaper : &@engine.TextLayoutPort) => {
    guard !sc.graph().is_write_gate_closed() &&
      driver.scene().layout_rect(node.id()) is Some(rect) &&
      rect.w > 0 else {
      return false
    }
    let current = (rect.w, shaper.font_epoch())
    if last == Some(current) {
      return false
    }
    last = Some(current)
    let mut n = count
    while n > 1 && rect.w < Float::from_int(n) * (gap + size) - gap {
      n -= 1
    }
    let w = (rect.w + gap) / Float::from_int(n) - gap
    let style = {
      ..@engine.TextStyle::default(),
      wrap: true,
      font_size_pt: size,
      format,
    }
    let paragraph = shaper.shape_styled(
      @engine.StyledText::new(source, style, w),
    )
    shaper.release_shape(paragraph.shape_id)
    let cols = split_columns(source, paragraph.lines, n)
    let old = parts.peek()
    let point = (p : @signal.TextPoint) => {
      let off = old[p.key.to_int() - 1].start + p.offset
      let mut i = 0
      while i + 1 < cols.length() && off >= cols[i + 1].start {
        i += 1
      }
      let p : @signal.TextPoint = {
        key: i.to_uint64() + 1UL,
        offset: (off - cols[i].start).min(cols[i].text.length()),
      }
      p
    }
    let selection = region.selection()
    sc
    .graph()
    .batch(() => {
      width.set(w)
      parts.set(cols)
      if selection is Some((a, b)) {
        region.select(point(a), point(b)) |> ignore
      }
    })
    true
  }
  driver.surface_ext().attach(@signal.ExtPart::new(after_layout~), owner=sc)
  { node, region, }
}
