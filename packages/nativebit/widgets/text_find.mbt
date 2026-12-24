///|
/// UTF-16 range in a document item or a logical log line.
#derive(Eq, Debug)
pub struct TextMatch {
  key : UInt64
  start : Int32
  end : Int32
  priv original : String
}

///|
struct TextFinder {
  ui : Ui
  scroll : @signal.Scroll?
  mut pending : (() -> Unit)?
  items : () -> @signal.TextItems
  log : @terminal.LogBuffer?
  hits : @signal.Signal[Array[TextMatch]]
  active : @signal.Signal[TextMatch?]
  error : @signal.Signal[String]
}

///|
fn TextFinder::new(
  ui : Ui,
  sc : @signal.Scope,
  items : () -> @signal.TextItems,
  scroll : @signal.Scroll?,
  log? : @terminal.LogBuffer,
) -> TextFinder {
  let hits = sc.signal([])
  let active = sc.signal(None)
  let finder : TextFinder = {
    ui,
    items,
    scroll,
    pending: None,
    log,
    hits,
    active,
    error: sc.signal(""),
  }
  if scroll is Some(_) {
    let after_layout = _ => {
      guard finder.pending is Some(go) else { return false }
      finder.pending = None
      go()
      true
    }
    ui.driver
    .surface_ext()
    .attach(@signal.ExtPart::new(after_layout~), owner=sc)
  }
  let groups : Map[UInt64, Array[TextMatch]] = Map([])
  sc.effect(() => {
    groups.clear()
    for m in hits.get() {
      groups.get_or_init(m.key, () => []).push(m)
    }
    ui.scene().mark_dirty(@engine.dirty_paint)
  })
  sc.effect(() => {
    active.get() |> ignore
    ui.scene().mark_dirty(@engine.dirty_paint)
  })
  sc.effect(() => {
    let old = hits.get()
    guard !old.is_empty() else { return }
    let page = items()
    let live = Map([])
    let kept = old.filter(m => {
      live.get_or_init(m.key, () => {
        guard (page.index)(m.key) is Some(i) else { return false }
        let text = finder.line(page, i, m.key)
        text == m.original || (log is None && text.has_prefix(m.original))
      })
    })
    if kept.length() < old.length() {
      hits.set(kept)
      if active.peek() is Some(m) && !kept.contains(m) {
        active.set(None)
      }
    }
  })
  ui.driver.bind_text_marks(sc, () => {
    let marks = []
    guard !groups.is_empty() else { return marks }
    let page = items()
    let color = ui.palette.peek().warning
    for (i, id) in (page.shown)() {
      let (key, offset) = finder.key((page.key)(i))
      guard groups.get(key) is Some(group) else { continue }
      let n = (page.text)(i).length()
      for m in group {
        let a = (m.start - offset).max(0)
        let b = (m.end - offset).min(n)
        if a < b {
          let alpha : Float = if active.peek() == Some(m) { 0.68 } else { 0.32 }
          marks.push((id, a, b, color.with_opacity(alpha)))
        }
      }
    }
    marks
  })
  finder
}

///|
/// CodeRows stores the soft-wrap offset above the logical line key.
fn TextFinder::key(self : TextFinder, k : UInt64) -> (UInt64, Int32) {
  if self.log is Some(_) {
    (k & ((1UL << 44) - 1UL), (k >> 44).to_int())
  } else {
    (k, 0)
  }
}

///|
fn TextFinder::line(
  self : TextFinder,
  items : @signal.TextItems,
  i : Int32,
  key : UInt64,
) -> String {
  match self.log {
    Some(b) => b.line((key - b.first_key()).to_int()).map_or("", l => l.text)
    None => (items.text)(i)
  }
}

///|
fn TextFinder::document(
  self : TextFinder,
  starts : Array[(Int32, UInt64, String)],
  bounded~ : Bool = false,
) -> String {
  let page = (self.items)()
  let out = StringBuilder()
  let mut pos = 0
  for i in 0..<(page.count)() {
    let (key, offset) = self.key((page.key)(i))
    if offset != 0 {
      continue
    }
    if i > 0 {
      let joint = (page.joint)(i)
      out.write_string(joint)
      pos += joint.length()
    }
    let line = self.line(page, i, key)
    starts.push((pos, key, line))
    out.write_string(line)
    pos += line.length()
    if bounded && pos > find_max_units {
      break
    }
  }
  out.to_string()
}

///|
pub fn TextFinder::plain_text(self : TextFinder) -> String {
  self.document([])
}

///|
/// Replace this snapshot of matches. A new search never changes the selection or focus.
pub fn TextFinder::find(
  self : TextFinder,
  query : String,
  ignore_case~ : Bool = false,
  whole_word~ : Bool = false,
  regex~ : Bool = false,
) -> Unit {
  self.pending = None
  let starts = []
  let flags = find_flags(ignore_case, whole_word, regex)
  let text = if query == "" { "" } else { self.document(starts, bounded=regex) }
  let (found, error) = find_all(text, query, flags)
  let hits = []
  for m in found {
    let i = last_before(starts.length(), i => starts[i].0 <= m.start)
    guard i >= 0 else { continue }
    let (at, key, original) = starts[i]
    if m.end <= at + original.length() {
      hits.push(TextMatch::{
        key,
        start: m.start - at,
        end: m.end - at,
        original,
      })
    }
  }
  self.error.set(error)
  self.active.set(None)
  self.hits.set(hits)
}

///|
pub fn TextFinder::find_error(self : TextFinder) -> String {
  let message = self.error.get()
  if message == "" {
    ""
  } else {
    self.ui.word(Failure(message), message)
  }
}

///|
pub fn TextFinder::matches(self : TextFinder) -> Array[TextMatch] {
  self.hits.get().copy()
}

///|
pub fn TextFinder::current(self : TextFinder) -> Int32? {
  self.active.get().bind(m => self.hits.get().search(m))
}

///|
pub fn TextFinder::reveal(self : TextFinder, hit : TextMatch) -> Bool {
  let page = (self.items)()
  guard self.hits.peek().contains(hit) && (page.index)(hit.key) is Some(first) else {
    return false
  }
  let mut i = first
  while i + 1 < (page.count)() {
    let (k, from) = self.key((page.key)(i + 1))
    if k != hit.key || from > hit.start {
      break
    }
    i += 1
  }
  self.pending = None
  self.active.set(Some(hit))
  let (_, offset) = self.key((page.key)(i))
  let show = () => {
    guard (page.shown)().iter().find_first(p => p.0 == i) is Some((_, id)) else {
      return false
    }
    self.ui.driver.reveal_text_range(id, hit.start - offset, hit.end - offset)
    true
  }
  if !show() && self.scroll is Some(scroll) {
    (page.reveal)(i)
    let position = () => self.ui.scene().scroll_offset_d(scroll.node.id())
    let y = position()
    self.pending = Some(() => {
      // The list mounts on the first pass. Its text has geometry on the next.
      if self.active.peek() == Some(hit) && position() == y {
        self.pending = Some(() => show() |> ignore)
      }
    })
  }
  true
}

///|
pub fn TextFinder::step(self : TextFinder, backward~ : Bool = false) -> Bool {
  let hits = self.hits.peek()
  let n = hits.length()
  guard n > 0 else { return false }
  let i = self.active
    .peek()
    .bind(m => hits.search(m))
    .unwrap_or(if backward { 0 } else { -1 })
  self.reveal(hits[(i + (if backward { n - 1 } else { 1 })) % n])
}
