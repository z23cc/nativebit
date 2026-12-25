///|
pub(all) suberror WindowError {
  Unsupported
  InvalidSetting
  WindowClosed
  MissingDisplay
}

///|
pub(all) enum WindowSetting {
  Title(String)
  Edited(Bool)
  RepresentedFile(String?)
  Restore(@nb.Rect)
  OnDisplay(UInt32)
  Limits(min~ : @nb.Size?, max~ : @nb.Size?, aspect~ : Float?)
  Resizable(Bool)
  FullScreen(Bool)
  Minimized(Bool)
  Zoomed(Bool)
  Topmost(Bool)
  AllDesktops(Bool)
  TabGroup(String?)
  Material(WindowMaterial?)
  PassThrough(Bool)
  Taskbar(Bool)
  ExcludeFromCapture(Bool)
  SizeToContent(Bool)
  TrafficLightPosition((Float, Float)?)
}

///|
/// Outer frames in desktop coordinates (points on macOS, pixels on Windows).
#derive(Eq)
pub struct Display {
  id : UInt32
  bounds : @nb.Rect
  work : @nb.Rect
  scale : Float
  primary : Bool
}

///|
#derive(Eq)
pub struct WindowState {
  bounds : @nb.Rect
  min : @nb.Size?
  max : @nb.Size?
  aspect : Float?
  resizable : Bool
  full_screen : Bool
  minimized : Bool
  zoomed : Bool
  priv pixel_scale : Float
}

///|
/// Synchronous host bridge. A display or window snapshot fits in 14 doubles.
pub type WindowPort = (UInt32, Int32, FixedArray[Double], String) -> Bool

///|
fn bounds(v : FixedArray[Double], i : Int32) -> @nb.Rect {
  @nb.Rect::new(
    Float::from_double(v[i]),
    Float::from_double(v[i + 1]),
    Float::from_double(v[i + 2]),
    Float::from_double(v[i + 3]),
  )
}

///|
pub fn SignalWindowManager::displays(
  self : SignalWindowManager,
) -> Array[Display] raise WindowError {
  guard !self.group.stopped else { raise WindowClosed }
  guard self.group.window_port is Some(call) else { raise Unsupported }
  let out = []
  let v = FixedArray::make(14, 0.0)
  while call(out.length().reinterpret_as_uint(), 0, v, "") {
    out.push(Display::{
      id: v[8].to_uint(),
      bounds: bounds(v, 0),
      work: bounds(v, 4),
      scale: Float::from_double(v[9]),
      primary: v[10] != 0,
    })
  }
  guard !out.is_empty() else { raise MissingDisplay }
  out
}

///|
fn SignalWindowManager::state(
  self : SignalWindowManager,
  id : UInt32,
) -> WindowState raise WindowError {
  guard self.group.window_port is Some(call) else { raise Unsupported }
  let v = FixedArray::make(14, 0.0)
  guard call(id, 1, v, "") else { raise Unsupported }
  fn size(i : Int32) -> @nb.Size? {
    guard v[i] != 0 else { return None }
    Some(@nb.Size::new(Float::from_double(v[i]), Float::from_double(v[i + 1])))
  }
  let aspect = Float::from_double(v[8])
  {
    bounds: bounds(v, 0),
    min: size(4),
    max: size(6),
    aspect: if aspect > 0 {
      Some(aspect)
    } else {
      None
    },
    resizable: v[9] != 0,
    full_screen: v[10] != 0,
    minimized: v[11] != 0,
    zoomed: v[12] != 0,
    pixel_scale: Float::from_double(v[13]),
  }
}

///|
fn[T : Eq] SignalWindowManager::watch(
  self : SignalWindowManager,
  scope : @signal.Scope,
  read : () -> T raise WindowError,
) -> (() -> T) raise WindowError {
  let value = scope.signal(read())
  self.group.watchers.push(() => {
    guard !scope.is_disposed() else { return false }
    try value.set_if_changed(read()) |> ignore catch {
      WindowClosed => return false
      _ => ()
    }
    true
  })
  () => value.get()
}

///|
pub fn SignalWindowManager::watch_displays(
  self : SignalWindowManager,
  scope : @signal.Scope,
) -> (() -> Array[Display]) raise WindowError {
  let get = self.watch(scope, () => self.displays())
  () => get().copy()
}

///|
pub fn SignalWindowManager::watch_window(
  self : SignalWindowManager,
  id : UInt32,
  scope : @signal.Scope,
) -> (() -> WindowState) raise WindowError {
  self.watch(scope, () => {
    guard self.group.live(id) is Some(_) else { raise WindowClosed }
    self.state(id)
  })
}

