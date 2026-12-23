///|
pub(all) enum DiffInput {
  Texts(String, String)
  Patch(Array[@diff.FilePatch])
}

///|
#derive(Eq)
pub(all) enum DiffLayout {
  Split
  Unified
}

///|
pub(all) enum Expand {
  Up
  Down
  All
}

///|
pub struct HunkActions {
  index : Int32
  accept : () -> Unit
  revert : () -> Unit
}

///|
/// All indices are zero-based. Only file visibility and gap expansion belong to the
/// view. Source changes replace the snapshot and invalidate outstanding hunk actions.
pub struct DiffView {
  left : CodePane
  right : CodePane?
  priv state : DiffState
}

///|
priv struct Section {
  model : @diff.Diff
  header : String
  old_at : Int32
  new_at : Int32
  base : UInt64
}

///|
priv struct DiffFile {
  title : String
  sections : Array[Section]
  added : Int32
  deleted : Int32
}

///|
priv struct DiffState {
  files : @signal.Signal[Array[DiffFile]]
  collapsed : Map[Int32, Bool]
  gaps : Map[Int32, (Int32, Int32)]
  revision : @signal.Signal[Int32]
  changes : Array[Int32]
  headers : Array[Int32]
  mut current : Int32
  mut change : ((Int32, Bool) -> Unit)?
}

///|
pub fn DiffView::stats(self : DiffView) -> (Int32, Int32) {
  let mut a = 0
  let mut d = 0
  for file in self.state.files.get() {
    a += file.added
    d += file.deleted
  }
  (a, d)
}

///|
fn DiffState::refresh(self : DiffState) -> Unit {
  self.revision.set(self.revision.peek() + 1)
}

///|
fn DiffState::toggle(self : DiffState, file : Int32) -> Unit {
  self.collapsed[file] = !self.collapsed.get_or_default(file, false)
  self.refresh()
}

///|
pub fn DiffView::toggle_file(self : DiffView, file : Int32) -> Unit {
  if self.state.files.peek().get(file) is Some(_) {
    self.state.toggle(file)
  }
}

///|
fn DiffState::expand(self : DiffState, gap : Int32, direction : Expand) -> Unit {
  let (top, bottom) = self.gaps.get_or_default(gap, (0, 0))
  self.gaps[gap] = match direction {
    Down => (top + 20, bottom)
    Up => (top, bottom + 20)
    All => (1073741824, 0)
  }
  self.refresh()
}

///|
pub fn DiffView::expand(
  self : DiffView,
  gap : Int32,
  direction : Expand,
) -> Unit {
  self.state.expand(gap, direction)
}

///|
fn DiffView::go(self : DiffView, row : Int32) -> Unit {
  self.left.scroll.set_offset(0.0, row.to_double() * code_pitch)
  if self.right is Some(p) {
    p.scroll.set_offset(0.0, row.to_double() * code_pitch)
  }
}

///|
pub fn DiffView::scroll_to_file(self : DiffView, file : Int32) -> Unit {
  if self.state.headers.get(file) is Some(row) {
    self.go(row)
  }
}

///|
fn DiffView::step(self : DiffView, delta : Int32) -> Unit {
  let state = self.state
  let n = state.changes.length()
  if n == 0 {
    return
  }
  state.current = if state.current < 0 && delta < 0 {
    n - 1
  } else {
    (state.current + delta + n) % n
  }
  self.go(state.changes[state.current])
}

///|
pub fn DiffView::next_change(self : DiffView) -> Unit {
  self.step(1)
}

///|
pub fn DiffView::previous_change(self : DiffView) -> Unit {
  self.step(-1)
}

///|
pub fn DiffView::accept_hunk(self : DiffView, index : Int32) -> Unit {
  if self.state.change is Some(f) {
    f(index, true)
  }
}

///|
pub fn DiffView::revert_hunk(self : DiffView, index : Int32) -> Unit {
  if self.state.change is Some(f) {
    f(index, false)
  }
}

