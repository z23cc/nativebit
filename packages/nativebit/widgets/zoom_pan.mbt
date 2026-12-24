///|
/// What the user or the app chose. `at` is the point of the content, in its own points, that lies in
/// the middle of the viewport, `None` for the content's own middle. A fit needs neither.
#derive(Eq)
priv struct ZoomPanState {
  fitted : Bool
  scale : Double
  at : (Double, Double)?
}

///|
/// The rectangle of the content that can be shown, in the content's own points.
#derive(Eq)
priv struct ZoomExtent {
  x : Double
  y : Double
  w : Double
  h : Double
}

///|
fn ZoomExtent::middle(self : ZoomExtent) -> (Double, Double) {
  (self.x + self.w * 0.5, self.y + self.h * 0.5)
}

///|
/// The scale and position of a `Ui::zoom_pan`. The caller makes it, so that buttons, menus and
/// status texts around the viewport can use it, and may keep it while the widget comes and goes.
///
/// It starts fitted: all of the content in view, never above 100 %. That holds through every resize
/// until something zooms or pans.
///
/// It drives one viewport at a time, the first mounted with it. Another one mounted meanwhile has a
/// state of its own with the same bounds, out of reach of this handle, until the first one goes.
struct ZoomPan {
  state : @signal.Signal[ZoomPanState]
  view : @signal.Signal[(Double, Double)]
  content : @signal.Signal[ZoomExtent]
  min : Double
  max : Double
  loose : Bool
  /// Reads the extent of the viewport it drives, for a command that comes before the effect that
  /// takes the extent over.
  mut extent : (() -> @nb.Rect)?
  /// The mount that has it, 0 for none.
  owner : @signal.Signal[Int32]
  mut mounts : Int32
}

///|
/// How far one press of a key or button zooms.
let zoom_step : Double = 1.25

///|
/// A handle in `sc`. `min` and `max` bound the scale; content too large to fit at `min` can still
/// be shrunk until it does. A fit is held to `max` too. `fitted` false starts at 100 %, or the bound
/// nearest to it, with the middle of the content in view. A bound that is no number counts as left
/// out.
///
/// With `loose` an edge of the content can be moved as far as the middle of the viewport, so that
/// any point can be brought there. Without, larger content never leaves an edge of the viewport and
/// smaller content is centred.
pub fn ZoomPan::new(
  sc : @signal.Scope,
  min~ : Double = 0.1,
  max~ : Double = 8.0,
  fitted~ : Bool = true,
  loose~ : Bool = false,
) -> ZoomPan {
  let min = (if min.is_nan() { 0.1 } else { min }).clamp(min=0.01, max=100.0)
  let max = (if max.is_nan() { 8.0 } else { max }).clamp(min~, max=100.0)
  {
    state: sc.signal({ fitted, scale: 1.0.clamp(min~, max~), at: None, }),
    view: sc.signal((0.0, 0.0)),
    content: sc.signal({ x: 0.0, y: 0.0, w: 0.0, h: 0.0, }),
    min,
    max,
    loose,
    extent: None,
    owner: sc.signal(0),
    mounts: 0,
  }
}

///|
/// The scale that shows all of `content` in `view`, never above 1 or the largest one allowed.
fn ZoomPan::fit_scale(
  self : ZoomPan,
  view : (Double, Double),
  content : ZoomExtent,
) -> Double {
  let most = self.max.min(1.0)
  guard view.0 > 0.0 && view.1 > 0.0 && content.w > 0.0 && content.h > 0.0 else {
    return most
  }
  (view.0 / content.w)
  .min(view.1 / content.h)
  .min(most)
  .max(@engine.min_node_scale)
}

///|
/// Where content `size` long begins in a viewport `view` long when it would begin at `at`: centred
/// when it is the shorter one, and otherwise never away from an edge.
fn zoom_place(at : Double, size : Double, view : Double) -> Double {
  if size <= view {
    (view - size) * 0.5
  } else {
    at.clamp(min=view - size, max=0.0)
  }
}

