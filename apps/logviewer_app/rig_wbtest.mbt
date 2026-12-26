///|
/// Drives one Log viewer through its `RuntimeHost` with a deterministic shaper, the way a
/// desktop or Web host does: queued input is dispatched, then a frame is flushed.
priv struct Rig {
  app : LogViewer
  shaper : @engine.DeterministicMetricsShaper
  mut w : Float
  mut h : Float
  /// Every text the app asked the host to copy, with the callback that completes it.
  copies : Array[(String, (@signal.ClipboardResult) -> Unit)]
}

///|
fn rig(w~ : Float = 1060.0, h~ : Float = 720.0) -> Rig raise {
  let app = LogViewer::load(platform="test", width=w, height=h)
  let r : Rig = {
    app,
    shaper: @engine.DeterministicMetricsShaper::new(),
    w,
    h,
    copies: [],
  }
  r.driver().set_primary_mod(@engine.mod_ctrl)
  r
  .driver()
  .set_clipboard_writer(Some((text, done) => r.copies.push((text, done))))
  assert_eq(app.host().mount(), 0)
  r.frame()
  r
}

///|
fn Rig::driver(self : Rig) -> @signal.SceneDriver {
  self.app.host().driver()
}

///|
fn Rig::scene(self : Rig) -> @engine.Scene {
  self.driver().scene()
}

///|
fn Rig::state(self : Rig) -> State {
  self.app.state.unwrap()
}

///|
/// One host step: dispatch queued input, then flush a frame that `submit` answers.
fn Rig::step(
  self : Rig,
  submit~ : (FixedArray[Byte]) -> @engine.SubmitResult = _ => Accepted,
) -> @runtime_abi.FlushOutcome {
  self.app.host().dispatch_pending() |> ignore
  self.app
  .host()
  .flush(self.shaper, submit~, viewport_w=self.w, viewport_h=self.h)
}

///|
/// Steps until the page stops changing.
fn Rig::frame(self : Rig) -> Unit {
  for i in 0..<8 {
    self.step() |> ignore
    if i > 0 && !self.driver().needs_frame() {
      break
    }
  }
}

///|
fn Rig::resize(self : Rig, w : Float, h : Float) -> Unit {
  self.w = w
  self.h = h
  self.frame()
}

///|
fn Rig::press(
  self : Rig,
  code : UInt32,
  mods~ : UInt32 = 0U,
) -> @signal.KeyTier {
  let t = self.driver().push_key(@signal.KeyInput::key(code, mods~))
  self.frame()
  t
}

///|
fn Rig::push_click(self : Rig, rec : Rec) -> Unit {
  let x = rec.x + rec.w / 2.0
  let y = rec.y + rec.h / 2.0
  self.driver().push_pointer(x, y, Down)
  self.driver().push_pointer(x, y, Up)
}

///|
fn Rig::click(self : Rig, rec : Rec) -> Unit {
  self.push_click(rec)
  self.frame()
}

///|
fn Rig::click_node(self : Rig, role : UInt32, label : String) -> Unit raise {
  self.click(self.node(role, label))
}

///|
/// Types `text` into the focused field as one IME commit, replacing what it held.
fn Rig::type_text(self : Rig, text : String) -> Unit raise {
  let d = self.driver()
  let held = self.state().input.text().length()
  assert_true(
    d.push_ime_commit(
      text,
      session=d.ime_session(),
      replace_start=0,
      replace_len=held,
    ),
  )
  self.frame()
}

///|
/// Replaces the search text by clicking the field and committing `text`; nothing is searched.
fn Rig::replace_search(self : Rig, text : String) -> Unit raise {
  self.click_node(role_text_field, "Search logs")
  self.type_text(text)
}

///|
priv struct Rec {
  packed : UInt64
  role : UInt32
  flags : UInt32
  label : String
  value : String
  row_index : Int32
  row_count : Int32
  x : Float
  y : Float
  w : Float
  h : Float
}

///|
fn u32(b : FixedArray[Byte], off : Int32) -> UInt32 {
  b[off].to_uint() |
  (b[off + 1].to_uint() << 8) |
  (b[off + 2].to_uint() << 16) |
  (b[off + 3].to_uint() << 24)
}

