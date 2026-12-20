///|
/// The window size every deterministic check runs at.
pub let check_width_pt : Int32 = 480

///|
pub let check_height_pt : Int32 = 400

///|
/// The digest `run_check` must produce on every host: the node tree, the visible text and the
/// NBAX v5 tree, none of which depends on the text shaper or the window system.
pub let expected_digest : String =
  #|[tree]
  #|Box
  #|  Text "NativeBit Signal"
  #|  Box
  #|    Text "Click me"
  #|  Text "Clicks: 1 · Picked syn-10"
  #|  Text "hi你"
  #|  Text ""
  #|  Box
  #|    Box
  #|      Box
  #|        Text "title 0"
  #|    Box
  #|      Box
  #|        Text "title 1"
  #|    Box
  #|      Box
  #|        Text "title 2"
  #|    Box
  #|      Box
  #|        Text "title 3"
  #|    Box
  #|      Box
  #|        Text "title 4"
  #|    Box
  #|      Box
  #|        Text "title 5"
  #|    Box
  #|      Box
  #|        Text "title 6"
  #|    Box
  #|      Box
  #|        Text "title 7"
  #|    Box
  #|      Box
  #|        Text "title 8"
  #|    Box
  #|      Box
  #|        Text "title 9"
  #|    Box
  #|      Box
  #|        Text "title 10"
  #|    Box
  #|      Box
  #|        Text "title 11"
  #|    Box
  #|      Box
  #|        Text "title 12"
  #|    Box
  #|      Box
  #|        Text "title 13"
  #|    Box
  #|      Box
  #|        Text "title 14"
  #|    Box
  #|      Box
  #|        Text "title 15"
  #|    Box
  #|      Box
  #|        Text "title 16"
  #|    Box
  #|      Box
  #|        Text "title 17"
  #|    Box
  #|      Box
  #|        Text "title 18"
  #|    Box
  #|      Box
  #|        Text "title 19"
  #|    Box
  #|      Box
  #|        Text "title 20"
  #|    Box
  #|      Box
  #|        Text "title 21"
  #|    Box
  #|      Box
  #|        Text "title 22"
  #|    Box
  #|      Box
  #|        Text "title 23"
  #|    Box
  #|      Box
  #|        Text "title 24"
  #|    Box
  #|      Box
  #|        Text "title 25"
  #|    Box
  #|      Box
  #|        Text "title 26"
  #|[visible]
  #|NativeBit Signal
  #|Click me
  #|Clicks: 1 · Picked syn-10
  #|hi你
  #|title 10
  #|title 11
  #|title 12
  #|title 13
  #|title 14
  #|title 15
  #|title 16
  #|[nbax]
  #|focused=6 nodes=61
  #|0 parent=-1 role=1 flags=1 label="" value="" sel=0,0 row=-1/0
  #|1 parent=0 role=5 flags=1 label="NativeBit Signal" value="" sel=0,0 row=-1/0
  #|2 parent=0 role=2 flags=5 label="Click me" value="" sel=0,0 row=-1/0
  #|3 parent=2 role=5 flags=1 label="Click me" value="" sel=0,0 row=-1/0
  #|4 parent=0 role=5 flags=1 label="Clicks: 1 · Picked syn-10" value="" sel=0,0 row=-1/0
  #|5 parent=0 role=3 flags=25 label="Name" value="hi你" sel=3,0 row=-1/0
  #|6 parent=0 role=6 flags=3 label="" value="" sel=0,0 row=-1/1000
  #|7 parent=6 role=7 flags=5 label="title 0" value="" sel=0,0 row=0/1000
  #|8 parent=7 role=5 flags=1 label="title 0" value="" sel=0,0 row=-1/0
  #|9 parent=6 role=7 flags=5 label="title 1" value="" sel=0,0 row=1/1000
  #|10 parent=9 role=5 flags=1 label="title 1" value="" sel=0,0 row=-1/0
  #|11 parent=6 role=7 flags=5 label="title 2" value="" sel=0,0 row=2/1000
  #|12 parent=11 role=5 flags=1 label="title 2" value="" sel=0,0 row=-1/0
  #|13 parent=6 role=7 flags=5 label="title 3" value="" sel=0,0 row=3/1000
  #|14 parent=13 role=5 flags=1 label="title 3" value="" sel=0,0 row=-1/0
  #|15 parent=6 role=7 flags=5 label="title 4" value="" sel=0,0 row=4/1000
  #|16 parent=15 role=5 flags=1 label="title 4" value="" sel=0,0 row=-1/0
  #|17 parent=6 role=7 flags=5 label="title 5" value="" sel=0,0 row=5/1000
  #|18 parent=17 role=5 flags=1 label="title 5" value="" sel=0,0 row=-1/0
  #|19 parent=6 role=7 flags=5 label="title 6" value="" sel=0,0 row=6/1000
  #|20 parent=19 role=5 flags=1 label="title 6" value="" sel=0,0 row=-1/0
  #|21 parent=6 role=7 flags=5 label="title 7" value="" sel=0,0 row=7/1000
  #|22 parent=21 role=5 flags=1 label="title 7" value="" sel=0,0 row=-1/0
  #|23 parent=6 role=7 flags=5 label="title 8" value="" sel=0,0 row=8/1000
  #|24 parent=23 role=5 flags=1 label="title 8" value="" sel=0,0 row=-1/0
  #|25 parent=6 role=7 flags=5 label="title 9" value="" sel=0,0 row=9/1000
  #|26 parent=25 role=5 flags=1 label="title 9" value="" sel=0,0 row=-1/0
  #|27 parent=6 role=7 flags=5 label="title 10" value="" sel=0,0 row=10/1000
  #|28 parent=27 role=5 flags=1 label="title 10" value="" sel=0,0 row=-1/0
  #|29 parent=6 role=7 flags=5 label="title 11" value="" sel=0,0 row=11/1000
  #|30 parent=29 role=5 flags=1 label="title 11" value="" sel=0,0 row=-1/0
  #|31 parent=6 role=7 flags=5 label="title 12" value="" sel=0,0 row=12/1000
  #|32 parent=31 role=5 flags=1 label="title 12" value="" sel=0,0 row=-1/0
  #|33 parent=6 role=7 flags=5 label="title 13" value="" sel=0,0 row=13/1000
  #|34 parent=33 role=5 flags=1 label="title 13" value="" sel=0,0 row=-1/0
  #|35 parent=6 role=7 flags=5 label="title 14" value="" sel=0,0 row=14/1000
  #|36 parent=35 role=5 flags=1 label="title 14" value="" sel=0,0 row=-1/0
  #|37 parent=6 role=7 flags=5 label="title 15" value="" sel=0,0 row=15/1000
  #|38 parent=37 role=5 flags=1 label="title 15" value="" sel=0,0 row=-1/0
  #|39 parent=6 role=7 flags=5 label="title 16" value="" sel=0,0 row=16/1000
  #|40 parent=39 role=5 flags=1 label="title 16" value="" sel=0,0 row=-1/0
  #|41 parent=6 role=7 flags=5 label="title 17" value="" sel=0,0 row=17/1000
  #|42 parent=41 role=5 flags=1 label="title 17" value="" sel=0,0 row=-1/0
  #|43 parent=6 role=7 flags=5 label="title 18" value="" sel=0,0 row=18/1000
  #|44 parent=43 role=5 flags=1 label="title 18" value="" sel=0,0 row=-1/0
  #|45 parent=6 role=7 flags=5 label="title 19" value="" sel=0,0 row=19/1000
  #|46 parent=45 role=5 flags=1 label="title 19" value="" sel=0,0 row=-1/0
  #|47 parent=6 role=7 flags=5 label="title 20" value="" sel=0,0 row=20/1000
  #|48 parent=47 role=5 flags=1 label="title 20" value="" sel=0,0 row=-1/0
  #|49 parent=6 role=7 flags=5 label="title 21" value="" sel=0,0 row=21/1000
  #|50 parent=49 role=5 flags=1 label="title 21" value="" sel=0,0 row=-1/0
  #|51 parent=6 role=7 flags=5 label="title 22" value="" sel=0,0 row=22/1000
  #|52 parent=51 role=5 flags=1 label="title 22" value="" sel=0,0 row=-1/0
  #|53 parent=6 role=7 flags=5 label="title 23" value="" sel=0,0 row=23/1000
  #|54 parent=53 role=5 flags=1 label="title 23" value="" sel=0,0 row=-1/0
  #|55 parent=6 role=7 flags=5 label="title 24" value="" sel=0,0 row=24/1000
  #|56 parent=55 role=5 flags=1 label="title 24" value="" sel=0,0 row=-1/0
  #|57 parent=6 role=7 flags=5 label="title 25" value="" sel=0,0 row=25/1000
  #|58 parent=57 role=5 flags=1 label="title 25" value="" sel=0,0 row=-1/0
  #|59 parent=6 role=7 flags=5 label="title 26" value="" sel=0,0 row=26/1000
  #|60 parent=59 role=5 flags=1 label="title 26" value="" sel=0,0 row=-1/0
  #|