///|
/// Where the content's zero is in a viewport `view` long when it would be at `at`. The content goes
/// from `start` for `size` of its points, at scale `k`.
fn ZoomPan::hold(
  self : ZoomPan,
  at : Double,
  start : Double,
  size : Double,
  k : Double,
  view : Double,
) -> Double {
  if self.loose {
    at.clamp(min=view * 0.5 - (start + size) * k, max=view * 0.5 - start * k)
  } else {
    zoom_place(at + start * k, size * k, view) - start * k
  }
}

///|
/// Tracked reads, or plain ones for a handler.
fn ZoomPan::read(
  self : ZoomPan,
  tracked : Bool,
) -> (ZoomPanState, (Double, Double), ZoomExtent) {
  if tracked {
    (self.state.get(), self.view.get(), self.content.get())
  } else {
    (self.state.peek(), self.view.peek(), self.content.peek())
  }
}

///|
/// The scale and the content's top left corner in the viewport.
fn ZoomPan::shown(self : ZoomPan, tracked : Bool) -> (Double, Double, Double) {
  let (s, view, content) = self.read(tracked)
  // A resize can raise the bound above a scale chosen before it.
  let k = if s.fitted {
    self.fit_scale(view, content)
  } else {
    s.scale.max(self.min.min(self.fit_scale(view, content)))
  }
  let middle = content.middle()
  let (x, y) = if s.fitted { middle } else { s.at.unwrap_or(middle) }
  (
    k,
    self.hold(view.0 * 0.5 - x * k, content.x, content.w, k, view.0),
    self.hold(view.1 * 0.5 - y * k, content.y, content.h, k, view.1),
  )
}

///|
/// The scale shown now, 1 for 100 %; a tracked read, like the readers below.
pub fn ZoomPan::scale(self : ZoomPan) -> Double {
  self.shown(true).0
}

///|
/// Where the content's zero is, its top left corner unless it has an `extent`, in points from the
/// viewport's corner.
pub fn ZoomPan::offset(self : ZoomPan) -> (Double, Double) {
  let (_, x, y) = self.shown(true)
  (x, y)
}

///|
/// The part of the content that is in view, in the content's own points.
pub fn ZoomPan::visible_rect(self : ZoomPan) -> @nb.Rect {
  let (k, x, y) = self.shown(true)
  let (_, view, content) = self.read(true)
  let from = (at : Double, start : Double) => (-at / k).max(start)
  let long = (at : Double, view : Double, start : Double, size : Double) => {
    ((view - at) / k).min(start + size) - from(at, start)
  }
  @nb.Rect::new(
    Float::from_double(from(x, content.x)),
    Float::from_double(from(y, content.y)),
    Float::from_double(long(x, view.0, content.x, content.w).max(0.0)),
    Float::from_double(long(y, view.1, content.y, content.h).max(0.0)),
  )
}

///|
/// Whether it follows the viewport's size to show all of the content.
pub fn ZoomPan::is_fitted(self : ZoomPan) -> Bool {
  self.state.get().fitted
}

///|
/// The scale and whether it can go further down and up.
fn ZoomPan::room(self : ZoomPan) -> (Double, Bool, Bool) {
  let k = self.scale()
  (k, k > self.lowest(true), k < self.max)
}

///|
/// Whether the content can be moved: some of it is out of sight, or its edges are loose.
fn ZoomPan::overflows(self : ZoomPan) -> Bool {
  let (_, view, content) = self.read(false)
  let (k, _, _) = self.shown(false)
  self.loose || content.w * k > view.0 + 0.5 || content.h * k > view.1 + 0.5
}

///|
fn ZoomPan::lowest(self : ZoomPan, tracked : Bool) -> Double {
  let (_, view, content) = self.read(tracked)
  self.min.min(self.fit_scale(view, content))
}