///|
fn i32(b : FixedArray[Byte], off : Int32) -> Int32 {
  u32(b, off).reinterpret_as_int()
}

///|
fn utf16(b : FixedArray[Byte], off : Int32, cu : Int32) -> String {
  let sb = StringBuilder()
  for i in 0..<cu {
    let lo = b[off + 2 * i].to_int()
    let hi = b[off + 2 * i + 1].to_int()
    sb.write_char(Int32::unsafe_to_char(lo | (hi << 8)))
  }
  sb.to_string()
}

///|
/// The NBAX v5 tree the host would publish now, with each node's on-screen rect.
fn Rig::ax(self : Rig) -> Array[Rec] {
  let b = self.driver().encode_ax_packet_v7(1U).unwrap()
  let n = i32(b, 16)
  let pool = i32(b, 20)
  let out = []
  for i in 0..<n {
    let r = 32 + i * 72
    let id : @engine.StableId = {
      idx: u32(b, r).reinterpret_as_int(),
      gen: u32(b, r + 4),
    }
    let rect = self
      .scene()
      .abs_rect(id)
      .unwrap_or(@nb.Rect::new(0.0, 0.0, 0.0, 0.0))
    out.push({
      packed: u32(b, r).to_uint64() | (u32(b, r + 4).to_uint64() << 32),
      role: u32(b, r + 12),
      x: rect.x,
      y: rect.y,
      w: rect.w,
      h: rect.h,
      label: utf16(b, pool + i32(b, r + 32), i32(b, r + 36)),
      value: utf16(b, pool + i32(b, r + 40), i32(b, r + 44)),
      flags: u32(b, r + 56),
      row_index: if i32(b, r + 12) == 7 {
        i32(b, r + 60) - 1
      } else {
        i32(b, r + 60)
      },
      row_count: i32(b, r + 64),
    })
  }
  out
}

///|
fn Rig::node(self : Rig, role : UInt32, label : String) -> Rec raise {
  let matched = self.ax().filter(r => r.role == role && r.label == label)
  assert_eq(matched.length(), 1, msg="expected one AX node named \{label}")
  matched[0]
}

///|
fn Rig::has_node(self : Rig, role : UInt32, label : String) -> Bool {
  self.ax().any(r => r.role == role && r.label == label)
}

///|
fn Rig::focus_is(self : Rig, role : UInt32, label : String) -> Bool {
  let id = self.scene().focused_id()
  let pk = (id.gen.to_uint64() << 32) | id.idx.to_uint64()
  self.ax().any(r => r.packed == pk && r.role == role && r.label == label)
}

///|
/// The result count is the app's and the page's.
fn Rig::results(self : Rig, count : Int32) -> Unit raise {
  assert_eq(hit_count(self.state()), count)
  let unit = if count == 1 { "result" } else { "results" }
  let _ = self.node(role_static, "\{count} \{unit}")
}

///|
/// Line `id` is selected, named in the footer and drawn inside the list viewport.
fn Rig::visible_line(self : Rig, id : Int32) -> Unit raise {
  assert_eq(selected_id(self.state()), id)
  let _ = self.node(role_static, "Line \{id}")
  let row = self.node(role_row, ax_label(source(id)))
  let list = self.node(role_list, "Log entries")
  let center = row.y + row.h / 2.0
  assert_true(row.h > 0.0 && center >= list.y && center < list.y + list.h)
}

///|
/// What NBAX publishes for a label: at most 256 UTF-16 code units, never a split pair.
fn ax_label(text : String) -> String {
  let out = StringBuilder()
  let mut used = 0
  for ch in text {
    let cu = if ch.to_int() > 0xFFFF { 2 } else { 1 }
    if used + cu > 256 {
      break
    }
    out.write_char(ch)
    used = used + cu
  }
  out.to_string()
}

///|
fn Rig::scroll_y(self : Rig) -> Double {
  let scene = self.scene()
  let list = scene.find_unique_by_key(list_key)
  scene.scroll_offset_d(list).unwrap().1
}

///|
let role_button : UInt32 = 2U

///|
let role_text_field : UInt32 = 3U

///|
let role_static : UInt32 = 5U

///|
let role_list : UInt32 = 6U

///|
let role_row : UInt32 = 7U

///|
let f_enabled : UInt32 = 1U

///|
let f_focused : UInt32 = 2U
