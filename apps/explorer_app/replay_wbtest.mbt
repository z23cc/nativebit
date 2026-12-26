///|
priv struct Rig {
  app : Explorer
  shaper : @engine.DeterministicMetricsShaper
  w : Float
  h : Float
  scale : Float
}

///|
fn rig(
  w~ : Float = 1100.0,
  h~ : Float = 740.0,
  initial? : State,
  now_ms? : () -> Double,
  copy? : (String, (@signal.ClipboardResult) -> Unit) -> Unit,
) -> Rig raise {
  let app = Explorer::load(
    platform="test",
    width=w,
    height=h,
    initial?,
    now_ms?,
  )
  let r : Rig = {
    app,
    shaper: @engine.DeterministicMetricsShaper::new(),
    w,
    h,
    scale: 1.0,
  }
  r.driver().set_primary_mod(@engine.mod_ctrl)
  r.driver().set_clipboard_writer(copy)
  assert_eq(app.host().mount(), 0)
  r.tick(settle=true)
  r
}

///|
fn Rig::driver(self : Rig) -> @signal.SceneDriver {
  self.app.host().driver()
}

///|
fn Rig::press(self : Rig, code : UInt32, mods~ : UInt32 = 0U) -> Unit raise {
  self.driver().push_key(@signal.KeyInput::key(code, mods~)) |> ignore
  self.tick(settle=true)
}

///|
fn Rig::s(self : Rig) -> State {
  self.app.st().state.peek()
}

///|
fn Explorer::st(self : Explorer) -> Store {
  self.store.unwrap()
}

///|
/// One host frame, so inspecting a pending job never advances it.
fn Rig::tick(self : Rig, settle~ : Bool = false) -> Unit raise {
  for _ in 0..<9 {
    self.app.host().dispatch_pending() |> ignore
    let outcome = self.app
      .host()
      .flush(
        self.shaper,
        viewport_w=self.w,
        viewport_h=self.h,
        scale=self.scale,
      )
    assert_true(outcome is Frame(Staged(Accepted) | Unchanged))
    if !settle || !self.driver().needs_frame() {
      return
    }
  }
  fail("Explorer did not settle")
}

///|
fn Rig::resize(
  self : Rig,
  width : Int32,
  height : Int32,
  scale : Float,
  settle~ : Bool = true,
) -> Rig raise {
  let w = Float::from_int(width) / scale
  let h = Float::from_int(height) / scale
  let resized = { ..self, w, h, scale, }
  self.driver().set_viewport(w, h)
  resized.tick(settle~)
  resized
}

///|
fn Rig::send(self : Rig, msg : Msg) -> Unit raise {
  assert_true(self.app.send(msg))
}

///|
fn Rig::click(
  self : Rig,
  node : AxNode,
  button~ : @engine.PointerButton = Primary,
  settle~ : Bool = true,
) -> Unit raise {
  let { x, y, w, h, } = node.rect
  assert_true(w > 0.0 && h > 0.0, msg="empty hit box for \{node.label}")
  self.driver().push_pointer(x + w / 2.0, y + h / 2.0, Down, button~)
  self.driver().push_pointer(x + w / 2.0, y + h / 2.0, Up, button~)
  self.tick(settle~)
}

///|
fn Rig::key(
  self : Rig,
  code : UInt32,
  modifiers~ : UInt32 = 0U,
  chars~ : String = "",
  interps~ : Array[@engine.KeyInterp] = [],
  settle~ : Bool = true,
) -> Unit raise {
  self
  .driver()
  .push_host_key(
    Window,
    code,
    modifiers,
    chars~,
    interps~,
    session=self.driver().ime_session(),
    ime=code == @engine.key_code_synthetic_ime,
  )
  self.tick(settle~)
}

///|
fn Rig::edit_search(
  self : Rig,
  text : String,
  settle~ : Bool = true,
) -> Unit raise {
  self.click(self.node(TextField, "Search files"), settle~)
  self.key(0U, modifiers=@engine.mod_ctrl, chars="a", settle~)
  self.key(
    @engine.key_code_synthetic_ime,
    interps=[InsertText(-1, 0, text)],
    settle~,
  )
  assert_eq(self.node(TextField, "Search files").value, text)
}

///|
fn Rig::search(self : Rig, text : String, settle~ : Bool = true) -> Unit raise {
  self.edit_search(text, settle~)
  self.click(self.node(Button, "Search"), settle~)
}

///|
priv struct AxNode {
  packed_id : UInt64
  parent_idx : Int32
  role : @signal.AxRole
  enabled : Bool
  rect : @nb.Rect
  label : String
  value : String
  row_index : Int32
  row_count : Int32
}

///|
fn ax_u32(b : FixedArray[Byte], off : Int32) -> UInt32 {
  b[off].to_uint() |
  (b[off + 1].to_uint() << 8) |
  (b[off + 2].to_uint() << 16) |
  (b[off + 3].to_uint() << 24)
}