///|
/// Puts the content at `scale` with its corner at `(x, y)` or as near as it may be. Whether what is
/// shown changed.
fn ZoomPan::place(
  self : ZoomPan,
  scale : Double,
  x : Double,
  y : Double,
) -> Bool {
  let before = self.shown(false)
  let (_, view, content) = self.read(false)
  let x = self.hold(x, content.x, content.w, scale, view.0)
  let y = self.hold(y, content.y, content.h, scale, view.1)
  let next : ZoomPanState = {
    fitted: false,
    scale,
    at: Some(((view.0 * 0.5 - x) / scale, (view.1 * 0.5 - y) / scale)),
  }
  self.state.set_if_changed(next) |> ignore
  let after = self.shown(false)
  let differ = (a : Double, b : Double) => (a - b).abs() > 1.0e-6
  differ(before.0, after.0) ||
  differ(before.1, after.1) ||
  differ(before.2, after.2)
}

///|
/// The viewport is `w` by `h` now. The scale shown until now and what was in the middle stay, also
/// where an edge or a bound had moved them away from what was chosen.
fn ZoomPan::resize(self : ZoomPan, w : Double, h : Double) -> Unit {
  guard self.view.peek() != (w, h) else { return }
  let (s, view, _) = self.read(false)
  if !s.fitted && view.0 > 0.0 && view.1 > 0.0 {
    let (scale, x, y) = self.shown(false)
    let at = s.at.map(_ => {
      ((view.0 * 0.5 - x) / scale, (view.1 * 0.5 - y) / scale)
    })
    self.state.set({ fitted: false, scale, at, })
  }
  self.view.set((w, h))
}

///|
/// The content is `next` now. An extent keeps what is shown, the scale and place an edge or a bound
/// left it at included, so growing back moves nothing. A fit ends with that. The first extent that is
/// not empty is fitted or centred.
fn ZoomPan::set_content(self : ZoomPan, next : @nb.Rect, keeps~ : Bool) -> Unit {
  let r = next.sanitize()
  let next : ZoomExtent = {
    x: r.x.to_double(),
    y: r.y.to_double(),
    w: r.w.to_double().max(0.0),
    h: r.h.to_double().max(0.0),
  }
  let (_, view, before) = self.read(false)
  guard before != next else { return }
  let held = before.w > 0.0 && before.h > 0.0 && view.0 > 0.0 && view.1 > 0.0
  if keeps && held {
    let (scale, x, y) = self.shown(false)
    let at = ((view.0 * 0.5 - x) / scale, (view.1 * 0.5 - y) / scale)
    self.state.set({ fitted: false, scale, at: Some(at), })
  }
  self.content.set(next)
}

///|
/// Takes over an extent changed just now, in the same handler as the command that calls this.
fn ZoomPan::catch_up(self : ZoomPan) -> Unit {
  if self.extent is Some(extent) {
    self.set_content(extent(), keeps=true)
  }
}

///|
/// Zooms to `scale`, held within the bounds. The point of the content under `center`, in points
/// from the viewport's corner, stays where it is; without one the middle of the viewport does. A
/// scale or point that is no number changes nothing.
pub fn ZoomPan::zoom_to(
  self : ZoomPan,
  scale : Double,
  center? : (Double, Double),
) -> Unit {
  let known = (v : Double) => !v.is_nan() && !v.is_inf()
  guard !scale.is_nan() &&
    (center is None || (center is Some((a, b)) && known(a) && known(b))) else {
    return
  }
  self.catch_up()
  let (k, x, y) = self.shown(false)
  let to = scale.clamp(min=self.lowest(false), max=self.max)
  let (_, view, _) = self.read(false)
  let (cx, cy) = center.unwrap_or((view.0 * 0.5, view.1 * 0.5))
  let ratio = to / k
  self.place(to, cx - (cx - x) * ratio, cy - (cy - y) * ratio) |> ignore
}