///|
/// A window port for the deterministic check. It forwards to the real window, but reports an
/// assistive client so the NBAX v5 tree is published after every accepted frame, and keeps a
/// synthetic clock (one second per read) so publish pacing never depends on wall time.
pub struct CheckPort {
  priv inner : &@signal_host.SignalWindowPort
  priv mut now : UInt64
  priv mut last_ax : FixedArray[Byte]?
  priv mut ax_published : Int32
  priv mut ax_refused : Int32
}

///|
pub fn CheckPort::new(inner : &@signal_host.SignalWindowPort) -> CheckPort {
  { inner, now: 0UL, last_ax: None, ax_published: 0, ax_refused: 0, }
}

///|
/// The last NBAX v5 packet the window took.
pub fn CheckPort::last_ax(self : CheckPort) -> FixedArray[Byte]? {
  self.last_ax
}

///|
pub impl @signal_host.SignalWindowPort for CheckPort with fn submit(self, bytes) {
  self.inner.submit(bytes)
}

///|
pub impl @signal_host.SignalWindowPort for CheckPort with fn sync_ime_model(
  self,
  active,
  session,
  seq,
  text,
  sel_start,
  sel_len,
  marked_start,
  marked_len,
) {
  self.inner.sync_ime_model(
    active, session, seq, text, sel_start, sel_len, marked_start, marked_len,
  )
}

