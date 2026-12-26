///|
priv struct Fx {
  driver : @signal.SceneDriver
  ui : @widgets.Ui
  root : @signal.NodeHandle
  scope : @signal.Scope
}

///|
fn fx(
  w~ : Float = 480.0,
  h~ : Float = 640.0,
  palette~ : @widgets.Palette = @widgets.Palette::light(),
) -> Fx {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let root = driver
    .mount_root(
      1UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h)),
    )
    .unwrap()
  let scope = root.scope()
  { driver, ui: @widgets.Ui::new(driver, scope, palette~), root, scope, }
}

///|
fn Fx::frame(self : Fx) -> Unit raise {
  let out = self.driver.frame(@engine.DeterministicMetricsShaper::new())
  assert_true(out is (Staged(Accepted) | Unchanged))
}

///|
fn Fx::scene(self : Fx) -> @engine.Scene {
  self.driver.scene()
}

///|
fn Fx::click(self : Fx, node : @signal.NodeHandle) -> Unit {
  let r = self.scene().abs_rect(node.id()).unwrap()
  self.driver.push_pointer(r.x + 3.0, r.y + 3.0, Down)
  self.driver.push_pointer(r.x + 3.0, r.y + 3.0, Up)
}

///|
fn Fx::press(self : Fx, code : UInt32, mods~ : UInt32 = 0U) -> @signal.KeyTier {
  self.driver.push_key(@signal.KeyInput::key(code, mods~))
}

///|
fn Fx::focused(self : Fx) -> @engine.StableId {
  self.scene().focused_id()
}

///|
fn Fx::is_focused(self : Fx, node : @signal.NodeHandle) -> Bool {
  self.focused() == node.id()
}

///|
fn ax_u32(b : FixedArray[Byte], off : Int32) -> UInt32 {
  b[off].to_uint() |
  (b[off + 1].to_uint() << 8) |
  (b[off + 2].to_uint() << 16) |
  (b[off + 3].to_uint() << 24)
}

///|
fn ax_i32(b : FixedArray[Byte], off : Int32) -> Int32 {
  ax_u32(b, off).reinterpret_as_int()
}

///|
fn ax_utf16(b : FixedArray[Byte], off : Int32, cu : Int32) -> String {
  let sb = StringBuilder()
  for i in 0..<cu {
    let lo = b[off + 2 * i].to_int()
    let hi = b[off + 2 * i + 1].to_int()
    sb.write_char(Int32::unsafe_to_char(lo | (hi << 8)))
  }
  sb.to_string()
}

///|
#derive(Eq)
priv struct AxView {
  row_count : Int32
  packed : UInt64
  parent_idx : Int32
  role : UInt32
  flags : UInt32
  label : String
  value : String
  row_index : Int32
}

///|
fn ax_view(b : FixedArray[Byte]) -> Array[AxView] {
  let n = ax_i32(b, 16)
  let pool = ax_i32(b, 20)
  let out = []
  for i in 0..<n {
    let r = 32 + i * 72
    out.push({
      packed: ax_u32(b, r).to_uint64() | (ax_u32(b, r + 4).to_uint64() << 32),
      parent_idx: ax_i32(b, r + 8),
      role: ax_u32(b, r + 12),
      flags: ax_u32(b, r + 56),
      label: ax_utf16(b, pool + ax_i32(b, r + 32), ax_i32(b, r + 36)),
      value: ax_utf16(b, pool + ax_i32(b, r + 40), ax_i32(b, r + 44)),
      row_index: ax_i32(b, r + 60),
      row_count: ax_i32(b, r + 64),
    })
  }
  out
}

///|
/// The AX records of the last accepted frame.
fn Fx::ax(self : Fx) -> Array[AxView] raise {
  self.frame()
  ax_view(self.driver.encode_ax_packet_v7(1U).unwrap())
}

///|
/// The record of `node`.
fn Fx::ax_of(self : Fx, node : @signal.NodeHandle) -> AxView raise {
  let id = self.scene().find_unique_by_key(node.key())
  let pk = (id.gen.to_uint64() << 32) | id.idx.to_uint64()
  for rec in self.ax() {
    if rec.packed == pk {
      return rec
    }
  }
  fail("no AX record for the node")
}

///|
let ax_enabled : UInt32 = 1U

///|
let ax_press : UInt32 = 4U

///|
let ax_settable : UInt32 = 8U

///|
let ax_checked : UInt32 = 64U

///|
let ax_expanded : UInt32 = 256U

///|
let ax_focusable : UInt32 = 512U

///|
let ax_active : UInt32 = 1024U

///|
let ax_invalid : UInt32 = 2048U

///|
/// Every bit of `bits` is set; a positive check names all the state it requires.
fn has(flags : UInt32, bits : UInt32) -> Bool {
  (flags & bits) == bits
}

///|
/// Some bit of `bits` is set; for a negative check that none may appear.
fn has_any(flags : UInt32, bits : UInt32) -> Bool {
  (flags & bits) != 0U
}

///|
fn Fx::on(self : Fx, key : UInt64) -> Bool {
  self.focused() == self.scene().find_unique_by_key(key)
}

///|
fn Fx::click_key(self : Fx, key : UInt64) -> Unit {
  let r = self.scene().abs_rect(self.scene().find_unique_by_key(key)).unwrap()
  self.driver.push_pointer(r.x + 3.0, r.y + 3.0, Down)
  self.driver.push_pointer(r.x + 3.0, r.y + 3.0, Up)
}

///|
fn Fx::ax_by_key(self : Fx, key : UInt64) -> AxView raise {
  let id = self.scene().find_unique_by_key(key)
  let pk = (id.gen.to_uint64() << 32) | id.idx.to_uint64()
  for rec in self.ax() {
    if rec.packed == pk {
      return rec
    }
  }
  fail("no AX record for key \{key}")
}

///|
fn UInt32::has_bit(self : UInt32, bit : UInt32) -> Bool {
  has(self, bit)
}

///|
fn part_key_of(key : UInt64, k : UInt64) -> UInt64 {
  @widgets.part_key(key, k)
}

///|
let ax_selected : UInt32 = 128U

///|
fn Fx::step_key(self : Fx, code : UInt32) -> Unit raise {
  self.press(code) |> ignore
  self.frame()
}

///|
fn Fx::key_rect(self : Fx, key : UInt64) -> @nb.Rect {
  self.scene().abs_rect(self.scene().find_unique_by_key(key)).unwrap()
}