///|
/// Zooms by `factor`, above 1 to come closer (`zoom_to`). This is what a pinch reported by a host
/// calls.
pub fn ZoomPan::zoom_by(
  self : ZoomPan,
  factor : Double,
  center? : (Double, Double),
) -> Unit {
  self.catch_up()
  self.zoom_to(self.shown(false).0 * factor, center?)
}

///|
/// Moves the content by a distance in points of the viewport, as far as it goes. Whether it moved:
/// content that is all in view, or at its edge, does not.
pub fn ZoomPan::pan_by(self : ZoomPan, dx : Double, dy : Double) -> Bool {
  self.catch_up()
  let (k, x, y) = self.shown(false)
  let (_, view, content) = self.read(false)
  if (dx + dy).is_nan() ||
    (
      self.hold(x + dx, content.x, content.w, k, view.0) == x &&
      self.hold(y + dy, content.y, content.h, k, view.1) == y
    ) {
    return false
  }
  self.place(k, x + dx, y + dy)
}

///|
/// Shows all of the content, through later resizes too. Small content is not enlarged.
pub fn ZoomPan::fit(self : ZoomPan) -> Unit {
  self.catch_up()
  self.state.set_if_changed({ ..self.state.peek(), fitted: true, }) |> ignore
}

///|
/// Shows the content at 100 %.
pub fn ZoomPan::actual_size(self : ZoomPan, center? : (Double, Double)) -> Unit {
  self.zoom_to(1.0, center?)
}

///|
/// Brings the middle of the content to the middle of the viewport and keeps the scale.
pub fn ZoomPan::center(self : ZoomPan) -> Unit {
  self.catch_up()
  self.state.set_if_changed({ ..self.state.peek(), at: None, }) |> ignore
}

///|
/// Brings `r`, in the content's own points, into view: it moves the content as little as shows all of
/// it, and zooms out when it is too large for the viewport. Nothing changes when it is in view, or
/// when a number of it is not finite.
pub fn ZoomPan::show(self : ZoomPan, r : @nb.Rect) -> Unit {
  guard r.sanitize() == r && r.w >= 0.0 && r.h >= 0.0 else { return }
  self.catch_up()
  let (_, view, _) = self.read(false)
  guard view.0 > 0.0 && view.1 > 0.0 else { return }
  let (k, x, y) = self.shown(false)
  let w = r.w.to_double()
  let h = r.h.to_double()
  let left = r.x.to_double()
  let top = r.y.to_double()
  if w * k > view.0 || h * k > view.1 {
    let to = (view.0 / w)
      .min(view.1 / h)
      .clamp(min=self.lowest(false), max=self.max)
    self.place(
      to,
      view.0 * 0.5 - (left + w * 0.5) * to,
      view.1 * 0.5 - (top + h * 0.5) * to,
    )
    |> ignore
  } else {
    self.reveal(
      @nb.Rect::new(
        Float::from_double(x + left * k),
        Float::from_double(y + top * k),
        Float::from_double(w * k),
        Float::from_double(h * k),
      ),
      0.0,
    )
    |> ignore
  }
}

///|
/// Fit to 100 % and back, the point under `at` staying put on the way in. A fit that is at 100 %
/// stays one.
fn ZoomPan::toggle(self : ZoomPan, at : (Double, Double)) -> Unit {
  if self.state.peek().fitted {
    if self.shown(false).0 != 1.0.clamp(min=self.lowest(false), max=self.max) {
      self.actual_size(center=at)
    }
  } else {
    self.fit()
  }
}

