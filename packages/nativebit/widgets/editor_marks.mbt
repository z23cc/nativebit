///|
// Editor batches use original coordinates, so walk backwards, or forwards
// for undo. Only app writes need a diff. Prefer the leftmost whole line.
fn EditorAssist::sync(
  self : EditorAssist,
  edits~ : Array[@engine.EditOp] = [],
  next~ : String = self.editor.source.get(),
  undo~ : Bool = false,
) -> Unit {
  let old = self.source
  guard old != next else { return }
  self.source = next
  if edits.is_empty() &&
    @engine.EditOp::from_diff(Replace, old, (0, 0), next, (0, 0)) is Some(op) {
    let mut start = op.start_u16
    for i = start
        i > 0 &&
       old[i + op.removed.length() - 1] == next[i + op.inserted.length() - 1]
        i = i - 1 {
      if i == 1 || old[i - 2] == 10 {
        start = i - 1
      }
    }
    edits.push({ ..op, start_u16: start, })
  }
  for i in 0..<edits.length() {
    let op = edits[if undo { i } else { edits.length() - 1 - i }]
    let lo = op.start_u16
    let hi = lo + (if undo { op.inserted } else { op.removed }).length()
    let end = lo + (if undo { op.removed } else { op.inserted }).length()
    if self.snippet is Some(s) && (undo || !s.shift(lo, hi, end)) {
      self.snippet = None
    }
    let left = (x : Int32) => if x < lo { x } else { end + (x - hi).max(0) }
    let right = (x : Int32) => {
      if x <= lo {
        x
      } else if x < hi {
        lo
      } else {
        x + end - hi
      }
    }
    self.folds = self.folds.filter_map(pair => {
      let (a, b) = pair
      guard left(a) < right(b) else { return None }
      Some((left(a), right(b)))
    })
    self.marks = self.marks.filter_map(d => {
      let start = left(d.start)
      let end = right(d.end)
      guard start < end else { return None }
      Some({ ..d, start, end, })
    })
    for b in self.blocks.peek() {
      if b.start >= 0 {
        let last = hi == old.length() && lo < b.start
        b.start = if lo <= b.start && (hi > b.at || last) {
          -1
        } else {
          left(b.start)
        }
        b.at = right(b.at)
      }
    }
  }
  for b in self.blocks.peek() {
    if b.start >= 0 {
      let (start, end) = @engine.paragraph_range_at(next, b.start)
      b.start = start
      b.at = if end > start && next[end - 1] == 10 { end - 1 } else { end }
    }
  }
}

///|
/// Persistent diagnostics track committed edits. Deleting the marked text
/// removes its mark. Provider snapshots still expire on the first edit.
pub fn EditorAssist::set_marks(
  self : EditorAssist,
  items : Array[EditorDiagnostic],
) -> Bool {
  guard self.request_diagnostics() is Some(req) &&
    self.publish_diagnostics(req, items) else {
    return false
  }
  self.sync()
  self.marks = self.diagnostics()
  self.diagnostics.set(Tracked)
  true
}

///|
fn Ui::editor_marks(
  self : Ui,
  sc : @signal.Scope,
  key : UInt64,
  t : EditorTools,
  outer : @signal.NodeHandle,
  field : @signal.NodeHandle,
) -> Unit {
  let a = t.assist
  let ed = a.editor
  let info : @signal.Signal[EditorDiagnostic?] = sc.signal(None)
  let detail : @signal.Signal[((@signal.Scope, @signal.NodeHandle) -> Unit)?] = sc.signal(
    None,
  )
  let mut stamp = 0
  let mut target = None
  let version = sc.signal(-1)
  fn clear() -> Unit {
    stamp += 1
    target = None
    info.set(None)
    detail.set(None)
  }
  fn request(at : Int32) -> Unit {
    guard !ed.is_composing() else { return }
    let ticket = stamp
    let rev = a.revision.get()
    version.set(rev)
    let issues = a.issues()
    info.set(
      issues.search_by(d => d.start <= at && at < d.end).map(i => issues[i]),
    )
    if a.hover is Some(ask) {
      ask(at, (lo, hi, build) => {
        if !sc.is_disposed() &&
          ticket == stamp &&
          rev == a.revision.get() &&
          lo <= at &&
          at < hi &&
          ed.text().get_view(start=lo, end=hi) is Some(_) {
          detail.set(Some(build))
        }
      })
    }
  }
  let scroll = self.driver.watch_scroll(outer)
  let mut last = scroll.offset()
  sc.effect(() => {
    let now = scroll.offset()
    if last != now {
      last = now
      a.scroll.update(n => n + 1)
    }
  })
  let timer = self.driver.timer(sc, () => {
    if target is Some(at) && version.peek() == a.revision.peek() {
      request(at)
    }
  })
  sc.effect(() => {
    if a.revision.get() != version.peek() {
      timer.stop()
      clear()
    }
  })
  t.inspect = () => {
    clear()
    request(ed.selection_range().0)
  }
  self.driver.bind_code_decorations(
    field,
    () => t.decorations(self.palette.get()),
    definition?=a.definition,
    on_hover=offset => {
      if offset != target || offset is None {
        clear()
        timer.stop()
        target = offset
        if offset is Some(_) {
          version.set(a.revision.peek())
          timer.start(400)
        }
      }
    },
  )
  |> ignore
  self.popover(
    sc,
    part_key(key, 0x454440UL),
    outer,
    () => {
      version.get() == a.revision.get() &&
      (info.get() is Some(_) || detail.get() is Some(_))
    },
    (child, box) => {
      self.bind_ax_label(child, box, () => {
        self.word(CodeInformation, "Code information")
      })
      if info.get() is Some(d) {
        self.text(
          child,
          box,
          () => d.message,
          size=13,
          color=p => p.text_primary,
          wrap=true,
        )
        |> ignore
      }
      @signal.show_in(child, box, () => detail.get() is Some(_), sub => {
        let content = self.new_box(sub, 0UL)
        if detail.get() is Some(build) {
          build(sub, content)
        }
        content
      })
    },
    _ => clear(),
    autofocus=false,
    restore_focus=false,
  )
  |> ignore
  if a.actions is Some(actions) {
    let model = sc.signal(MenuModel::closed())
    let items = sc.signal([])
    let read = (_ : UInt64) => items.get()
    let mut revision = -1
    sc.effect(() => {
      if a.revision.get() != revision {
        model.set(MenuModel::closed())
      }
    })
    self.menu(
      sc,
      model,
      read,
      id => if a.revision.peek() == revision { (a.on_action)(id) },
      anchor_key=outer.key(),
    )
    t.actions = () => {
      revision = a.revision.peek()
      items.set(actions(ed.doc.state().focus))
      model.set(
        menu_update(MenuModel::closed(), Open(part_key(key, 0x414354UL)), read).0,
      )
    }
  }
}
