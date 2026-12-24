///|
fn track_position(op : @engine.EditOp, at : Int32, right : Bool) -> Int32 {
  let lo = op.start_u16
  let end = lo + op.removed.length()
  if at < lo || (at == lo && !right) {
    at
  } else if at >= end {
    at + op.inserted.length() - op.removed.length()
  } else if right {
    lo + op.inserted.length()
  } else {
    lo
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
  let mut marks = self.diagnostics()
  let mut source = req.source
  self.diagnostics.set(
    Tracked(() => {
      let next = self.editor.source.get()
      if source != next &&
        @engine.EditOp::from_diff(Replace, source, (0, 0), next, (0, 0))
        is Some(op) {
        marks = marks.filter_map(d => {
          let start = track_position(op, d.start, true)
          let end = track_position(op, d.end, false)
          if start < end {
            Some({ ..d, start, end, })
          } else {
            None
          }
        })
        source = next
      }
      marks
    }),
  )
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
  let timer = self.driver.timer(sc, () => if target is Some(at) { request(at) })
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
    self.menu(sc, model, read, a.on_action, anchor_key=outer.key())
    t.actions = () => {
      items.set(actions(ed.doc.state().focus))
      model.set(
        menu_update(MenuModel::closed(), Open(part_key(key, 0x414354UL)), read).0,
      )
    }
  }
}