///|
pub impl @signal_host.SignalWindowPort for CheckPort with fn sync_ime_geometry(
  self,
  session,
  caret,
  rect,
) {
  self.inner.sync_ime_geometry(session, caret, rect)
}

///|
pub impl @signal_host.SignalWindowPort for CheckPort with fn discard_ime(
  self,
  session,
) {
  self.inner.discard_ime(session)
}

///|
pub impl @signal_host.SignalWindowPort for CheckPort with fn write_clipboard(
  self,
  text,
) {
  self.inner.write_clipboard(text)
}

///|
pub impl @signal_host.SignalWindowPort for CheckPort with fn read_clipboard(
  self,
) {
  self.inner.read_clipboard()
}

///|
pub impl @signal_host.SignalWindowPort for CheckPort with fn ax_active(_) {
  true
}

///|
pub impl @signal_host.SignalWindowPort for CheckPort with fn ax_expire(_, _) {
  false
}

///|
pub impl @signal_host.SignalWindowPort for CheckPort with fn now_ns(self) {
  self.now = self.now + 1_000_000_000UL
  self.now
}

///|
pub impl @signal_host.SignalWindowPort for CheckPort with fn publish_ax(
  self,
  bytes,
  rev,
) {
  let ok = self.inner.publish_ax(bytes, rev)
  if ok {
    self.last_ax = Some(bytes)
    self.ax_published = self.ax_published + 1
  } else {
    self.ax_refused = self.ax_refused + 1
  }
  ok
}

