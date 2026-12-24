///|
/// The accessor stays valid through branch teardown, including callbacks
/// between a signal write and the flush that removes the branch.
fn[T] Ui::show_value(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  read : () -> T?,
  build : (@signal.Scope, @signal.NodeHandle, () -> T) -> Unit,
) -> Unit {
  @signal.show_in(sc, parent, () => read() is Some(_), child => {
    let box = self.new_box(child, 0UL)
    let mut last = read().unwrap()
    build(child, box, () => {
      if read() is Some(value) {
        last = value
      }
      last
    })
    box
  })
}

///|
/// A reload keeps the ready subtree, including when the refresh fails.
/// The failed builder handles reported errors. Builders do not raise.
pub fn[T, E] Ui::async_view(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  value : @signal.AsyncValue[T, E],
  ready : (@signal.Scope, @signal.NodeHandle, () -> T) -> Unit,
  message~ : (E) -> String,
  loading? : (@signal.Scope, @signal.NodeHandle) -> Unit,
  failed? : (@signal.Scope, @signal.NodeHandle, () -> E) -> Unit,
  motion? : @signal.WorkbenchExt,
) -> @signal.NodeHandle {
  let panel = self.add_box(sc, parent, key, layout={
    ..@engine.LayoutStyle::default(),
    direction: Column,
    flex_shrink: 0.0,
  })
  let status = self.add_box(
    sc,
    panel,
    0UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(0)).with_h(Pt(0)),
  )
  self.driver.set_ax_role(status, Some(Status)) |> ignore
  let mut said : () -> String = () => ""
  let announcement = sc.memo(() => {
    said = match value.get() {
      Idle => () => ""
      Loading(None, _) => () => self.word(Loading, "Loading")
      // The value stays on show. An app that polls must not repeat itself.
      Loading(Some(_), _) => said
      Ready(_) => () => self.word(Loaded, "Loaded")
      Failed(error, _) =>
        () => {
          let reason = message(error)
          self.word(Failure(reason), "Load failed: " + reason)
        }
    }
    said()
  })
  self.bind_ax_label(sc, status, () => announcement.get())
  @signal.show_in(sc, panel, () => value.get() is Loading(None, _), child => {
    let box = self.new_box(child, 0UL)
    if loading is Some(build) {
      build(child, box)
    } else {
      self.spinner(child, box, motion?) |> ignore
    }
    box
  })
  self.show_value(
    sc,
    panel,
    () => {
      match value.get() {
        Ready(data) => Some(data)
        Failed(_, last) | Loading(last, _) => last
        Idle => None
      }
    },
    ready,
  )
  self.show_value(
    sc,
    panel,
    () => {
      match value.get() {
        Failed(error, _) => Some(error)
        _ => None
      }
    },
    (child, box, error) => {
      if failed is Some(build) {
        build(child, box, error)
      } else {
        self.callout(
          child,
          box,
          () => self.word(LoadFailed, "Load failed"),
          text=() => message(error()),
          tone=Danger,
          build=body => {
            self.button(
              child,
              self.row(child, body),
              part_key(key, 0x52545259UL),
              () => self.word(Retry, "Retry"),
              () => value.refetch(),
            )
            |> ignore
          },
        )
        |> ignore
      }
    },
  )
  panel
}