///|
/// Pans as little as shows `r`, a rectangle in points of the viewport, with up to `room` points
/// around it, or its start when it is too large. Where it is then.
fn ZoomPan::reveal(self : ZoomPan, r : @nb.Rect, room : Double) -> @nb.Rect {
  let (_, view, _) = self.read(false)
  let before = self.shown(false)
  let shift = (at : Float, size : Float, view : Double) => {
    let at = at.to_double()
    let size = size.to_double()
    let pad = ((view - size) * 0.5).clamp(min=0.0, max=room)
    if at < pad || size > view {
      pad - at
    } else if at + size > view - pad {
      view - pad - size - at
    } else {
      0.0
    }
  }
  let dx = shift(r.x, r.w, view.0)
  let dy = shift(r.y, r.h, view.1)
  if dx != 0.0 || dy != 0.0 {
    self.pan_by(dx, dy) |> ignore
  }
  let after = self.shown(false)
  @nb.Rect::new(
    r.x + Float::from_double(after.1 - before.1),
    r.y + Float::from_double(after.2 - before.2),
    r.w,
    r.h,
  )
}

///|
/// What drives a viewport that lives in `sc`, a tracked read: this one, or a stand-in while another
/// viewport has it.
fn ZoomPan::mount(self : ZoomPan, sc : @signal.Scope) -> () -> ZoomPan {
  self.mounts += 1
  let me = self.mounts
  let mut spare : ZoomPan? = None
  sc.effect(() => {
    let owner = self.owner.get()
    if owner == 0 {
      self.owner.set(me)
    } else if owner != me && spare is None {
      let fitted = self.state.peek().fitted
      spare = Some(
        ZoomPan::new(sc, min=self.min, max=self.max, fitted~, loose=self.loose),
      )
    }
  })
  sc.on_cleanup(() => {
    if self.owner.peek() == me {
      self.extent = None
      self.owner.set(0)
    }
  })
  () => {
    match spare {
      Some(other) if self.owner.get() != me => other
      _ => self
    }
  }
}

///|
fn zoom_percent(scale : Double) -> String {
  "\{(scale * 100.0).round().to_int()}%"
}

///|
/// Movement of a pressed pointer that makes the press a drag.
let zoom_drag_pt : Float = 4.0

///|
/// The longest time between the two presses of a double click.
let zoom_double_ns : UInt64 = 500_000_000UL

///|
/// The keys of a zoom on `node`: + and - zoom, 0 fits, 1 shows 100 %, Shift with an arrow pans.
/// With `navigation` plain arrows pan too and Home centres.
fn ZoomPan::keys(
  self : ZoomPan,
  navigation : Bool,
) -> Array[(UInt32, () -> Unit)] {
  let out : Array[(UInt32, () -> Unit)] = []
  // The character a layout has on the key counts, with Shift where that takes it.
  for mods in [0U, @engine.mod_shift] {
    out.push((@engine.chord_char(mods, '+'), () => self.zoom_by(zoom_step)))
    out.push((@engine.chord_char(mods, '='), () => self.zoom_by(zoom_step)))
    out.push(
      (@engine.chord_char(mods, '-'), () => self.zoom_by(1.0 / zoom_step)),
    )
  }
  out.push((@engine.chord_char(0U, '0'), () => self.fit()))
  out.push((@engine.chord_char(0U, '1'), () => self.actual_size()))
  let pan = (mods : UInt32) => {
    let by = 48.0
    for
      step in [
        (@engine.vk_left, by, 0.0),
        (@engine.vk_right, -by, 0.0),
        (@engine.vk_up, 0.0, by),
        (@engine.vk_down, 0.0, -by),
      ] {
      let (vk, dx, dy) = step
      out.push(
        (@engine.chord_key(mods, vk), () => self.pan_by(dx, dy) |> ignore),
      )
    }
  }
  pan(@engine.mod_shift)
  if navigation {
    pan(0U)
    out.push((@engine.chord_key(0U, @engine.vk_home), () => self.center()))
  }
  out
}

///|
/// Held keys that run again: all that move by a step.
fn zoom_repeats(chord : UInt32) -> Bool {
  arrow_repeats(chord) ||
  [0U, @engine.mod_shift].any(mods => {
    ['+', '=', '-'].any(c => chord == @engine.chord_char(mods, c))
  })
}

