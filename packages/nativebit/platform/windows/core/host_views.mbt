///|
extern "C" fn nb_views_enable(window : Int64) -> Int32 = "nb_views_enable"

///|
extern "C" fn nb_views_begin(
  window : Int64,
  frame : UInt32,
  metrics : UInt32,
  scale : Float,
) = "nb_views_begin"

///|
#borrow(values)
extern "C" fn nb_views_place(
  window : Int64,
  instance : UInt64,
  packed : UInt64,
  command : UInt32,
  inert : Int32,
  values : FixedArray[Float],
  len : Int32,
) -> Int32 = "nb_views_place"

///|
#borrow(name)
extern "C" fn nb_views_create(
  window : Int64,
  instance : UInt64,
  packed : UInt64,
  name : Bytes,
  len : Int32,
  style : UInt32,
) -> Int32 = "nb_views_create"

///|
#borrow(key)
extern "C" fn nb_views_reserve(
  window : Int64,
  key : Bytes,
  len : Int32,
) -> Int32 = "nb_views_reserve"

///|
extern "C" fn nb_views_disable(window : Int64) = "nb_views_disable"

///|
extern "C" fn nb_views_failed(window : Int64) -> UInt64 = "nb_views_failed"

///|
#borrow(xy)
extern "C" fn nb_views_press(window : Int64, xy : FixedArray[Float]) -> Int32 = "nb_views_press"

///|
extern "C" fn nb_views_focused(window : Int64) -> UInt64 = "nb_views_focused"

///|
extern "C" fn nb_views_action(
  window : Int64,
  instance : UInt64,
  action : Int32,
) = "nb_views_action"

///|
priv struct ViewBindings {
  session : UInt64
  views : @signal.HostViews
  pages : Map[UInt64, (Bool) -> Unit]
  ids : Map[UInt64, @signal.HostViewId]
  stage : () -> Bool
  close : () -> Unit
}

///|
fn view_region(
  out : Array[Float],
  rect : @nb.Rect,
  rounds : ReadOnlyArray[(@nb.Rect, @nb.Corners)],
) -> Unit {
  out.append([rect.x, rect.y, rect.w, rect.h, Float::from_int(rounds.length())])
  for shape in rounds {
    let (r, c) = shape
    out.append([r.x, r.y, r.w, r.h, c.tl, c.tr, c.br, c.bl])
  }
}

///|
fn NativeWindow::stage_views(
  self : NativeWindow,
  views : @signal.HostViews,
) -> Bool {
  guard views.staged() is Some(frame) else {
    nb_views_begin(self.handle, 0U, 0U, 0)
    return true
  }
  nb_views_begin(self.handle, frame.frame_id, frame.metrics_gen, frame.scale)
  for row in frame.placements {
    let b = row.box
    let r = b.bounds
    let c = b.scissor
    let values = [r.x, r.y, r.w, r.h, c.x, c.y, c.w, c.h, b.opacity, b.zoom]
    view_region(values, c, b.rounds)
    for cut in b.subtract {
      view_region(values, cut.scissor, cut.rounds)
    }
    let buf = FixedArray::makei(values.length(), i => values[i])
    let stop = nb_views_place(
      self.handle,
      row.id.instance,
      row.id.ax_id(),
      b.command.reinterpret_as_uint(),
      if b.inert {
        1
      } else {
        0
      },
      buf,
      buf.length(),
    )
    guard stop != 0 else { return false }
    if stop != 3 {
      views.tab_stop(row.id, stop == 2)
    }
  }
  true
}