///|
/// What a passing check saw. `digest` holds no geometry, so it is the same on every host.
pub struct CheckReport {
  digest : String
  frames : Int32
  ax_published : Int32
  ax_refused : Int32
}

///|
pub fn CheckReport::digest(self : CheckReport) -> String {
  self.digest
}

///|
pub fn CheckReport::summary(self : CheckReport) -> String {
  "frames=\{self.frames} ax_published=\{self.ax_published} ax_refused=\{self.ax_refused}"
}

///|
/// Text typed by the default `type_text`: one key per character, as a window interpreting keys
/// for the focused field delivers them without a composition.
pub fn typed_keys(session : UInt32, text : String) -> Array[@engine.HostEvent] {
  let out : Array[@engine.HostEvent] = []
  for ch in text {
    let s = ch.to_string()
    out.push(
      Key(1U, 0UL, 0U, 0U, Down, false, false, session, 0UL, s, [
        InsertText(-1, 0, s),
      ]),
    )
  }
  out
}

///|
fn ime_events(
  session : UInt32,
  interps : Array[@engine.KeyInterp],
) -> Array[@engine.HostEvent] {
  [Key(1U, 0UL, 0U, 0U, Down, true, false, session, 0UL, "", interps)]
}

///|
/// Whether the packet publishes the empty name field invalid with its error message: the
/// NBAX v5 semantics a host's accessibility bridge must accept.
fn invalid_with_error(ax : FixedArray[Byte]) -> Bool {
  guard @host.decode_nbax_v5(ax) is Ok(p) else { return false }
  for i, n in p.nodes {
    if n.role is TextField && (n.flags & @host.ax_node_flag_invalid) != 0U {
      return p.nodes.iter().any(e => e.role is ErrorMessage && e.row_index == i)
    }
  }
  false
}

///|
/// How many `Retry` results one settle tolerates. Each is followed by the host's `idle`.
let max_retries : Int32 = 300

///|
/// Steps until no frame is wanted. A `Retry` (the window had no drawable yet) is the host's
/// backpressure, not a failure: as in `run_signal`, the host waits through `idle` and the same
/// frame is sent again until it is accepted.
fn[T : @engine.TextLayoutPort] settle(
  sig : @signal_host.SignalHost,
  shaper : T,
  idle : () -> Unit raise,
  what : String,
  retrying~ : Bool = false,
) -> Int32 raise {
  let mut steps = 0
  let mut retries = 0
  let mut retrying = retrying
  while (retrying || sig.needs_frame()) && steps < 16 {
    if retrying {
      retries = retries + 1
      guard retries <= max_retries else {
        fail("signal_min check: \{what}: the window kept asking to retry")
      }
      idle()
    }
    let code = sig.step(shaper)
    retrying = code == 1
    guard code == 0 || code == 1 || code == -2 else {
      fail("signal_min check: \{what}: step returned \{code}")
    }
    if !retrying {
      steps = steps + 1
    }
  }
  guard !retrying && !sig.needs_frame() else {
    fail("signal_min check: \{what}: never settled")
  }
  steps
}

///|
fn center(scene : @engine.Scene, key : UInt64) -> (Float, Float) raise {
  guard scene.abs_rect(scene.find_by_key(key)) is Some(r) else {
    fail("signal_min check: no node with key \{key}")
  }
  (r.x + r.w / 2.0, r.y + r.h / 2.0)
}

///|
fn click(sig : @signal_host.SignalHost, x : Float, y : Float) -> Unit {
  sig.handle_events([
    Pointer(1U, 0UL, 1U, Down, Primary, 0U, x, y),
    Pointer(1U, 0UL, 1U, Up, Primary, 0U, x, y),
  ])
}

