///|
/// Reveal an available one-based source line, unfolding it without selecting
/// it. Give the path on the requested side for a multi-file patch. Returns
/// false for missing, ambiguous or not yet loaded lines.
pub fn DiffView::reveal_line(
  self : DiffView,
  line : Int32,
  side~ : DiffSide = After,
  path? : String,
) -> Bool {
  guard (self.state.ready)() else { return false }
  let files = self.state.files.peek()
  guard line > 0 && (path is Some(_) || files.length() == 1) else {
    return false
  }
  let mut found = None
  for file in files {
    for s in file.sections {
      if (path is None || path == Some(s.path(side))) && s.has(side, line) {
        guard found is None else { return false }
        found = Some(s)
      }
    }
  }
  guard found is Some(s) else { return false }
  self.state.reveal(s, side, line)
  true
}

///|
fn DiffState::reveal(
  self : DiffState,
  section : Section,
  side : DiffSide,
  line : Int32,
) -> Unit {
  self.open_line(section, side, line)
  self.comments.goal = None
  self.target = Some((section, side, line))
  self.refresh()
}

///|
priv struct DiffTick {
  section : Section
  hunk : @diff.Hunk
  top : Float
  bottom : Float
}

///|
/// Use the two source lengths so folds, wrapping and comments never move a target.
fn diff_ticks(files : Array[DiffFile]) -> Array[DiffTick] {
  let sections = files.iter().flat_map(f => f.sections.iter()).collect()
  let total = sections.fold(init=0, (sum, s) => {
    sum + s.model.old.length() + s.model.new.length() + 1
  })
  let marks = []
  let mut offset = 0
  for s in sections {
    let at = (n : Int32) => Float::from_int(offset + n) / Float::from_int(total)
    for h in s.model.hunks {
      marks.push(DiffTick::{
        section: s,
        hunk: h,
        top: at(h.old_start + h.new_start),
        bottom: at(h.old_end + h.new_end),
      })
    }
    offset += s.model.old.length() + s.model.new.length() + 1
  }
  marks
}

///|
fn Ui::diff_overview(
  self : Ui,
  sc : @signal.Scope,
  root : @signal.NodeHandle,
  view : DiffView,
  width : Float,
  height : Float,
) -> Unit {
  let node = self.surface(sc, root, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(width)).with_h(Pt(height)),
    flex_shrink: 0,
  })
  let marks = sc.signal([])
  let current = sc.signal(-1)
  sc.effect(() => {
    marks.set(diff_ticks(view.state.files.get()))
    current.set(-1)
  })
  let choose = (i : Int32) => {
    guard (view.state.ready)() && marks.peek().get(i) is Some(t) else { return }
    current.set(i)
    let s = t.section
    let h = t.hunk
    if h.old_end > h.old_start {
      view.state.reveal(s, Before, s.old_at + h.old_start + 1)
    } else {
      view.state.reveal(s, After, s.new_at + h.new_start + 1)
    }
  }
  let step = (by : Int32) => {
    let n = marks.peek().length()
    guard n > 0 else { return }
    let i = current.peek()
    choose(if i < 0 && by < 0 { n - 1 } else { (i + by + n) % n })
  }
  let at = (y : Float) => {
    let mut best = 2.0F
    let mut index = -1
    for i, t in marks.peek() {
      let d = (t.top - y).max(y - t.bottom).max(0)
      if d < best {
        best = d
        index = i
      }
    }
    choose(index)
  }
  self.driver.bind_canvas(node, size => {
    let p = self.palette.get()
    let out = size.buffer()
    let w = out.width_px
    let h = out.height_px
    let inset = (size.scale() * 2).to_int()
    for y in 0..<h {
      for x in 0..<w {
        out.set(x, y, p.bg_input)
      }
    }
    let selected = current.get()
    for i, t in marks.get() {
      let a = (t.top * Float::from_int(h)).to_int()
      let b = (t.bottom * Float::from_int(h)).to_int().max(a + inset + 1).min(h)
      let from = if t.hunk.old_start < t.hunk.old_end { inset } else { w / 2 }
      let to = if t.hunk.new_start < t.hunk.new_end { w - inset } else { w / 2 }
      for y in a..<b {
        for x in from..<to {
          out.set(x, y, if x < w / 2 { p.text_error } else { p.success })
        }
        if i == selected {
          out.set(0, y, p.accent)
        }
      }
    }
    out
  })
  self.bind_focus_ring(node)
  node.bind_control_flags(() => control_flags(!marks.get().is_empty(), 0U))
  self.bind_ax_slider(
    sc,
    node,
    () => self.word(DiffOverview, "Change overview"),
    () => {
      marks.get().get(current.get()).map_or(0.0F, t => (t.top + t.bottom) / 2)
    },
    () => {
      let n = marks.get().length()
      self.word(
        DiffChanges(n),
        if n == 1 {
          "1 change"
        } else {
          "\{n} changes"
        },
      )
    },
    step,
    at,
    0,
    1,
    1,
  )
  self.driver.on_keys(node, () => {
    [
      (@engine.chord_key(0U, @engine.vk_up), () => step(-1)),
      (@engine.chord_key(0U, @engine.vk_down), () => step(1)),
      (@engine.chord_key(0U, @engine.vk_home), () => choose(0)),
      (
        @engine.chord_key(0U, @engine.vk_end),
        () => choose(marks.peek().length() - 1),
      ),
    ]
  })
  |> ignore
  self.driver.on_drag(node, touch_y=true, ev => {
    if ev.phase is Down && ev.rect.h > 0 {
      self.driver.focus_id(node.id()) |> ignore
      at((ev.y - ev.rect.y) / ev.rect.h)
    }
  })
  |> ignore
}