///|
/// A viewport over content that can be zoomed and moved about: a picture, a drawing, a page with
/// controls in it. `view` holds the state. `layout` sizes the viewport, which has to get its size
/// from outside. `build` makes the content, laid out at its own size, or at `size()` when given;
/// without it a text that wraps has the viewport's width to do so.
///
/// Ctrl or the primary modifier with the wheel zooms at the pointer, and so does a trackpad pinch
/// where the host reports it as that, as browsers do; the wheel alone and a drag pan. A double click
/// goes from fit to 100 % at the pointer and back. While focus is on the viewport or in it, + and -
/// zoom, 0 fits, 1 shows 100 %, arrows pan and Home centres; `navigation_keys` false leaves all but
/// Shift with an arrow to what is around. Nothing is animated.
///
/// `extent` is for content that has no fixed size: a tracked read of the rectangle in the content's
/// own points that can be shown, for a board or a map. It may begin below zero. When it changes, what
/// is shown stays where it is as far as the edges let it, always with a `loose` one that grows. A fit
/// ends with the change, so call `ZoomPan::fit` to have it all in view again, right after it if you
/// like. The content is laid out
/// at `size()` from its zero as ever, and what is placed outside of that by a transform or drawn by
/// strokes is shown too.
///
/// Content smaller than the viewport is centred, larger content never leaves an edge of it, unless
/// `ZoomPan::new` was told `loose`.
/// Controls in it work at every scale: a press that turns into a drag activates none, one in a text
/// field selects text, and a control that gets keyboard focus, or the caret while one types, is
/// panned into view. Text is drawn at the size it is shown at and stays sharp; pictures, icons and
/// canvases are stretched. A layer a control opens has its usual size and follows it.
///
/// `enabled` false only takes away zooming and panning by gesture and key: what is in it stays in
/// use, and `view` still moves it.
///
/// The focus ring lies just outside the viewport: leave 4 pt around it where a parent clips.
///
/// `moved_by` gets a tracked read of what moves this viewport, before `build` runs: `view`, or a
/// stand-in while another viewport has it. Content that makes only what is in view asks that one.
///
/// AX reads a group named `label` with the scale as its value. A browser app needs a surface host
/// (`SignalWebEntry::with_surfaces`), and `input.captureZoom()` for Ctrl with the wheel. Without a
/// surface host the content stays at 100 % in the corner.
pub fn Ui::zoom_pan(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : () -> String,
  view : ZoomPan,
  build : (@signal.Scope, @signal.NodeHandle) -> Unit,
  size? : () -> (Float, Float),
  extent? : () -> @nb.Rect,
  moved_by~ : (() -> ZoomPan) -> Unit = _ => (),
  navigation_keys~ : Bool = true,
  enabled~ : () -> Bool = always,
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
) -> @signal.NodeHandle {
  let driver = self.driver
  let view = view.mount(sc)
  moved_by(view)
  let root = self.add_box(sc, parent, key, layout={
    ..layout,
    direction: Column,
    align_items: Start,
    justify_content: Start,
    overflow: Clip,
    gap: 0.0,
    pad_l: 0.0,
    pad_t: 0.0,
    pad_r: 0.0,
    pad_b: 0.0,
  })
  root.bind_control_flags(() => control_flags(true, 0U, focusable=enabled()))
  self.bind_focus_ring(root)
  // As large as the viewport, so that the viewport has nothing to scroll by itself.
  let holder = self.add_box(sc, root, part_key(key, 0x5A504844UL), layout={
    ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pct(100.0)),
    direction: Column,
    align_items: Start,
    flex_shrink: 0.0,
  })
  let content = self.add_box(sc, holder, part_key(key, 0x5A50434EUL))
  content.bind_layout(() => {
    let base = @engine.LayoutStyle::default()
    {
      ..(match size {
        Some(size) => {
          let (w, h) = size()
          base.with_w(Pt(w)).with_h(Pt(h))
        }
        None => base
      }),
      direction: Column,
      align_items: Start,
      flex_shrink: 0.0,
      overflow: if extent is Some(_) {
        Visible
      } else {
        Clip
      },
    }
  })
  let room = driver.watch_layout(root)
  let (keeps, extent) = match extent {
    Some(extent) => (true, extent)
    None => {
      let laid = driver.watch_layout(content)
      (
        false,
        () => {
          let r = laid()
          @nb.Rect::new(0.0, 0.0, r.w, r.h)
        },
      )
    }
  }
  sc.effect(() => {
    let r = room()
    let view = view()
    sc.graph().untrack(() => view.resize(r.w.to_double(), r.h.to_double()))
  })
  sc.effect(() => {
    let r = extent()
    let view = view()
    if keeps {
      view.extent = Some(() => sc.graph().untrack(extent))
    }
    sc.graph().untrack(() => view.set_content(r, keeps~))
  })
  driver.surface_ext().bind_zoom(content, () => view().shown(true))
  driver.set_ax_role(root, Some(Group)) |> ignore
  self.bind_ax_label(sc, root, label)
  sc.effect(() => {
    driver.set_ax_value(root, zoom_percent(view().scale())) |> ignore
  })
  driver.on_keys(
    root,
    () => {
      // A text field inside has every key to itself.
      if enabled() && driver.ime_model() is None {
        view().keys(navigation_keys)
      } else {
        []
      }
    },
    repeat=zoom_repeats,
  )
  |> ignore
  driver.on_wheel(root, e => {
    guard enabled() else { return false }
    if (e.mods & (@engine.mod_ctrl | driver.primary_mod())) != 0U {
      // A pinch comes in small steps, a wheel in notches of many points.
      let rate = if e.precise { 0.01 } else { 0.005 }
      view().zoom_by(
        @math.exp(-e.dy.to_double() * rate),
        center=(e.x.to_double(), e.y.to_double()),
      )
      true
    } else {
      view().pan_by(-e.dx.to_double(), -e.dy.to_double())
    }
  })
  |> ignore
  self.zoom_drag(root, view, enabled)
  driver.on_reveal(root, r => view().reveal(r, 4.0)) |> ignore
  build(sc, content)
  root
}