///|
fn ax_text(b : FixedArray[Byte], off : Int32, count : Int32) -> String {
  let sb = StringBuilder()
  let unit = i => b[off + 2 * i].to_int() | (b[off + 2 * i + 1].to_int() << 8)
  let mut i = 0
  while i < count {
    let hi = unit(i)
    i += 1
    let cp = if hi >= 0xd800 && hi < 0xdc00 {
      let lo = unit(i)
      i += 1
      0x10000 + ((hi - 0xd800) << 10) + lo - 0xdc00
    } else {
      hi
    }
    sb.write_char(Int32::unsafe_to_char(cp))
  }
  sb.to_string()
}

///|
/// NBAX v7 stores the role and its checked, selected and active bits separately.
fn Rig::nodes(self : Rig) -> Array[AxNode] raise {
  let b = self.driver().encode_ax_packet_v7(1U).unwrap()
  assert_eq(ax_u32(b, 28) & 0x80000000U, 0U, msg="truncated AX tree")
  let pool = ax_u32(b, 20).reinterpret_as_int()
  let nodes = []
  for i in 0..<ax_u32(b, 16).reinterpret_as_int() {
    let base = 32 + 72 * i
    let word = off => ax_u32(b, base + off)
    let int = off => word(off).reinterpret_as_int()
    let float = off => Float::reinterpret_from_uint(word(off))
    let flags = word(56)
    let role : @signal.AxRole = match word(12) {
      1U => Group
      2U => Button
      3U => TextField
      5U => StaticText
      6U => List
      7U => Row
      8U => Menu
      9U => MenuItem
      14U => Switch((flags & 64U) != 0U)
      15U => TabList
      16U => Tab((flags & 128U) != 0U)
      17U => TabPanel
      19U => ListBox
      20U => ListOption((flags & 128U) != 0U, (flags & 1024U) != 0U)
      22U => Status
      27U => Disclosure((flags & 256U) != 0U)
      28U => Slider(Float::from_int(int(60)) / 10000.0)
      29U =>
        ProgressBar(
          if int(60) < 0 {
            None
          } else {
            Some(Float::from_int(int(60)) / 10000.0)
          },
        )
      30U => Separator
      34U => Heading(int(60))
      35U => Tree
      36U =>
        TreeItem({
          position: None,
          level: int(60),
          selected: (flags & 128U) != 0U,
          active: (flags & 1024U) != 0U,
          expanded: if (flags & 4096U) != 0U {
            Some((flags & 256U) != 0U)
          } else {
            None
          },
        })
      code => fail("unexpected Explorer AX role \{code}")
    }
    nodes.push(AxNode::{
      packed_id: word(0).to_uint64() | (word(4).to_uint64() << 32),
      parent_idx: int(8),
      role,
      enabled: (flags & 1U) != 0U,
      rect: @nb.Rect::new(float(16), float(20), float(24), float(28)),
      label: ax_text(b, pool + int(32), int(36)),
      value: ax_text(b, pool + int(40), int(44)),
      row_index: if int(12) == 7 {
        int(60) - 1
      } else {
        int(60)
      },
      row_count: int(64),
    })
  }
  nodes
}

///|
fn Rig::node(self : Rig, role : @signal.AxRole, label : String) -> AxNode raise {
  let matched = self.nodes().filter(r => r.role == role && r.label == label)
  assert_eq(matched.length(), 1, msg="expected one AX node named \{label}")
  matched[0]
}

///|
fn AxNode::id(self : AxNode) -> @engine.StableId {
  {
    idx: self.packed_id.to_uint().reinterpret_as_int(),
    gen: (self.packed_id >> 32).to_uint(),
  }
}

///|
fn Rig::hold(self : Rig, x : Float, y : Float) -> Unit raise {
  let scene = self.driver().scene()
  assert_true(
    scene.is_valid(scene.hit_test_accepted(x, y, require_action=true)),
  )
  self.driver().push_pointer(x, y, Down)
}

///|
/// Release over a replacement control. A fresh click can still act on it.
fn Rig::release_stale(self : Rig, x : Float, y : Float) -> Unit raise {
  let before = self.s()
  self.driver().push_pointer(x, y, Up)
  self.tick()
  let after = self.s()
  assert_committed_view(after, before)
  assert_eq(after.last_id, before.last_id)
  assert_eq(after.pending, before.pending)
  assert_eq(after.notice, before.notice)
}

///|
fn Rig::slider(self : Rig, label : String, value : String) -> AxNode raise {
  let matched = self
    .nodes()
    .filter(r => r.role is Slider(_) && r.label == label)
  assert_eq(matched.length(), 1)
  assert_eq(matched[0].value, value)
  matched[0]
}
