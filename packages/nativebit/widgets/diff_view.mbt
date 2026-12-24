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
  mut right : CodePane?
  priv state : DiffState
}

///|
#derive(Eq, Debug)
pub(all) enum DiffSide {
  Before
  After
}

///|
pub struct DiffLine {
  path : String
  side : DiffSide
  number : Int32
  text : String
}

///|
priv struct Section {
  old_path : String
  new_path : String
  model : @diff.Diff
  header : String
  old_at : Int32
  new_at : Int32
  base : UInt64
}

///|
priv struct DiffFile {
  path : String
  title : String
  sections : Array[Section]
  added : Int32
  deleted : Int32
}

///|
/// What to accept or revert. The lines are ranges in the old and in the new text.
priv enum Change {
  Everything
  AtHunk(Int32)
  InLines((Int32, Int32), (Int32, Int32))
}

///|
priv struct DiffState {
  files : @signal.Signal[Array[DiffFile]]
  pick : @signal.Signal[LinePick?]
  mut map : LineMap
  collapsed : Map[String, Bool]
  gaps : Map[Int32, (Int32, Int32)]
  revision : @signal.Signal[Int32]
  changes : Array[Int32]
  headers : Array[Int32]
  mut current : Int32
  mut change : ((Change, Bool) -> Unit)?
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
  guard self.files.peek().get(file) is Some(f) else { return }
  self.collapsed[f.path] = !self.collapsed.get_or_default(f.path, false)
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
  let y = row.to_double() * self.left.row_h_pt
  self.left.scroll.set_offset(0.0, y)
  if self.right is Some(p) {
    p.scroll.set_offset(0.0, y)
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
    f(AtHunk(index), true)
  }
}

///|
pub fn DiffView::revert_hunk(self : DiffView, index : Int32) -> Unit {
  if self.state.change is Some(f) {
    f(AtHunk(index), false)
  }
}

///|
pub fn DiffView::accept_all(self : DiffView) -> Unit {
  if self.state.change is Some(f) {
    f(Everything, true)
  }
}

///|
pub fn DiffView::revert_all(self : DiffView) -> Unit {
  if self.state.change is Some(f) {
    f(Everything, false)
  }
}

///|
fn diff_files(
  input : DiffInput,
  name : String,
  ignore_whitespace : Bool,
  tr~ : (String) -> String = s => s,
) -> Array[DiffFile] {
  match input {
    Texts(a, b) => {
      let model = @diff.compare(a, b, ignore_whitespace~)
      [
        {
          path: name,
          title: tr("Modified") + "  " + name,
          sections: [
            {
              old_path: name,
              new_path: name,
              model,
              old_at: 0,
              new_at: 0,
              header: "",
              base: 1UL,
            },
          ],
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
            old_path: file.old_path,
            new_path: file.new_path,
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
          tr("Binary") + "  " + path
        } else {
          match file.status {
            Created => tr("New") + "  " + path
            Deleted => tr("Deleted") + "  " + path
            Copied => tr("Copy") + "  " + file.old_path + " → " + path
            Renamed => tr("Rename") + "  " + file.old_path + " → " + path
            ModeOnly =>
              tr("Mode") +
              "  " +
              path +
              "  " +
              file.old_mode.unwrap_or("") +
              " → " +
              file.new_mode.unwrap_or("")
            Modified => tr("Modified") + "  " + path
          }
        }
        DiffFile::{ path, title, sections, added, deleted, }
      })
    }
  }
}