///|
fn diff_files(
  input : DiffInput,
  name : String,
  ignore_whitespace : Bool,
) -> Array[DiffFile] {
  match input {
    Texts(a, b) => {
      let model = @diff.compare(a, b, ignore_whitespace~)
      [
        {
          title: "Modified  " + name,
          sections: [{ model, old_at: 0, new_at: 0, header: "", base: 1UL, }],
          added: model.stats.added,
          deleted: model.stats.deleted,
        },
      ]
    }
    Patch(files) => {
      let mut base = 1UL
      files.map(file => {
        let mut added = 0
        let mut deleted = 0
        let sections = file.hunks.map(h => {
          let model = @diff.compare(
            h.old.join(""),
            h.new.join(""),
            ignore_whitespace~,
          )
          added += model.stats.added
          deleted += model.stats.deleted
          let s : Section = {
            model,
            old_at: h.old_start,
            new_at: h.new_start,
            header: h.header,
            base,
          }
          base += (model.old.length() + model.new.length() + 1).to_uint64()
          s
        })
        let path = if file.status is Deleted {
          file.old_path
        } else {
          file.new_path
        }
        let title = if file.binary {
          "Binary  " + path
        } else {
          match file.status {
            Created => "New  " + path
            Deleted => "Deleted  " + path
            Copied => "Copy  " + file.old_path + " → " + path
            Renamed => "Rename  " + file.old_path + " → " + path
            ModeOnly =>
              "Mode  " +
              path +
              "  " +
              file.old_mode.unwrap_or("") +
              " → " +
              file.new_mode.unwrap_or("")
            Modified => "Modified  " + path
          }
        }
        DiffFile::{ title, sections, added, deleted, }
      })
    }
  }
}

///|
priv struct DiffRows {
  ui : Ui
  state : DiffState
  left : CodeRows
  right : CodeRows?
  columns : Int32
  highlight : ((String) -> Array[@engine.TextRun])?
  actions : ((@signal.Scope, @signal.NodeHandle, HunkActions) -> Unit)?
}

///|
fn diff_text(s : String) -> String {
  if s.has_suffix("\n") {
    s[:s.length() - 1].to_owned()
  } else {
    s
  }
}

///|
fn diff_runs(
  text : String,
  other : String?,
  tint : Int32,
  p : Palette,
  highlight : ((String) -> Array[@engine.TextRun])?,
) -> Array[@engine.TextRun] {
  let marks = match other {
    None => []
    Some(s) =>
      if tint < 0 {
        @diff.inline_changes(text, s).left
      } else {
        @diff.inline_changes(s, text).right
      }
  }
  let syntax = match highlight {
    Some(f) => f(text)
    None => []
  }
  let result = []
  fn segment(a : Int32, z : Int32, color : @nb.Color?) -> Unit {
    intersections(a, z, marks, (start, end, hit) => {
      if hit || color is Some(_) {
        let background = if hit {
          code_bg(p, tint, true)
        } else {
          @nb.Color::transparent()
        }
        result.push(@engine.TextRun::new(start, end, color?, background~))
      }
    })
  }
  let mut at = 0
  for run in syntax {
    if run.start >= at && run.end > run.start && run.end <= text.length() {
      segment(at, run.start, None)
      segment(run.start, run.end, run.color())
      at = run.end
    }
  }
  segment(at, text.length(), None)
  result
}

///|
fn DiffRows::chunk(
  self : DiffRows,
  s : Section,
  a : Int32,
  b : Int32,
  n : Int32,
  changed : Bool,
  mate? : Int32,
) -> Unit {
  if n <= 0 {
    return
  }
  let left = self.left
  let right = self.right
  let old = s.model.old
  let new = s.model.new
  let highlight = self.highlight
  fn add(data : CodeRows, minus : Bool, start : Int32, count : Int32) -> Unit {
    let source = if minus { old } else { new }
    let target = if minus { new } else { old }
    let offset = if minus { a } else { b }
    let peer = mate.unwrap_or(if minus { b } else { a })
    if offset < 0 {
      return
    }
    let tint = if !changed { 0 } else if minus { -1 } else { 1 }
    let prefix = if minus { s.base } else { s.base + old.length().to_uint64() }
    let key = prefix + (offset + start).to_uint64()
    let read = (d : Int32) => {
      let i = start + d
      let text = diff_text(source[offset + i])
      let other = if changed && peer >= 0 {
        Some(diff_text(target[peer + i]))
      } else {
        None
      }
      let number = (if minus { s.old_at } else { s.new_at }) + offset + i + 1
      let sign = if tint < 0 { " −" } else if tint > 0 { " +" } else { "  " }
      let name = if tint < 0 {
        "Deleted"
      } else if tint > 0 {
        "Added"
      } else {
        "Context"
      }
      CodeLine::{
        text,
        gutter: number.to_string() + sign,
        label: "\{name} \{number}",
        tint,
        runs: p => diff_runs(text, other, tint, p, highlight),
      }
    }
    if self.columns == 0 {
      data.add(key, count, read)
    } else {
      let parts = cuts(diff_text(source[offset + start]), self.columns)
      for j in 0..<(parts.length() - 1) {
        data.add(
          (key << 24) + parts[j].to_uint64(),
          1,
          read,
          from=parts[j],
          to=parts[j + 1],
        )
      }
    }
  }
  fn emit(start : Int32, count : Int32) -> Unit {
    match right {
      Some(r) => {
        add(left, true, start, count)
        add(r, false, start, count)
        let end = left.height.max(r.height)
        left.height = end
        r.height = end
      }
      None => {
        if changed && a >= 0 {
          add(left, true, start, count)
        }
        if b >= 0 {
          add(left, false, start, count)
        }
      }
    }
  }
  if self.columns == 0 {
    emit(0, n)
  } else {
    for i in 0..<n {
      emit(i, 1)
    }
  }
}

