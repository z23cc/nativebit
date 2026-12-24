///|
priv struct Rig {
  g : Gallery
  shaper : @engine.DeterministicMetricsShaper
  w : Float
  h : Float
}

///|
fn rig(w~ : Float = 960.0, h~ : Float = 720.0) -> Rig raise {
  let g = Gallery::load(platform="test", width=w, height=h)
  let r : Rig = { g, shaper: @engine.DeterministicMetricsShaper::new(), w, h, }
  assert_eq(g.host().mount(), 0)
  r.frame()
  r
}

///|
fn Rig::driver(self : Rig) -> @signal.SceneDriver {
  self.g.host().driver()
}

///|
fn Rig::scene(self : Rig) -> @engine.Scene {
  self.driver().scene()
}

///|
/// Dispatches what input queued, then settles frames until the page stops changing.
fn Rig::frame(self : Rig) -> Unit {
  for i in 0..<6 {
    self.g.host().dispatch_pending() |> ignore
    let out = self.g
      .host()
      .flush(self.shaper, viewport_w=self.w, viewport_h=self.h)
    ignore(out)
    if i > 0 && !self.driver().needs_frame() {
      break
    }
  }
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
fn Rig::click(self : Rig, rec : Rec) -> Unit {
  let x = rec.x + rec.w / 2.0
  let y = rec.y + rec.h / 2.0
  self.driver().push_pointer(x, y, Down)
  self.driver().push_pointer(x, y, Up)
  self.frame()
}

///|
priv struct Rec {
  packed : UInt64
  parent_idx : Int32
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
fn Rig::ax(self : Rig) -> Array[Rec] {
  self.frame()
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
      parent_idx: i32(b, r + 8),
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
  ax_node(self.ax(), role, label)
}

///|
fn ax_node(nodes : Array[Rec], role : UInt32, label : String) -> Rec raise {
  let matched = nodes.filter(r => r.role == role && r.label == label)
  assert_eq(matched.length(), 1, msg="expected one AX node named \{label}")
  matched[0]
}

///|
fn Rig::has_node(self : Rig, role : UInt32, label : String) -> Bool {
  self.ax().filter(r => r.role == role && r.label == label).length() > 0
}

///|
fn Rig::focused(self : Rig) -> Rec? {
  let id = self.scene().focused_id()
  let pk = (id.gen.to_uint64() << 32) | id.idx.to_uint64()
  for r in self.ax() {
    if r.packed == pk {
      return Some(r)
    }
  }
  None
}

///|
fn Rig::focus_is(self : Rig, role : UInt32, label : String) -> Bool {
  match self.focused() {
    Some(r) => r.role == role && r.label == label
    None => false
  }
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
let role_checkbox : UInt32 = 11U

///|
let role_radio_group : UInt32 = 12U

///|
let role_radio : UInt32 = 13U

///|
let role_switch : UInt32 = 14U

///|
let role_tab_list : UInt32 = 15U

///|
let role_tab : UInt32 = 16U

///|
let role_tab_panel : UInt32 = 17U

///|
let role_combo : UInt32 = 18U

///|
let role_list_box : UInt32 = 19U

///|
let role_option : UInt32 = 20U

///|
/// Every bit of `bits` is set; a positive check names all the state it requires.
fn flag(r : Rec, bits : UInt32) -> Bool {
  (r.flags & bits) == bits
}

///|
let f_enabled : UInt32 = 1U

///|
let f_focused : UInt32 = 2U

///|
let f_press : UInt32 = 4U

///|
let f_settable : UInt32 = 8U

///|
let f_checked : UInt32 = 64U

///|
let f_selected : UInt32 = 128U

///|
let f_expanded : UInt32 = 256U

///|
let f_active : UInt32 = 1024U

///|
fn Rig::selected_tab(self : Rig, label : String) -> Rec raise {
  let recs = self.ax()
  let tabs = recs.filter(x => x.role == role_tab && flag(x, f_selected))
  assert_eq(tabs.length(), 1)
  let tab = tabs[0]
  assert_eq(tab.label, label)
  let groups = recs.filter(x => x.role == role_tab_list)
  assert_eq(groups.length(), 1)
  let sections = groups[0]
  assert_eq(sections.label, "Sections")
  assert_true(tab.parent_idx >= 0)
  assert_eq(recs[tab.parent_idx].packed, sections.packed)
  let panels = recs.filter(x => x.role == role_tab_panel)
  assert_eq(panels.length(), 1)
  assert_eq(panels[0].label, label)
  assert_true(panels[0].row_index >= 0)
  assert_eq(recs[panels[0].row_index].packed, tab.packed)
  tab
}

///|
fn Rig::time_zone(self : Rig, value : String, active? : String) -> Rec raise {
  let nodes = self.ax()
  let combo = ax_node(nodes, role_combo, "Time zone")
  assert_true(flag(combo, f_enabled | f_press))
  assert_false(flag(combo, f_settable))
  assert_eq(combo.value, value)
  assert_eq(flag(combo, f_expanded), active is Some(_))
  let lists = nodes.filter(n => n.role == role_list_box)
  let options = nodes.filter(n => n.role == role_option)
  match active {
    None => {
      assert_eq(lists.length(), 0)
      assert_eq(options.length(), 0)
    }
    Some(active) => {
      assert_true(flag(combo, f_focused))
      assert_eq(lists.length(), 1)
      let list = lists[0]
      assert_true(list.row_index >= 0)
      assert_eq(nodes[list.row_index].packed, combo.packed)
      assert_eq(options.map(o => o.label), [
        "London", "Paris", "Tokyo", "Sydney",
      ])
      for o in options {
        assert_true(o.parent_idx >= 0)
        assert_eq(nodes[o.parent_idx].packed, list.packed)
        assert_eq(flag(o, f_enabled), o.label != "Paris")
        assert_eq(flag(o, f_press), o.label != "Paris")
        assert_false(flag(o, f_focused))
        assert_eq(flag(o, f_selected), o.label == value)
        assert_eq(flag(o, f_active), o.label == active)
      }
    }
  }
  combo
}