///|
priv struct DiffRows {
  ui : Ui
  state : DiffState
  map : LineMap
  left : CodeRows
  right : CodeRows?
  columns : Int32
  cache : CutCache
  tr : (String) -> String
  highlight : ((DiffLine) -> Array[@engine.TextRun])?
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
  line : DiffLine,
  other : String?,
  tint : Int32,
  p : Palette,
  highlight : ((DiffLine) -> Array[@engine.TextRun])?,
) -> Array[@engine.TextRun] {
  let text = line.text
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
    Some(f) => f(line)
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
        let color = readable(
          color.unwrap_or(p.text_primary),
          code_bg(p, tint, hit),
        )
        result.push(@engine.TextRun::new(start, end, color~, background~))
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
  let tr = self.tr
  fn add(data : CodeRows, minus : Bool, start : Int32, count : Int32) -> Unit {
    let source = if minus { old } else { new }
    let target = if minus { new } else { old }
    let offset = if minus { a } else { b }
    let peer = mate.unwrap_or(if minus { b } else { a })
    if offset < 0 {
      return
    }
    let tint = if !changed { 0 } else if minus { -1 } else { 1 }
    // A change in the old side must not renumber the new side.
    let prefix = if minus { s.base } else { s.base + (1UL << 32) }
    // Context stays on the same source key when the two panes merge.
    let key = if !changed && right is None {
      s.base + (a + start).to_uint64()
    } else {
      prefix + (offset + start).to_uint64()
    }
    let read = (d : Int32) => {
      let i = start + d
      let text = source[offset + i]
      let other = if changed && peer >= 0 {
        Some(target[peer + i])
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
        label: tr(name) + " \{number}",
        tint,
        runs: p => {
          if highlight is None && (other is None || text.length() > 513) {
            return []
          }
          let line : DiffLine = {
            text: diff_text(text),
            path: if minus {
              s.old_path
            } else {
              s.new_path
            },
            side: if minus {
              Before
            } else {
              After
            },
            number,
          }
          diff_runs(line, other.map(diff_text), tint, p, highlight)
        },
      }
    }
    if self.columns == 0 {
      data.add(key, count, read)
    } else {
      let parts = self.cache.cuts(key, source[offset + start], self.columns)
      data.add(key, parts.length() - 1, read, cuts=parts)
    }
  }
  fn emit(start : Int32, count : Int32) -> Unit {
    let row = left.height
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
    self.map.add({
      section: s,
      row,
      rows: left.height - row,
      lines: count,
      before: if a < 0 {
        0
      } else {
        s.old_at + a + start + 1
      },
      after: if b < 0 {
        0
      } else {
        s.new_at + b + start + 1
      },
    })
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
  control : CodeControl,
  band~ : Bool = false,
) -> Unit {
  self.left.control(control)
  if self.right is Some(r) {
    if band {
      let ui = self.ui
      r.control({
        ..control,
        build: (sc, row, get) => {
          row.bind_paint(() => {
            Some({
              ..@engine.PaintStyle::default(),
              bg: ui.palette.get().bg_hover,
            })
          })
          ui.driver.set_ax_hidden(row, true) |> ignore
          ui.driver.on_action(row, () => (get().press)(false)) |> ignore
          ignore(sc)
        },
      })
    } else {
      r.height += 1
    }
  }
}

///|
fn Ui::diff_disclosure(
  self : Ui,
  sc : @signal.Scope,
  row : @signal.NodeHandle,
  get : () -> CodeControl,
) -> Unit {
  let header = self.disclosure_header(
    sc,
    row,
    self.next_key(),
    () => get().title,
    () => get().open,
    _ => (get().press)(false),
    always,
    embedded=true,
  )
  header.bind_style_deltas(() => {
    self.palette.get().control_style(Ghost).deltas(-2.0)
  })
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
  let tr = self.tr
  self.control(
    {
      key: "gap:\{i}",
      title: "\{hidden} " + tr("unchanged lines"),
      open: false,
      press: _ => state.expand(i, All),
      build: (sc, row, get) => {
        row.bind_paint(() => {
          Some({
            ..@engine.PaintStyle::default(),
            bg: ui.palette.get().bg_hover,
          })
        })
        for
          tuple in [
            ("↑", Expand::Up, "Expand upward"),
            ("↓", Expand::Down, "Expand downward"),
          ] {
          let (mark, dir, label) = tuple
          let link = ui.link(
            sc,
            row,
            ui.next_key(),
            () => mark,
            () => state.expand(i, dir),
            embedded=true,
          )
          ui.bind_ax_label(sc, link, () => tr(label))
        }
        let rest = ui.surface(sc, row, layout={
          ..@engine.LayoutStyle::default().with_h(Pct(100.0)).with_w(Pt(0.0)),
          flex_grow: 1.0,
        })
        ui.diff_disclosure(sc, rest, get)
      },
    },
    band=true,
  )
  self.chunk(s, a + n - last, b + n - last, last, false)
}

///|
fn DiffRows::section(self : DiffRows, s : Section, context : Int32) -> Unit {
  let ui = self.ui
  if !s.header.is_empty() {
    self.control({
      key: "section:\{s.base}",
      title: s.header,
      open: false,
      press: _ => (),
      build: (sc, row, get) => {
        ui.text(sc, row, () => get().title, size=12.0, color=p => {
          readable(p.text_muted, p.bg_surface)
        })
        |> ignore
      },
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
      self.control({
        key: "action:\{index}",
        title: "",
        open: false,
        press: accept => change(AtHunk(index), accept),
        build: (sc, row, get) => {
          render(sc, row, {
            index,
            accept: () => (get().press)(true),
            revert: () => (get().press)(false),
          })
        },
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
  active~ : () -> Bool,
) -> Unit {
  let a = if horizontal { left.horizontal } else { left.scroll }
  let b = if horizontal { right.horizontal } else { right.scroll }
  let mut last = (0.0, 0.0)
  sc.effect(() => {
    if !active() {
      return
    }
    a.offset() |> ignore
    b.offset() |> ignore
    let l = a.node.scene().scroll_offset_d(a.node.id()).unwrap_or((0.0, 0.0))
    let r = b.node.scene().scroll_offset_d(b.node.id()).unwrap_or((0.0, 0.0))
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
  row_h_pt~ : Double = default_code_row_h_pt,
  layout~ : () -> DiffLayout = () => Split,
  name? : String,
  translate~ : (String) -> String = s => s,
  context_lines~ : Int32 = 3,
  ignore_whitespace~ : Bool = false,
  soft_wrap~ : () -> Bool = () => false,
  highlight? : (DiffLine) -> Array[@engine.TextRun],
  on_change? : (String, String) -> Unit,
  actions? : (@signal.Scope, @signal.NodeHandle, HunkActions) -> Unit,
  open_lines? : (DiffRange) -> Unit,
) -> DiffView {
  let root = self.surface(sc, parent, key~, layout={
    ..@engine.LayoutStyle::default().with_h(Pt(Float::from_double(viewport_h))),
    direction: Row,
    flex_shrink: 0.0,
    gap: 0.0,
  })
  let size = self.driver.watch_layout(root)
  let cache = CutCache::new()
  let split = () => layout() == Split
  let state : DiffState = {
    files: sc.signal([]),
    pick: sc.signal(None),
    map: LineMap::new(),
    collapsed: Map([]),
    gaps: Map([]),
    revision: sc.signal(0),
    changes: [],
    headers: [],
    current: -1,
    change: None,
  }
  sc.on_cleanup(() => state.change = None)
  let mark : Ref[(Int32, DiffSide?) -> LineMark] = Ref((_, _) => {
    selected: false,
    cursor: false,
  })
  sc.on_cleanup(() => mark.val = (_, _) => { selected: false, cursor: false, })
  let left = sc.signal(CodeRows::new())
  let right = sc.signal(CodeRows::new())
  let pane = self.code_pane(
    sc,
    root,
    self.next_key(),
    left,
    viewport_h,
    row_h_pt,
    54.0,
    () => translate(if split() { "Before" } else { "Changes" }),
    translate,
    mark=row => (mark.val)(row, if split() { Some(Before) } else { None }),
  )
  let r = self.code_pane(
    sc,
    root,
    self.next_key(),
    right,
    viewport_h,
    row_h_pt,
    54.0,
    () => translate("After"),
    translate,
    visible=split,
    mark=row => (mark.val)(row, Some(After)),
  )
  let view : DiffView = { left: pane, right: None, state, }
  let keys = self.line_keys(
    sc, root, viewport_h, view, split, translate, open_lines,
  )
  let focused = self.driver.watch_focus(keys)
  mark.val = (row, pane) => view.line_mark(row, pane, focused)
  let h = Float::from_double(viewport_h)
  self.line_strip(sc, pane, view, h, keys, () => {
    if split() {
      Some(Before)
    } else {
      None
    }
  })
  self.line_strip(sc, r, view, h, keys, () => Some(After))
  mirror(sc, pane, r, horizontal=false, active=split)
  mirror(sc, pane, r, horizontal=true, active=split)
  let mut restore : (Int32, Int32)? = None
  let mut desired : Double? = None
  self.driver.on_layout(root, _ => {
    if desired is Some(y) {
      desired = None
      pane.move_to(y)
      if view.right is Some(p) {
        p.move_to(y)
      }
    }
    if restore is Some((row, ordinal)) {
      guard pane.list.row_id(row) is Some(id) else {
        return pane.list.reveal_row(row)
      }
      let nodes = focusable_in(root.scene(), id)
      if nodes.get(ordinal) is Some(node) {
        restore = None
        self.driver.focus_id(node) |> ignore
      }
    }
    false
  })
  |> ignore
  sc.effect(() => {
    let input = source()
    let files = diff_files(
      input,
      name.unwrap_or(translate("Changes")),
      ignore_whitespace,
      tr=translate,
    )
    state.change = match (input, on_change) {
      (Texts(a, b), Some(f)) =>
        Some((what, accept) => {
          guard physical_equal(state.files.peek(), files) &&
            sc.graph().untrack(source) is Texts(now_a, now_b) &&
            now_a == a &&
            now_b == b else {
            return
          }
          let d = files[0].sections[0].model
          let text = match what {
            Everything => {
              state.current = -1
              let result = if accept { b } else { a }
              f(result, result)
              return
            }
            AtHunk(i) => {
              if d.hunks.get(i) is Some(_) {
                state.current = i - 1
              }
              if accept {
                d.accept_hunk(i)
              } else {
                d.revert_hunk(i)
              }
            }
            InLines(old, new) =>
              if accept {
                d.accept_lines(old, new)
              } else {
                d.revert_lines(old, new)
              }
          }
          if text is Some(text) {
            if accept {
              f(text, b)
            } else {
              f(a, text)
            }
          }
        })
      _ => None
    }
    state.gaps.clear()
    cache.lines.clear()
    if state.pick.peek() is Some(p) {
      state.pick.set(p.follow(files))
    }
    state.files.set(files)
  })
  sc.effect(() => {
    let files = state.files.get()
    state.revision.get() |> ignore
    state.headers.clear()
    state.changes.clear()
    let layout = layout()
    let soft_wrap = soft_wrap()
    let columns = if soft_wrap {
      let width = size().w.to_double() /
        (if layout == Split { 2.0 } else { 1.0 })
      ((width - 80.0) / 7.5).to_int().max(8)
    } else {
      0
    }
    let rows : DiffRows = {
      ui: self,
      state,
      map: LineMap::new(),
      left: CodeRows::new(),
      right: if layout == Split {
        Some(CodeRows::new())
      } else {
        None
      },
      columns,
      cache,
      tr: translate,
      highlight,
      actions,
    }
    let mut width = 0
    for i, file in files {
      state.headers.push(rows.left.height)
      let open = !state.collapsed.get_or_default(file.path, false)
      let title = file.title + "   +\{file.added}  −\{file.deleted}"
      let index = i
      rows.control(
        {
          key: "file:" + file.path,
          title,
          open,
          press: _ => state.toggle(index),
          build: (child, row, get) => self.diff_disclosure(child, row, get),
        },
        band=true,
      )
      if open {
        for section in file.sections {
          rows.section(section, context_lines.clamp(min=0, max=1000000))
          if !soft_wrap {
            for text in section.model.old {
              width = width.max(code_columns(text))
            }
            for text in section.model.new {
              width = width.max(code_columns(text))
            }
          }
        }
      }
    }
    rows.left.finish()
    if rows.right is Some(after) {
      after.finish()
    }
    rows.left.width = if soft_wrap { 0 } else { width.min(1000000) * 8 + 80 }
    let old = left.peek()
    let y = pane.y()
    let row = (y / pane.row_h_pt).to_int()
    let position = match old.anchor(row) {
      Some(x) => Some(x)
      None => right.peek().anchor(row)
    }
    if position is Some((line, offset)) {
      let target = match rows.left.locate(line, offset) {
        Some(x) => Some(x)
        None => rows.right.bind(after => after.locate(line, offset))
      }
      if target is Some(t) && t != row {
        desired = Some(y + (t - row).to_double() * pane.row_h_pt)
      }
    } else if old.controls.get(row) is Some(control) {
      for at, c in rows.left.controls {
        if c.key == control.key {
          if at != row {
            desired = Some(y + (at - row).to_double() * pane.row_h_pt)
          }
          break
        }
      }
    }
    let (lo, hi) = pane.list.window()
    for i in lo..<hi {
      guard old.controls.get(i) is Some(control) &&
        pane.list.row_id(i) is Some(id) else {
        continue
      }
      let scene = root.scene()
      if focusable_in(scene, id).search_by(id => id == scene.focused_id())
        is Some(ordinal) {
        if rows.left.controls.get(i).map(c => c.key) != Some(control.key) {
          let mut found = false
          for at, c in rows.left.controls {
            if c.key == control.key {
              restore = Some((at, ordinal))
              found = true
              break
            }
          }
          if !found {
            pane.region.take_focus()
          }
        }
        break
      }
    }
    state.map = rows.map
    left.set(rows.left)
    if rows.right is Some(after) {
      after.width = rows.left.width
      if view.right is None && y > 0.0 && desired is None {
        desired = Some(y)
      }
      view.right = Some(r)
      right.set(after)
    } else {
      view.right = None
      right.set(CodeRows::new())
    }
  })
  view
}

///|
fn focusable_in(
  scene : @engine.Scene,
  root : @engine.StableId,
) -> Array[@engine.StableId] {
  let out = []
  fn visit(node : @engine.StableId) -> Unit {
    if (scene.control_flags_of(node) & @engine.ctrl_focusable) != 0U {
      out.push(node)
    }
    for child in scene.children_ids(node) {
      visit(child)
    }
  }
  visit(root)
  out
}
