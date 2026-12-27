///|
extern "C" fn now() -> UInt64 = "nb_ui_now"

///|
#borrow(base, extra)
extern "C" fn send(
  base : FixedArray[Byte],
  len : Int32,
  extra : FixedArray[Byte],
  extra_len : Int32,
  caps : UInt32,
  metrics : UInt32,
) -> Int32 = "nb_ui_submit"

///|
priv struct Port {
  id : UInt32
  mut epoch : UInt32
  mut visible : Bool
  mut subscribed : Bool
  mut reset_ax : Bool
  scroll_view : () -> @engine.StableId?
  mut staged : (@engine.StableId, Float, Float)?
  mut published : (UInt32, @engine.StableId)?
}

///|
impl @signal_host.SignalWindowPort for Port with fn window_id(self) {
  self.id
}

///|
impl @signal_host.SignalWindowPort for Port with fn metrics_gen(self) {
  self.epoch
}

///|
impl @signal_host.SignalWindowPort for Port with fn now_ns(_) {
  now()
}

///|
impl @signal_host.SignalWindowPort for Port with fn supports_ext(_) {
  true
}

///|
impl @signal_host.SignalWindowPort for Port with fn submit(self, base) {
  @signal_host.SignalWindowPort::submit_ext(self, base, [], 0U, self.epoch)
}

///|
impl @signal_host.SignalWindowPort for Port with fn submit_ext(
  _,
  base,
  extra,
  caps,
  metrics,
) {
  match send(base, base.length(), extra, extra.length(), caps, metrics) {
    0 => Accepted
    1 => Retry
    2 => NeedFull
    3 => NeedReshape
    5 => NeedIconRefresh
    _ => UnsupportedFeature
  }
}

///|
impl @signal_host.SignalWindowPort for Port with fn sync_ime_model(
  _,
  _,
  _,
  _,
  _,
  _,
  _,
  _,
  _,
) {
  ()
}

///|
impl @signal_host.SignalWindowPort for Port with fn sync_ime_geometry(
  _,
  _,
  _,
  _,
) {
  ()
}

///|
impl @signal_host.SignalWindowPort for Port with fn discard_ime(_, _) {
  ()
}

///|
impl @signal_host.SignalWindowPort for Port with fn write_clipboard(_, _) {
  ()
}

///|
impl @signal_host.SignalWindowPort for Port with fn read_clipboard(_) {
  ""
}

///|
impl @signal_host.SignalWindowPort for Port with fn ax_active(self) {
  self.visible && self.subscribed
}

///|
impl @signal_host.SignalWindowPort for Port with fn ax_expire(self, _) {
  let reset = self.reset_ax
  self.reset_ax = false
  reset
}

///|
#borrow(bytes)
extern "C" fn send_ax(
  bytes : FixedArray[Byte],
  size : Int32,
  rev : UInt32,
  y : Float,
  limit : Float,
) -> Int32 = "nb_ui_publish_ax"

///|
impl @signal_host.SignalWindowPort for Port with fn encode_ax(
  self,
  driver,
  rev,
  baseline,
) {
  guard driver.encode_ax_publish_packet_v7(
      rev,
      baseline~,
      visible_bounds=true,
      inline_edits=true,
    )
    is Some(packet) else {
    return None
  }
  let scene = driver.scene()
  self.staged = if (self.scroll_view)() is Some(id) &&
    scene.accepted_node(id) is Some(node) &&
    node.visible_rect() is Some(_) &&
    scene.scroll_offset_d(id) is Some((_, y)) {
    let (_, limit) = scene.scroll_limits(id)
    Some((id, Float::from_double(y), Float::from_double(limit)))
  } else {
    None
  }
  Some(packet.bytes)
}

///|
impl @signal_host.SignalWindowPort for Port with fn publish_ax(self, bytes, rev) {
  let (y, limit) = match self.staged {
    Some((_, y, limit)) => (y, limit)
    None => (0.0F, 0.0F)
  }
  guard send_ax(bytes, bytes.length(), rev, y, limit) == 1 else { return false }
  self.published = self.staged.map(s => (rev, s.0))
  true
}

