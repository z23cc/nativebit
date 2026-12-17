///|
pub let contract_version : String = "signal-min@1"

///|
let row_height_pt : Double = 24.0

///|
let list_height_pt : Double = 168.0

///|
/// Rows in the list; only the visible window of them is ever mounted.
pub let list_rows : Int32 = 1000

///|
let templates_json : String =
  #|{"version":1,"contract_version":"signal-min@1","templates":[{"id":"row","row_height_pt":24,
  #| "on_click_action":"pick","slots":[{"slot_id":"t","kind":"text","field":"title"}]}]}

///|
let style_title : Int32 = 1

///|
let style_button : Int32 = 2

///|
let style_button_label : Int32 = 3

///|
let style_status : Int32 = 4

///|
pub let key_button : UInt64 = 0x51_0002UL

///|
pub let key_field : UInt64 = 0x51_0004UL

///|
pub let key_list : UInt64 = 0x51_0005UL

///|
pub let key_error : UInt64 = 0x51_0006UL

///|
/// What the error message under the Name field says while the field is empty.
pub let error_text : String = "Name is required"

///|
/// The app the hosts run: script-free, it drives the `RuntimeHost` handle API the way a bundle
/// does and mounts its text field straight on the `SceneDriver`.
pub struct MinApp {
  priv host : @runtime_abi.RuntimeHost
  priv mut clicks : Int32
  priv mut picked : String
  priv mut status : Int32
  priv mut buffer : @signal.TextBuffer?
}

///|
/// A host loaded with the app, ready for `run_signal`, which mounts it on its first step.
/// `platform` only labels the host config.
pub fn MinApp::load(platform~ : String) -> MinApp raise {
  let host = @runtime_abi.RuntimeHost::new(
    @signal.SceneDriver::new(@signal.Graph::new()),
    @runtime_abi.HostConfig::new(contract_version~, platform~),
  )
  let text = @engine.TextStyle::default()
  let styles : Array[(Int32, @runtime_abi.StyleSpec)] = [
    (
      style_title,
      {
        layout: @engine.LayoutStyle::default().with_h(Pt(28.0)),
        paint: None,
        text: { ..text, font_size_pt: 16.0, wrap: false, },
      },
    ),
    (
      style_button,
      {
        layout: {
          ..@engine.LayoutStyle::default().with_w(Pt(160.0)).with_h(Pt(32.0)),
          align_items: Center,
          justify_content: Center,
        },
        paint: Some({
          ..@engine.PaintStyle::default(),
          bg: @nb.Color::rgb(0x2F, 0x6F, 0xEB),
          radius: @nb.Corners::all(6.0),
        }),
        text,
      },
    ),
    (
      style_button_label,
      {
        layout: @engine.LayoutStyle::default(),
        paint: None,
        text: { ..text, color: @nb.Color::rgb(0xFF, 0xFF, 0xFF), wrap: false, },
      },
    ),
    (
      style_status,
      {
        layout: @engine.LayoutStyle::default().with_h(Pt(24.0)),
        paint: None,
        text: { ..text, wrap: false, },
      },
    ),
  ]
  for entry in styles {
    host.register_style(entry.0, entry.1) |> ignore
  }
  let app : MinApp = { host, clicks: 0, picked: "", status: 0, buffer: None, }
  let rc = host.load(app, templates_json)
  guard rc == 0 else { fail("signal_min: load failed with \{rc}") }
  app
}

///|
pub fn MinApp::host(self : MinApp) -> @runtime_abi.RuntimeHost {
  self.host
}

///|
pub fn MinApp::clicks(self : MinApp) -> Int32 {
  self.clicks
}

///|
/// The text field's committed text, `""` before the mount.
pub fn MinApp::text(self : MinApp) -> String {
  match self.buffer {
    Some(b) => b.text()
    None => ""
  }
}

///|
/// The text field's uncommitted composition, `""` when there is none.
pub fn MinApp::marked(self : MinApp) -> String {
  match self.buffer {
    Some(b) => b.marked()
    None => ""
  }
}

///|
pub fn MinApp::picked(self : MinApp) -> String {
  self.picked
}

