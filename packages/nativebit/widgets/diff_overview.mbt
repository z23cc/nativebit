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
fn Ui::bind_overview_slider(
  self : Ui,
  sc : @signal.Scope,
  node : @signal.NodeHandle,
  ranges : () -> Array[(Float, Float)],
  pick : (Int32) -> Unit,
) -> @signal.Signal[Int32] {
  let cur = sc.signal(-1)
  let cnt = () => ranges().length()
  let choose = (i : Int32) => {
    if i >= 0 && i < cnt() {
      cur.set(i)
      pick(i)
    }
  }
  let step = (by : Int32) => {
    let (n, i) = (cnt(), cur.peek())
    if n > 0 {
      choose(if i < 0 && by < 0 { n - 1 } else { (i + by + n) % n })
    }
  }
  let hit = (y : Float) => {
    let mut best = 2.0F
    let mut idx = -1
    for i, r in sc.graph().untrack(ranges) {
      let d = (r.0 - y).max(y - r.1).max(0)
      if d < best {
        best = d
        idx = i
      }
    }
    choose(idx)
  }
  self.bind_focus_ring(node)
  node.bind_control_flags(() => control_flags(cnt() > 0, 0U))
  let lbl = () => self.word(DiffOverview, "Change overview")
  let val = () => ranges().get(cur.get()).map_or(0.0F, r => (r.0 + r.1) / 2)
  let txt = () => {
    let n = cnt()
    self.word(DiffChanges(n), if n == 1 { "1 change" } else { "\{n} changes" })
  }
  self.bind_ax_slider(sc, node, lbl, val, txt, step, hit, 0, 1, 1)
  let kc = (k : UInt32, f : () -> Unit) => (@engine.chord_key(0U, k), f)
  let keys = [
    kc(@engine.vk_up, () => step(-1)),
    kc(@engine.vk_down, () => step(1)),
    kc(@engine.vk_home, () => choose(0)),
    kc(@engine.vk_end, () => choose(cnt() - 1)),
  ]
  ignore(self.driver.on_keys(node, () => keys))
  ignore(
    self.driver.on_drag(node, touch_y=true, ev => {
      if ev.phase is Down && ev.rect.h > 0 {
        if cnt() > 0 {
          ignore(self.driver.focus_id(node.id()))
        }
        hit((ev.y - ev.rect.y) / ev.rect.h)
      }
    }),
  )
  cur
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
  let def = @engine.LayoutStyle::default().with_w(Pt(width)).with_h(Pt(height))
  let node = self.surface(sc, root, layout={ ..def, flex_shrink: 0, })
  let marks : @signal.Signal[Array[DiffTick]] = sc.signal([])
  let ranges = () => {
    guard (view.state.ready)() else { return [] }
    marks.get().map(t => (t.top, t.bottom))
  }
  let current = self.bind_overview_slider(sc, node, ranges, i => {
    if marks.peek().get(i) is Some(t) {
      let (s, h) = (t.section, t.hunk)
      let old = h.old_end > h.old_start
      let at = if old { s.old_at + h.old_start } else { s.new_at + h.new_start }
      view.state.reveal(s, if old { Before } else { After }, at + 1)
    }
  })
  sc.effect(() => {
    marks.set(diff_ticks(view.state.files.get()))
    current.set(-1)
  })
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
}