///|
/// The check both desktop hosts run: first frame, a button click, typing, an IME composition
/// committed into the field, a list scroll and row pick, the NBAX v5 tree, and closing the
/// window. `type_text` delivers keyboard text (defaults to `typed_keys` through the host's
/// event path); `composed` runs while the field holds the marked text "ni". `idle` waits for
/// the window after it asks to retry a frame, handing the host's pending events to `sig`.
pub fn[T : @engine.TextLayoutPort] run_check(
  app : MinApp,
  sig : @signal_host.SignalHost,
  port : CheckPort,
  shaper : T,
  type_text? : (String) -> Unit raise,
  composed? : () -> Unit raise,
  idle? : () -> Unit raise,
) -> CheckReport raise {
  let d = app.host().driver()
  let idle : () -> Unit raise = match idle {
    Some(f) => f
    None => () => ()
  }
  let type_text = match type_text {
    Some(f) => f
    None => text => sig.handle_events(typed_keys(d.ime_session(), text))
  }
  let first = sig.step(shaper)
  guard first == 0 || first == 1 else {
    fail("signal_min check: first frame returned \{first}")
  }
  settle(sig, shaper, idle, "first frame", retrying=first == 1) |> ignore
  guard sig.stat(0) >= 1 else {
    fail("signal_min check: no frame was accepted")
  }
  guard port.last_ax is Some(first_ax) && invalid_with_error(first_ax) else {
    fail(
      "signal_min check: the first NBAX packet lacks the invalid field and its error message",
    )
  }
  let scene = d.scene()
  let (bx, by) = center(scene, key_button)
  click(sig, bx, by)
  settle(sig, shaper, idle, "click") |> ignore
  guard app.clicks() == 1 else {
    fail("signal_min check: clicks \{app.clicks()} after one click")
  }
  let (fx, fy) = center(scene, key_field)
  click(sig, fx, fy)
  settle(sig, shaper, idle, "focus") |> ignore
  guard scene.focused_id() == scene.find_by_key(key_field) else {
    fail("signal_min check: the field did not take focus")
  }
  type_text("hi")
  settle(sig, shaper, idle, "typing") |> ignore
  guard app.text() == "hi" else {
    fail("signal_min check: typed \"\{app.text()}\", wanted \"hi\"")
  }
  let session = d.ime_session()
  sig.handle_events(ime_events(session, [SetMarkedText(-1, 0, 1, 0, "n", [])]))
  settle(sig, shaper, idle, "marked n") |> ignore
  sig.handle_events(ime_events(session, [SetMarkedText(-1, 0, 2, 0, "ni", [])]))
  settle(sig, shaper, idle, "marked ni") |> ignore
  guard app.marked() == "ni" else {
    fail("signal_min check: marked \"\{app.marked()}\", wanted \"ni\"")
  }
  if composed is Some(f) {
    f()
  }
  sig.handle_events(ime_events(session, [InsertText(-1, 0, "你")]))
  settle(sig, shaper, idle, "commit") |> ignore
  guard app.text() == "hi你" && app.marked() == "" else {
    fail(
      "signal_min check: committed \"\{app.text()}\" marked \"\{app.marked()}\"",
    )
  }
  let list = scene.find_by_key(key_list)
  guard scene.abs_rect(list) is Some(lr) else {
    fail("signal_min check: no list")
  }
  let (lx, ly) = (lr.x + 8.0, lr.y + 8.0)
  let rows : Float = 10.0
  sig.handle_events([
    Scroll(
      1U,
      0UL,
      None,
      None,
      true,
      0U,
      lx,
      ly,
      0.0,
      rows * Float::from_double(row_height_pt),
    ),
  ])
  settle(sig, shaper, idle, "scroll") |> ignore
  click(sig, lx, ly)
  settle(sig, shaper, idle, "pick") |> ignore
  guard app.picked() == "syn-10" else {
    fail("signal_min check: picked \"\{app.picked()}\", wanted \"syn-10\"")
  }
  guard port.last_ax is Some(ax) else {
    fail("signal_min check: no NBAX packet was published")
  }
  guard port.ax_refused == 0 else {
    fail("signal_min check: the window refused \{port.ax_refused} NBAX packets")
  }
  let digest = check_digest(d, ax)
  sig.handle_events([Signal(1U, 0UL, CloseRequested)])
  guard sig.exit_requested() else {
    fail("signal_min check: the close request was ignored")
  }
  {
    digest,
    frames: sig.stat(0),
    ax_published: port.ax_published,
    ax_refused: port.ax_refused,
  }
}

