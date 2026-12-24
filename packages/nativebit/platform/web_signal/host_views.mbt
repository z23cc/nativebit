///|
fn view_create(
  name : String,
  session : UInt64,
  window : UInt64,
  instance : UInt64,
  packed : UInt64,
) -> Int32 = "host" "view_create"

///|
fn view_action(
  session : UInt64,
  window : UInt64,
  instance : UInt64,
  action : Int32,
) = "host" "view_action"

///|
fn view_begin(frame : UInt32, scale : Float) = "host" "view_begin"

///|
fn view_place(
  session : UInt64,
  window : UInt64,
  instance : UInt64,
  command : Int32,
  inert : Int32,
  x : Float,
  y : Float,
  w : Float,
  h : Float,
  opacity : Float,
  zoom : Float,
) -> Int32 = "host" "view_place"

///|
fn view_clip(x : Float, y : Float, w : Float, h : Float) = "host" "view_clip"

///|
fn view_round(
  x : Float,
  y : Float,
  w : Float,
  h : Float,
  tl : Float,
  tr : Float,
  br : Float,
  bl : Float,
) = "host" "view_round"

///|
/// Resolve a registered element factory in this page. Use the leaf's own scope.
pub fn web_view_factory(
  sc : @signal.Scope,
  name : String,
) -> @signal.HostViewFactory {
  let send = (id : @signal.HostViewId, action) => {
    view_action(id.session, id.window, id.instance, action)
  }
  {
    create: id => {
      let status = view_create(
        name,
        id.session,
        id.window,
        id.instance,
        id.ax_id(),
      )
      guard status >= 0 else { return Failed(Unsupported) }
      sc.on_cleanup(() => send(id, 1))
      Ready(status != 0)
    },
    destroy: id => send(id, 0),
    suspend: (id, sleep) => send(id, if sleep { 2 } else { 3 }),
    enter: (id, dir) => {
      send(
        id,
        match dir {
          Some(Forward) => 4
          Some(Backward) => 5
          None => 7
        },
      )
    },
    give_up: id => send(id, 6),
  }
}

///|
fn stage_region(
  r : @nb.Rect,
  rounds : ReadOnlyArray[(@nb.Rect, @nb.Corners)],
) -> Unit {
  view_clip(r.x, r.y, r.w, r.h)
  for shape in rounds {
    let (b, c) = shape
    view_round(b.x, b.y, b.w, b.h, c.tl, c.tr, c.br, c.bl)
  }
}

///|
/// Custom frame loops call this immediately before submit, including on retry.
pub fn stage_host_views(views : @signal.HostViews) -> Unit {
  guard views.staged() is Some(frame) else {
    view_begin(0U, 0)
    return
  }
  view_begin(frame.frame_id, frame.scale)
  for row in frame.placements {
    let b = row.box
    let r = b.bounds
    let id = row.id
    let enabled = view_place(
      id.session,
      id.window,
      id.instance,
      b.command,
      b.inert.to_int(),
      r.x,
      r.y,
      r.w,
      r.h,
      b.opacity,
      b.zoom,
    )
    views.tab_stop(id, enabled != 0)
    stage_region(b.scissor, b.rounds)
    for cut in b.subtract {
      stage_region(cut.scissor, cut.rounds)
    }
  }
}

///|
/// Stage the active session's frozen table with every submission.
pub fn[A] SignalWebExtEntry::bind_host_views(
  self : SignalWebExtEntry[A],
  views : (A) -> @signal.HostViews,
) -> Unit {
  self.stage_views = Some(app => stage_host_views(views(app)))
}