///|
fn restore(
  saved : @nb.Rect,
  screens : Array[Display],
  target : UInt32?,
  pixel_scale~ : Float = 0,
) -> @nb.Rect raise WindowError {
  guard saved == saved.sanitize() && !saved.is_empty() else {
    raise InvalidSetting
  }
  let mut best = None
  let mut area = -1.0F
  for d in screens {
    if target is Some(id) && id != d.id {
      continue
    }
    let overlap = match saved.intersect(d.work) {
      Some(r) => r.w * r.h
      None => 0.0F
    }
    if overlap > area || (overlap == area && d.primary) {
      best = Some(d)
      area = overlap
    }
  }
  guard best is Some(d) else { raise MissingDisplay }
  let r = d.work
  // Only Win32 uses pixels. A saved outer frame already has its final units.
  let scale = if target is Some(_) && pixel_scale > 0 {
    d.scale / pixel_scale
  } else {
    1.0
  }
  let w = (saved.w * scale).min(r.w)
  let h = (saved.h * scale).min(r.h)
  if target is Some(_) || area == 0 {
    @nb.Rect::new(r.x + (r.w - w) / 2, r.y + (r.h - h) / 2, w, h)
  } else {
    @nb.Rect::new(
      saved.x.clamp(min=r.x, max=r.x + r.w - w),
      saved.y.clamp(min=r.y, max=r.y + r.h - h),
      w,
      h,
    )
  }
}

///|
pub fn SignalWindowManager::configure(
  self : SignalWindowManager,
  id : UInt32,
  option : WindowSetting,
) -> Unit raise WindowError {
  guard self.group.live(id) is Some(entry) else { raise WindowClosed }
  if option is SizeToContent(on) {
    guard self.group.window_port is Some(_) else { raise Unsupported }
    self.group.set_size_to_content(entry, on)
    return
  }
  self.apply(id, option)
}

///|
fn SignalWindowManager::apply(
  self : SignalWindowManager,
  id : UInt32,
  option : WindowSetting,
) -> Unit raise WindowError {
  guard self.group.window_port is Some(call) else { raise Unsupported }
  let v = FixedArray::make(14, 0.0)
  fn flag(n : Int32, b : Bool) -> Int32 {
    v[0] = if b { 1 } else { 0 }
    n
  }
  fn place(r : @nb.Rect) -> Int32 {
    v[0] = r.x.to_double()
    v[1] = r.y.to_double()
    v[2] = r.w.to_double()
    v[3] = r.h.to_double()
    5
  }
  let op = match option {
    Title(_) => 2
    Edited(b) => flag(3, b)
    RepresentedFile(_) => 4
    OnDisplay(d) => {
      let s = self.state(id)
      place(
        restore(s.bounds, self.displays(), Some(d), pixel_scale=s.pixel_scale),
      )
    }
    Restore(r) => place(restore(r, self.displays(), None))
    Limits(min~, max~, aspect~) => {
      let lo = min.unwrap_or(@nb.Size::new(1, 1))
      let hi = max.unwrap_or(@nb.Size::new(1000000, 1000000))
      guard lo.w >= 1 && lo.h >= 1 else { raise InvalidSetting }
      guard hi.w >= lo.w && hi.h >= lo.h else { raise InvalidSetting }
      guard hi.w <= 1000000 && hi.h <= 1000000 else { raise InvalidSetting }
      if min is Some(_) {
        v[0] = lo.w.to_double()
        v[1] = lo.h.to_double()
      }
      if max is Some(_) {
        v[2] = hi.w.to_double()
        v[3] = hi.h.to_double()
      }
      if aspect is Some(a) {
        guard a >= lo.w / hi.h && a <= hi.w / lo.h else { raise InvalidSetting }
        v[4] = a.to_double()
      }
      6
    }
    Resizable(b) => flag(7, b)
    FullScreen(b) => flag(8, b)
    Minimized(b) => flag(9, b)
    Zoomed(b) => flag(10, b)
    Topmost(b) => flag(11, b)
    AllDesktops(b) => flag(12, b)
    TabGroup(Some(name)) => {
      guard name != "" && !name.contains("\u{0}") else { raise InvalidSetting }
      19
    }
    TabGroup(None) => 19
    Material(None) => 22
    Material(Some(m)) => {
      encode_material(m, v)
      22
    }
    PassThrough(b) => flag(13, b)
    Taskbar(b) => flag(15, b)
    ExcludeFromCapture(b) => flag(16, b)
    SizeToContent(_) => return
    TrafficLightPosition(pos) => {
      match pos {
        Some((x, y)) => {
          guard x == x && y == y && x >= 0 && y >= 0 && x <= 10000 && y <= 10000 else {
            raise InvalidSetting
          }
          v[0] = 1
          v[1] = x.to_double()
          v[2] = y.to_double()
        }
        None => v[0] = 0
      }
      18
    }
  }
  let text = match option {
    Title(s) | RepresentedFile(Some(s)) | TabGroup(Some(s)) => s
    _ => ""
  }
  guard call(id, op, v, text) else { raise Unsupported }
}

///|
#derive(Eq, Debug)
pub(all) enum WindowTabAction {
  MergeAll
  MoveToNewWindow
  Next
  Previous
}