///|
/// Drag to pan and double click on the viewport `root`.
fn Ui::zoom_drag(
  self : Ui,
  root : @signal.NodeHandle,
  view : () -> ZoomPan,
  enabled : () -> Bool,
) -> Unit {
  let driver = self.driver
  // Once the press is a drag: what was shown and where the pointer was when it began, or when
  // something else, a resize or a zoom, last changed what is shown.
  let mut from : ((Double, Double, Double), Float, Float)? = None
  let mut size = view().read(false)
  let mut last : (Float, Float) = (0.0, 0.0)
  // The last click that was none on a control: its press and where.
  let mut click : (@signal.DragPress, Float, Float)? = None
  let follow = (e : @signal.DragEvent) => {
    let view = view()
    let dx = e.x - e.start_x
    let dy = e.y - e.start_y
    if from is None && (dx.abs() > zoom_drag_pt || dy.abs() > zoom_drag_pt) {
      driver.claim_drag() |> ignore
      size = view.read(false)
      from = Some((view.shown(false), e.start_x, e.start_y))
    }
    guard from is Some((_, _, _)) else { return }
    let now = view.read(false)
    if now.1 != size.1 || now.2 != size.2 || now.0 != size.0 {
      from = Some((view.shown(false), last.0, last.1))
    }
    if from is Some(((_, x, y), px, py)) {
      let (_, nx, ny) = view.shown(false)
      view.pan_by(
        x + (e.x - px).to_double() - nx,
        y + (e.y - py).to_double() - ny,
      )
      |> ignore
    }
    size = view.read(false)
    last = (e.x, e.y)
  }
  driver.bind_cursor(root, at => {
    if enabled() && view().overflows() {
      grab_cursor(at)
    } else {
      None
    }
  })
  |> ignore
  driver.on_drag(root, e => {
    match e.phase {
      Down => from = None
      Move => if enabled() { follow(e) }
      Up => {
        if enabled() {
          // The way from the press may never have been reported.
          follow(e)
        }
        let before = click
        click = None
        guard from is None && !e.press.on_control && enabled() else { return }
        if before is Some((press, x, y)) &&
          e.press.number == press.number + 1U &&
          press.time_ns > 0UL &&
          e.press.time_ns >= press.time_ns &&
          e.press.time_ns - press.time_ns <= zoom_double_ns &&
          (e.x - x).abs() <= zoom_drag_pt &&
          (e.y - y).abs() <= zoom_drag_pt {
          view().toggle(
            ((e.x - e.rect.x).to_double(), (e.y - e.rect.y).to_double()),
          )
        } else {
          click = Some((e.press, e.x, e.y))
        }
      }
      Cancel => {
        from = None
        click = None
      }
    }
  })
  |> ignore
}