///|
fn DiffRows::control(
  self : DiffRows,
  build : (@signal.Scope, @signal.NodeHandle) -> Unit,
) -> Unit {
  self.left.control(build)
  if self.right is Some(r) {
    r.height += 1
  }
}

///|
fn Ui::diff_disclosure(
  self : Ui,
  sc : @signal.Scope,
  row : @signal.NodeHandle,
  title : String,
  open : Bool,
  press : () -> Unit,
) -> Unit {
  let button = self.disclosure_header(
    sc,
    row,
    self.next_key(),
    () => title,
    () => open,
    _ => press(),
    always,
    embedded=true,
  )
  self.driver.set_ax_role(button, Some(Disclosure(open))) |> ignore
  row.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), bg: self.palette.get().bg_hover, })
  })
}

///|
fn DiffRows::gap(
  self : DiffRows,
  s : Section,
  i : Int32,
  a : Int32,
  b : Int32,
  n : Int32,
  context : Int32,
) -> Unit {
  let state = self.state
  let ui = self.ui
  let (x, y) = state.gaps.get_or_default(i, (0, 0))
  let top = if i == 0 { 0 } else { context }
  let bottom = if i == s.model.hunks.length() { 0 } else { context }
  let first = top + x
  let last = bottom + y
  let hidden = n - first - last
  if !s.header.is_empty() || hidden <= 1 {
    self.chunk(s, a, b, n, false)
    return
  }
  self.chunk(s, a, b, first, false)
  self.control((sc, row) => {
    ui.link(sc, row, ui.next_key(), () => "↑", () => state.expand(i, Up))
    |> ignore
    ui.link(sc, row, ui.next_key(), () => "↓", () => state.expand(i, Down))
    |> ignore
    let rest = ui.surface(sc, row, layout={
      ..@engine.LayoutStyle::default().with_h(Pct(100.0)).with_w(Pt(0.0)),
      flex_grow: 1.0,
    })
    ui.diff_disclosure(sc, rest, "\{hidden} unchanged lines", false, () => {
      state.expand(i, All)
    })
  })
  self.chunk(s, a + n - last, b + n - last, last, false)
}

///|
fn DiffRows::section(self : DiffRows, s : Section, context : Int32) -> Unit {
  let ui = self.ui
  if !s.header.is_empty() {
    self.control((sc, row) => {
      ui.text(sc, row, () => s.header, size=12.0, color=p => p.text_muted)
      |> ignore
    })
  }
  let model = s.model
  let mut a = 0
  let mut b = 0
  for i, h in model.hunks {
    self.gap(s, i, a, b, h.old_start - a, context)
    self.state.changes.push(self.left.height)
    if self.actions is Some(render) && self.state.change is Some(change) {
      let index = i
      self.control((sc, row) => {
        render(sc, row, {
          index,
          accept: () => change(index, true),
          revert: () => change(index, false),
        })
      })
    }
    let n = h.old_end - h.old_start
    let m = h.new_end - h.new_start
    if n.min(m) > 0 && n + m <= 2048 {
      let pairs = model.pairs(i)
      if self.right is Some(_) {
        for pair in pairs {
          self.chunk(
            s,
            pair.left.unwrap_or(-1),
            pair.right.unwrap_or(-1),
            1,
            true,
          )
        }
      } else {
        for pair in pairs {
          if pair.left is Some(l) {
            self.chunk(s, l, -1, 1, true, mate?=pair.right)
          }
        }
        for pair in pairs {
          if pair.right is Some(r) {
            self.chunk(s, -1, r, 1, true, mate?=pair.left)
          }
        }
      }
    } else if self.right is Some(_) {
      let common = n.min(m)
      self.chunk(s, h.old_start, h.new_start, common, true)
      self.chunk(s, h.old_start + common, -1, n - common, true)
      self.chunk(s, -1, h.new_start + common, m - common, true)
    } else {
      self.chunk(s, h.old_start, -1, n, true)
      self.chunk(s, -1, h.new_start, m, true)
    }
    a = h.old_end
    b = h.new_end
  }
  self.gap(s, model.hunks.length(), a, b, model.old.length() - a, context)
}