///|
pub(all) enum MacMaterial {
  Sidebar
  Header
  Menu
  Popover
  HUD
  UnderWindow
  Glass
}

///|
pub(all) enum WindowsMaterial {
  Mica
  MicaAlt
  Acrylic
}

///|
pub(all) struct WindowMaterial {
  mac : MacMaterial
  windows : WindowsMaterial
  dark : Bool
  surface : @nb.Color
  region : @nb.Rect?
}

///|
/// Read the returned signal before leaving the background transparent.
pub fn SignalWindowManager::bind_material(
  self : SignalWindowManager,
  id : UInt32,
  scope : @signal.Scope,
  read : () -> WindowMaterial?,
) -> () -> Bool {
  let active = scope.signal(false)
  fn clear() {
    self.configure(id, Material(None)) catch {
      _ => ()
    }
  }
  scope.effect(() => {
    let m = read()
    let ok = try {
      self.configure(id, Material(m))
      m is Some(_)
    } catch {
      _ => {
        clear()
        false
      }
    }
    active.set_if_changed(ok) |> ignore
  })
  scope.on_cleanup(clear)
  () => active.get()
}

///|
pub fn SignalWindowManager::tab(
  self : SignalWindowManager,
  id : UInt32,
  action : WindowTabAction,
) -> Unit raise WindowError {
  guard self.group.live(id) is Some(_) else { raise WindowClosed }
  guard self.group.window_port is Some(call) else { raise Unsupported }
  let v = FixedArray::make(14, 0.0)
  v[0] = match action {
    MergeAll => 1
    MoveToNewWindow => 2
    Next => 3
    Previous => 4
  }
  guard call(id, 20, v, "") else { raise Unsupported }
}

///|
pub fn SignalWindowManager::set_menu(
  self : SignalWindowManager,
  id : UInt32,
  menu : @menu_codec.MenuSnapshot,
) -> Unit raise WindowError {
  guard self.host(id) is Some(host) else { raise WindowClosed }
  let bytes = @menu_codec.encode_menu_snapshot(menu) catch {
    _ => raise InvalidSetting
  }
  guard host.set_menu(bytes, menu.revision) else { raise Unsupported }
}

///|
/// Dispatch a standard action from an in-window menu on the active window.
/// Quit uses the native quit request so close guards get a vote.
pub fn SignalWindowManager::perform_menu_role(
  self : SignalWindowManager,
  id : UInt32,
  role : @menu_codec.MenuRole,
) -> Unit raise WindowError {
  guard self.group.live(id) is Some(_) else { raise WindowClosed }
  guard self.group.window_port is Some(call) else { raise Unsupported }
  let v = FixedArray::make(14, 0.0)
  v[0] = role.system_code().to_double()
  guard call(id, 14, v, "") else { raise Unsupported }
}

///|
/// Visible windows in this group, frontmost first. Unsupported on Wayland.
pub fn SignalWindowManager::front_to_back(
  self : SignalWindowManager,
) -> Array[UInt32] raise WindowError {
  guard !self.group.stopped else { raise WindowClosed }
  guard self.group.window_port is Some(call) else { raise Unsupported }
  let ranked = []
  let v = FixedArray::make(14, 0.0)
  for id in self.group.ids() {
    guard call(id, 30, v, "") else { raise Unsupported }
    if v[0] >= 0 {
      ranked.push((v[0], id))
    }
  }
  ranked.sort_by((a, b) => a.0.compare(b.0))
  ranked.map(item => item.1)
}

///|
pub fn SignalWindowManager::caps_lock(self : SignalWindowManager) -> Bool? {
  let v = FixedArray::make(14, 0.0)
  guard !self.group.stopped &&
    self.group.window_port is Some(call) &&
    call(0U, 32, v, "") else {
    return None
  }
  Some(v[0] != 0)
}

///|
fn encode_material(
  m : WindowMaterial,
  v : FixedArray[Double],
) -> Unit raise WindowError {
  guard m.surface.a() == 255 else { raise InvalidSetting }
  v[0] = match m.mac {
    Sidebar => 1
    Header => 2
    Menu => 3
    Popover => 4
    HUD => 5
    UnderWindow => 6
    Glass => 7
  }
  v[1] = match m.windows {
    Mica => 2
    MicaAlt => 4
    Acrylic => 3
  }
  v[2] = if m.dark { 1 } else { 0 }
  v[3] = m.surface.to_uint().to_double()
  if m.region is Some(r) {
    guard r.x.abs() <= 1000000 &&
      r.y.abs() <= 1000000 &&
      r.w > 0 &&
      r.h > 0 &&
      r.w <= 1000000 &&
      r.h <= 1000000 else {
      raise InvalidSetting
    }
    v[4] = r.x.to_double()
    v[5] = r.y.to_double()
    v[6] = r.w.to_double()
    v[7] = r.h.to_double()
  }
}