///|
struct Window {
  port : Port
  host : @signal_host.SignalHost
  shaper : @bindings.TextShaper
  mut held : HeldTouch?
  mut editor : @signal.ImeModel?
}

///|
pub fn Window::new(
  id : Int32,
  runtime : @runtime_abi.RuntimeHost,
  scroll_view~ : () -> @engine.StableId? = () => None,
) -> Window? {
  guard id != 0 else { return None }
  let port = Port::{
    id: id.reinterpret_as_uint(),
    epoch: 0U,
    visible: false,
    subscribed: false,
    reset_ax: false,
    scroll_view,
    staged: None,
    published: None,
  }
  let host = @signal_host.SignalHost::new(runtime, port)
  host.enable_extended_packets() |> ignore
  Some({
    port,
    host,
    shaper: @bindings.TextShaper::new(() => id.to_int64()),
    held: None,
    editor: None,
  })
}

///|
fn Window::notify(self : Window, event : @engine.HostSignal) -> Unit {
  self.host.handle_events([Signal(self.port.id, now(), event)])
}

///|
pub fn Window::viewport(
  self : Window,
  width : Int32,
  height : Int32,
  scale : Float,
  epoch : UInt32,
) -> Unit {
  self.port.epoch = epoch
  self.host.host().driver().request_caret_reveal()
  self.notify(ViewportChanged(width, height, scale))
}

///|
pub fn Window::expose(self : Window, visible : Bool) -> Unit {
  self.port.visible = visible
  self.notify(if visible { WindowExposed } else { WindowOccluded })
}

///|
pub fn Window::accessibility(self : Window, enabled : Bool) -> Unit {
  self.port.subscribed = enabled
  // A new lease can replace a subscriber between two otherwise idle turns.
  self.port.reset_ax = true
  self.port.published = None
}

///|
pub fn Window::ax_action(
  self : Window,
  rev : UInt32,
  packed : UInt64,
  kind : Int32,
  value : String,
  start : Int32,
  end : Int32,
) -> Int32 {
  guard self.port.visible &&
    self.port.subscribed &&
    !self.port.reset_ax &&
    rev != 0U else {
    return 1
  }
  if kind is (6 | 7) {
    guard packed == 0UL &&
      self.port.published is Some((stamp, id)) &&
      stamp == rev &&
      (self.port.scroll_view)() == Some(id) &&
      self.host.try_ax_scroll(rev, id, kind == 6) else {
      return 1
    }
    return 0
  }
  guard packed != 0UL else { return 1 }
  let applied = match kind {
    1 => self.host.try_ax_action(Press(packed), rev~)
    2 | 3 => self.host.try_ax_action(Focus(packed), rev~)
    4 => self.host.try_ax_action(SetValue(packed, value), rev~)
    5 => self.host.try_ax_action(TextRange(packed, 9, start, end), rev~)
    _ => false
  }
  self.sync_editor(
    false,
    false,
    0,
    0,
    show_owner=if kind == 3 { packed } else { 0UL },
  )
  if applied {
    0
  } else {
    1
  }
}

///|
pub fn Window::step(
  self : Window,
  generation : UInt32,
  frame_ns : UInt64,
) -> Int32 {
  // Occluded turns drain pending actions without submitting or mounting a new root.
  if self.port.visible {
    guard self.port.reset_ax || self.host.needs_frame() else { return 3 }
  } else if self.host.host().driver().root() is None {
    return 3
  }
  let report = self.host.step_paced(self.shaper, generation~, frame_ns~)
  self.host.check_mount() catch {
    _ => return 6
  }
  self.host.check_stall() catch {
    _ => return 6
  }
  guard report is Some(r) else { return 2 }
  guard r.error == 0 else { return 6 }
  match r.submitted {
    Some(Accepted) => 0
    Some(UnsupportedFeature) => 6
    Some(_) => 1
    // Unchanged and NoRoot share code -2. EncodeFailed is in error above.
    None => if self.host.host().driver().root() is None { 6 } else { 3 }
  }
}

///|
pub fn Window::wait_ms(self : Window) -> Int32 {
  if self.port.visible && self.host.has_deadline() {
    self.host.wait_ms()
  } else {
    -1
  }
}

///|
pub fn Window::close(self : Window) -> Int32 {
  self.host.shutdown()
}