///|
/// Zoom out, the scale, zoom in and fit, for a `ZoomPan`: four buttons in a row. The scale is a
/// button too and goes to 100 %. A button that has no more to do is disabled, and hands focus to
/// the one for the way back.
pub fn Ui::zoom_controls(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  view : ZoomPan,
  enabled~ : () -> Bool = always,
) -> @signal.NodeHandle {
  let row = self.add_box(sc, parent, key, layout={
    ..@engine.LayoutStyle::default(),
    direction: Row,
    align_items: Center,
    flex_shrink: 0.0,
  })
  self.driver.set_ax_role(row, Some(Group)) |> ignore
  self.bind_ax_label(sc, row, () => self.word(Zoom, "Zoom"))
  let less = sc.memo(() => enabled() && view.room().1)
  let more = sc.memo(() => enabled() && view.room().2)
  let percent = sc.memo(() => zoom_percent(view.scale()))
  let button = (salt : UInt64, glyph, name, press, enabled) => {
    self.glyph_button(
      sc,
      row,
      part_key(key, salt),
      glyph,
      name,
      press,
      enabled~,
    )
  }
  let smaller = button(
    0x5A434F55UL,
    () => "−",
    () => self.word(ZoomOut, "Zoom out"),
    () => view.zoom_by(1.0 / zoom_step),
    () => less.get(),
  )
  let scale = button(
    0x5A435343UL,
    () => percent.get(),
    () => {
      self.word(ZoomReset(percent.get()), "Zoom \{percent.get()}, show at 100%")
    },
    () => view.actual_size(),
    enabled,
  )
  // Room for "800%", so that the buttons beside it stay where they are.
  let face = self.metrics
  scale.bind_layout(() => {
    let m = face.get()
    {
      ..@engine.LayoutStyle::default()
      .with_h(Pt(m.control_h()))
      .with_min_w(Pt(m.font_size_pt * 3.5)),
      direction: Row,
      align_items: Center,
      justify_content: Center,
      flex_shrink: 0.0,
    }
  })
  let larger = button(
    0x5A43494EUL,
    () => "+",
    () => self.word(ZoomIn, "Zoom in"),
    () => view.zoom_by(zoom_step),
    () => more.get(),
  )
  button(
    0x5A434654UL,
    () => self.word(Fit, "Fit"),
    () => self.word(FitToWindow, "Fit to window"),
    () => view.fit(),
    enabled,
  )
  |> ignore
  let on_smaller = self.driver.watch_focus(smaller)
  let on_larger = self.driver.watch_focus(larger)
  sc.effect(() => {
    if !less.get() && more.get() && on_smaller() {
      self.driver.focus_id(larger.id()) |> ignore
    } else if !more.get() && less.get() && on_larger() {
      self.driver.focus_id(smaller.id()) |> ignore
    }
  })
  row
}