///|
fn escape(s : String) -> String {
  let buf = StringBuilder()
  for ch in s {
    match ch {
      '\\' => buf.write_string("\\\\")
      '"' => buf.write_string("\\\"")
      '\n' => buf.write_string("\\n")
      _ => buf.write_char(ch)
    }
  }
  buf.to_string()
}

///|
fn overlap(a : @nb.Rect, b : @nb.Rect) -> @nb.Rect? {
  let x0 = if a.x > b.x { a.x } else { b.x }
  let y0 = if a.y > b.y { a.y } else { b.y }
  let x1 = if a.x + a.w < b.x + b.w { a.x + a.w } else { b.x + b.w }
  let y1 = if a.y + a.h < b.y + b.h { a.y + a.h } else { b.y + b.h }
  // Half a point of slack: hosts round geometry differently, and a row that only touches a
  // clip edge is not visible on any of them.
  if x1 - x0 > 0.5 && y1 - y0 > 0.5 {
    Some({ x: x0, y: y0, w: x1 - x0, h: y1 - y0, })
  } else {
    None
  }
}

///|
fn walk(
  d : @signal.SceneDriver,
  id : @engine.StableId,
  depth : Int32,
  clip : @nb.Rect?,
  tree : StringBuilder,
  visible : StringBuilder,
) -> Unit {
  // `set_hidden` only withdraws input and AX; a hidden node is still drawn, so it stays in the
  // tree and its text counts as visible.
  let scene = d.scene()
  for _ in 0..<depth {
    tree.write_string("  ")
  }
  let rect = scene.abs_rect(id)
  let shown = match (clip, rect) {
    (Some(c), Some(r)) => overlap(c, r)
    _ => None
  }
  match scene.text_of(id) {
    Some((text, _)) => {
      tree.write_string("Text \"\{escape(text)}\"\n")
      if shown is Some(_) && !text.is_empty() {
        visible.write_string("\{escape(text)}\n")
      }
    }
    None => tree.write_string("Box\n")
  }
  let inner = match scene.overflow_of(id) {
    Some(Clip) => shown
    _ => clip
  }
  for child in scene.children_ids(id) {
    walk(d, child, depth + 1, inner, tree, visible)
  }
}

///|
/// The host-independent state of a settled app: its node tree, the text a user can see, and
/// the NBAX v5 tree the window took, all without geometry or ids.
pub fn check_digest(d : @signal.SceneDriver, ax : FixedArray[Byte]) -> String {
  let tree = StringBuilder()
  let visible = StringBuilder()
  let (vw, vh) = d.viewport()
  let scene = d.scene()
  walk(
    d,
    scene.root_id(),
    0,
    Some({ x: 0.0, y: 0.0, w: vw, h: vh, }),
    tree,
    visible,
  )
  let out = StringBuilder()
  out.write_string("[tree]\n")
  out.write_string(tree.to_string())
  out.write_string("[visible]\n")
  out.write_string(visible.to_string())
  out.write_string("[nbax]\n")
  match @host.decode_nbax_v5(ax) {
    Ok(p) => {
      out.write_string("focused=\{p.focused_idx} nodes=\{p.nodes.length()}\n")
      for i, n in p.nodes {
        out.write_string(
          "\{i} parent=\{n.parent_idx} role=\{n.role.to_u32()} flags=\{n.flags} label=\"\{escape(n.label)}\" value=\"\{escape(n.inline_value)}\" sel=\{n.sel_start},\{n.sel_len} row=\{n.row_index}/\{n.row_count}\n",
        )
      }
    }
    Err(e) => out.write_string("undecodable: \{e}\n")
  }
  out.to_string()
}