///|
fn MinApp::status_line(self : MinApp) -> String {
  if self.picked.is_empty() {
    "Clicks: \{self.clicks}"
  } else {
    "Clicks: \{self.clicks} · Picked \{self.picked}"
  }
}

///|
fn key_lo(key : UInt64) -> Int32 {
  (key & 0xFFFF_FFFFUL).to_int()
}

///|
fn key_hi(key : UInt64) -> Int32 {
  (key >> 32).to_int()
}

///|
/// Stops at the first handle call that fails and returns its code.
fn MinApp::build(self : MinApp, scope : Int32, root : Int32) -> Int32 {
  let h = self.host
  let title = h.nb_rt_create_text(
    scope, root, 0x51_0001, 0, "NativeBit Signal", style_title,
  )
  guard title > 0 else { return title }
  let button = h.nb_rt_create_box(
    scope,
    root,
    key_lo(key_button),
    key_hi(key_button),
    style_button,
  )
  guard button > 0 else { return button }
  let label = h.nb_rt_create_text(
    scope, button, 0x51_0012, 0, "Click me", style_button_label,
  )
  guard label > 0 else { return label }
  let action = h.nb_rt_register_action(scope, button, "click")
  guard action > 0 else { return action }
  let status = h.nb_rt_create_text(
    scope,
    root,
    0x51_0003,
    0,
    self.status_line(),
    style_status,
  )
  guard status > 0 else { return status }
  self.status = status
  let d = h.driver()
  guard d.root() is Some(owner) else { return -1 }
  let buffer = @signal.TextBuffer::new(owner.scope())
  guard d.mount_text_field(
      owner.scope(),
      owner,
      key_field,
      buffer,
      // The default text colour is white; on the light field it would be unreadable.
      style={
        ..@engine.TextStyle::default(),
        color: @nb.Color::rgb(0x1A, 0x1A, 0x1A),
      },
      layout=@engine.LayoutStyle::default().with_h(Pt(28.0)),
      paint={
        ..@engine.PaintStyle::default(),
        bg: @nb.Color::rgb(0xF2, 0xF2, 0xF2),
      },
    )
    is Some(field) else {
    return -1
  }
  d.set_ax_label(field, "Name") |> ignore
  // The name is required: while the field shows nothing it is invalid (NBAX v5) and this
  // message, which follows it in the tree, is its error message. One `empty` state drives what
  // is drawn and what is published: `set_hidden` only takes the node out of input and AX.
  let error = @signal.NodeHandle::text(
    owner.scope(),
    d.scene(),
    key_error,
    "",
    layout=@engine.LayoutStyle::default().with_h(Pt(20.0)),
  )
  guard owner.append(error) && d.set_ax_error_message(error, Some(field)) else {
    return -1
  }
  let empty = () => buffer.display().is_empty()
  error.bind_text(() => if empty() { error_text } else { "" })
  owner
  .scope()
  .effect(() => {
    let empty = empty()
    d.set_ax_invalid(field, empty) |> ignore
    d.set_hidden(error, !empty) |> ignore
  })
  self.buffer = Some(buffer)
  let list = h.nb_rt_mount_vlist(
    scope,
    root,
    key_lo(key_list),
    key_hi(key_list),
    "row",
    list_height_pt,
  )
  guard list > 0 else { return list }
  h.nb_rt_vlist_set_synthetic_count(list, list_rows)
}

///|
impl @runtime_abi.BundlePort for MinApp with fn load(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for MinApp with fn mount(self, scope, root) {
  let rc = self.build(scope, root)
  if rc < 0 {
    rc
  } else {
    0
  }
}

///|
impl @runtime_abi.BundlePort for MinApp with fn dispatch(
  self,
  action,
  payload,
  _,
) {
  match action {
    "click" => self.clicks = self.clicks + 1
    "pick" => self.picked = payload
    _ => return 0
  }
  let rc = self.host.nb_rt_set_text(self.status, self.status_line())
  if rc < 0 {
    rc
  } else {
    0
  }
}

///|
impl @runtime_abi.BundlePort for MinApp with fn flush(_) {
  0
}

///|
impl @runtime_abi.BundlePort for MinApp with fn drain(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for MinApp with fn dispose(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for MinApp with fn close(_) {
  0
}