///|
fn mirror(
  sc : @signal.Scope,
  left : CodePane,
  right : CodePane,
  horizontal~ : Bool,
) -> Unit {
  let a = if horizontal { left.horizontal } else { left.scroll }
  let b = if horizontal { right.horizontal } else { right.scroll }
  let mut last = (0.0, 0.0)
  sc.effect(() => {
    let l = a.offset()
    let r = b.offset()
    if l != r {
      if l != last {
        b.set_offset(l.0, l.1)
        if !horizontal {
          right.list.converge() |> ignore
        }
        last = l
      } else {
        a.set_offset(r.0, r.1)
        if !horizontal {
          left.list.converge() |> ignore
        }
        last = r
      }
    } else {
      last = l
    }
  })
}

///|
pub fn Ui::diff_view(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  source : () -> DiffInput,
  viewport_h~ : Double,
  layout~ : DiffLayout = Split,
  name~ : String = "Changes",
  context_lines~ : Int32 = 3,
  ignore_whitespace~ : Bool = false,
  soft_wrap~ : Bool = false,
  highlight? : (String) -> Array[@engine.TextRun],
  on_change? : (String, String) -> Unit,
  actions? : (@signal.Scope, @signal.NodeHandle, HunkActions) -> Unit,
) -> DiffView {
  let root = self.surface(sc, parent, key~, layout={
    ..@engine.LayoutStyle::default().with_h(Pt(Float::from_double(viewport_h))),
    direction: Row,
    flex_shrink: 0.0,
    gap: 1.0,
  })
  let size = self.driver.watch_node_size(root)
  let state : DiffState = {
    files: sc.signal([]),
    collapsed: Map([]),
    gaps: Map([]),
    revision: sc.signal(0),
    changes: [],
    headers: [],
    current: -1,
    change: None,
  }
  sc.on_cleanup(() => state.change = None)
  let left = sc.signal(CodeRows::new())
  let right = sc.signal(CodeRows::new())
  let pane = self.code_pane(
    sc,
    root,
    self.next_key(),
    left,
    viewport_h,
    54.0,
    if layout == Unified {
      "Changes"
    } else {
      "Before"
    },
  )
  let other = if layout == Split {
    let r = self.code_pane(
      sc,
      root,
      self.next_key(),
      right,
      viewport_h,
      54.0,
      "After",
    )
    mirror(sc, pane, r, horizontal=false)
    mirror(sc, pane, r, horizontal=true)
    Some(r)
  } else {
    None
  }
  sc.effect(() => {
    let input = source()
    let files = diff_files(input, name, ignore_whitespace)
    state.change = match (input, on_change) {
      (Texts(a, b), Some(f)) =>
        Some((index, accept) => {
          if !physical_equal(state.files.peek(), files) {
            return
          }
          let d = files[0].sections[0].model
          if accept {
            if d.accept_hunk(index) is Some(text) {
              f(text, b)
            }
          } else if d.revert_hunk(index) is Some(text) {
            f(a, text)
          }
        })
      _ => None
    }
    state.gaps.clear()
    state.current = -1
    state.files.set(files)
  })
  sc.effect(() => {
    let files = state.files.get()
    state.revision.get() |> ignore
    state.headers.clear()
    state.changes.clear()
    let columns = if soft_wrap {
      let width = size().0.to_double() /
        (if layout == Split { 2.0 } else { 1.0 })
      ((width - 80.0) / 7.5).to_int().max(8)
    } else {
      0
    }
    let rows : DiffRows = {
      ui: self,
      state,
      left: CodeRows::new(),
      right: if layout == Split {
        Some(CodeRows::new())
      } else {
        None
      },
      columns,
      highlight,
      actions,
    }
    let mut width = 0
    for i, file in files {
      state.headers.push(rows.left.height)
      let open = !state.collapsed.get_or_default(i, false)
      let title = file.title + "   +\{file.added}  −\{file.deleted}"
      let index = i
      rows.control((child, row) => {
        self.diff_disclosure(child, row, title, open, () => state.toggle(index))
      })
      if open {
        for section in file.sections {
          rows.section(section, context_lines.clamp(min=0, max=1000000))
          if !soft_wrap {
            for text in section.model.old {
              width = width.max(text.length())
            }
            for text in section.model.new {
              width = width.max(text.length())
            }
          }
        }
      }
    }
    rows.left.finish()
    rows.left.width = if soft_wrap { 0 } else { width.min(1000000) * 8 + 80 }
    left.set(rows.left)
    if rows.right is Some(r) {
      r.finish()
      r.width = rows.left.width
      right.set(r)
    }
  })
  { left: pane, right: other, state, }
}