///|
/// Call once in on_window before showing the window or installing another extension.
/// Reserved Ctrl keys go to the scene even while a native control owns focus.
pub fn NativeWindow::install_host_views(
  self : NativeWindow,
  app : AppContext,
  driver : @signal.SceneDriver,
  session~ : UInt64,
  commands~ : Array[String] = [],
) -> @signal.HostViews? {
  guard self.handle != 0L &&
    self.views is None &&
    driver.frame_ext_hook() is None &&
    nb_views_enable(self.handle) != 0 else {
    return None
  }
  for command in commands {
    let key = @utf8.encode(command)
    if nb_views_reserve(self.handle, key, key.length()) == 0 {
      nb_views_disable(self.handle)
      return None
    }
  }
  let ext = @signal.WorkbenchExt::new(
    driver,
    host_caps=app.caps(),
    metrics_gen=() => self.metrics_gen(),
    icon_port=WinIconPort::for_window(app, self),
  )
  guard ext.install_host_views(session~, window=self.id.to_uint64())
    is Some(views) else {
    nb_views_disable(self.handle)
    return None
  }
  let ids : Map[UInt64, @signal.HostViewId] = Map([])
  let pages : Map[UInt64, (Bool) -> Unit] = Map([])
  let windows = match app.view_focus {
    Some(m) => m
    None => {
      let m = Map([])
      app.view_focus = Some(m)
      m
    }
  }
  let xy : FixedArray[Float] = [0, 0]
  windows[self.id] = () => {
    guard self.handle != 0L else { return }
    while self.handle != 0L {
      let failed = nb_views_failed(self.handle)
      if failed == 0UL {
        break
      }
      if ids.get(failed) is Some(id) {
        views.report(id, Failed(Unavailable("Win32 control lost"))) |> ignore
      }
    }
    guard self.handle != 0L else { return }
    if !pages.is_empty() {
      for pump in pages.values().to_array() {
        pump(false)
      }
    }
    guard self.handle != 0L else { return }
    let instance = nb_views_focused(self.handle)
    while self.handle != 0L && nb_views_press(self.handle, xy) != 0 {
      views.observe_press(xy[0], xy[1])
    }
    let mut target = 0UL
    if views.accepted() is Some(frame) {
      for row in frame.placements {
        if row.id.instance == instance &&
          driver.scene().focused_id() != row.id.node {
          views.native_focus(row.id) |> ignore
        }
      }
      for row in frame.placements {
        if !row.box.inert && driver.scene().focused_id() == row.id.node {
          target = row.id.instance
        }
      }
    }
    if self.handle != 0L {
      nb_views_action(self.handle, target, 7)
    }
  }
  self.views = Some({
    session,
    ids,
    stage: () => self.stage_views(views),
    views,
    pages,
    close: () => {
      windows.remove(self.id)
      for pump in pages.values().to_array() {
        pump(true)
      }
      pages.clear()
    },
  })
  Some(views)
}

///|
/// Pass a registered Win32 window class. Its layered child stays on the
/// window thread. Use the same scope as the host leaf.
pub fn NativeWindow::view_factory(
  self : NativeWindow,
  sc : @signal.Scope,
  class_name : String,
  style~ : UInt32 = 0U,
) -> @signal.HostViewFactory {
  let name = @utf8.encode(class_name)
  let command = (id : @signal.HostViewId, action : Int32) => {
    if self.views is Some(v) &&
      v.session == id.session &&
      id.window == self.id.to_uint64() {
      nb_views_action(self.handle, id.instance, action)
    }
  }
  {
    create: id => {
      guard self.views is Some(v) &&
        v.session == id.session &&
        id.window == self.id.to_uint64() else {
        return Failed(Unsupported)
      }
      let status = nb_views_create(
        self.handle,
        id.instance,
        id.ax_id(),
        name,
        name.length(),
        style,
      )
      guard status >= 0 else {
        return Failed(
          Unavailable(
            match status {
              -2 => "CreateWindowExW failed"
              -3 => "Could not cloak layered window"
              _ => "Invalid Win32 class"
            },
          ),
        )
      }
      v.ids[id.instance] = id
      sc.on_cleanup(() => {
        v.ids.remove(id.instance)
        command(id, 1)
      })
      Ready(status != 0)
    },
    destroy: id => command(id, 0),
    suspend: (id, sleep) => command(id, if sleep { 2 } else { 3 }),
    enter: (id, dir) => {
      command(
        id,
        match dir {
          Some(Forward) => 4
          Some(Backward) => 5
          None => 7
        },
      )
    },
    give_up: id => command(id, 6),
  }
}
