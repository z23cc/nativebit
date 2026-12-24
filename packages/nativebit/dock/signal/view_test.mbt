///|
priv struct DockHarness {
  driver : @sg.SceneDriver
  state : @sg.Signal[@signal.DockState]
  bounds : @nb.Rect
  palette : @widgets.Palette
}

///|
fn DockHarness::new(
  tree~ : @layout.DockNode = Split(
    "main",
    Horizontal,
    0.5,
    Tabs("left", ["one", "two"], Some("two")),
    Tabs("right", ["three"], Some("three")),
  ),
  pill_tabs~ : Bool = false,
  locked~ : () -> Bool = () => false,
  policy~ : (String) -> @signal.PanelPolicy = _ => {
    close: false,
    zoom: true,
    hidden: false,
  },
  on_close~ : (String) -> Bool = _ => true,
  narrow_at~ : Float = 0,
  setup? : (@sg.Scope) -> Unit,
  content? : (@widgets.Ui, @sg.Scope, @sg.NodeHandle, String) -> Unit,
  actions? : (@sg.Scope, @sg.NodeHandle, String) -> Unit,
  area? : () -> @nb.Rect,
  layered~ : Bool = false,
  screen_origin~ : () -> (Float, Float)? = () => None,
  on_tear_out? : (String, Float, Float) -> Unit,
) -> DockHarness raise {
  let bounds = @nb.Rect::new(0.0, 0.0, 480.0, 240.0)
  let driver = @sg.SceneDriver::new(
    @sg.Graph::new(),
    viewport_w=bounds.w,
    viewport_h=bounds.h,
  )
  let layout = @engine.LayoutStyle::default()
    .with_w(Pt(bounds.w))
    .with_h(Pt(bounds.h))
  let root = (if layered {
    driver.mount_layered_root(1UL, layout~)
  } else {
    driver.mount_root(1UL, layout~)
  }).unwrap()
  let sc = driver.root_scope()
  if setup is Some(f) {
    f(sc)
  }
  let palette = @widgets.Palette::dark()
  let ui = @widgets.Ui::new(driver, sc, palette~)
  let state = sc.signal(@signal.DockState::new(@layout.DockLayout::new(tree)))
  @signal.dock_view(
    ui,
    sc,
    root,
    2UL,
    state,
    area.unwrap_or(() => bounds),
    tab => tab,
    (child, parent, tab) => {
      if content is Some(f) {
        f(ui, child, parent, tab)
        return
      }
      let body = ui.surface(child, parent, layout={
        ..@engine.LayoutStyle::default(),
        flex_grow: 1.0,
      })
      body.bind_control_flags(() => @engine.ctrl_focusable)
      driver.set_ax_role(body, Some(Group)) |> ignore
      driver.set_ax_label(body, "body \{tab}") |> ignore
    },
    pill_tabs~,
    locked~,
    policy~,
    on_close~,
    narrow_at~,
    screen_origin~,
    on_tear_out?,
    actions?,
  )
  |> ignore
  let h = { driver, state, bounds, palette, }
  h.frame()
  h
}

///|
fn DockHarness::frame(self : DockHarness) -> Unit raise {
  let frame = self.driver.frame(@engine.DeterministicMetricsShaper::new())
  assert_true(frame is (Staged(_) | Unchanged))
}

///|
fn DockHarness::tree(self : DockHarness) -> @layout.DockNode {
  self.state.peek().layout().root()
}

///|
fn DockHarness::ratio(self : DockHarness) -> Double raise {
  guard self.tree() is Split("main", Horizontal, ratio, _, _) else {
    fail("expected the main split")
  }
  ratio
}

///|
priv struct DockAx {
  id : @engine.StableId
  packed : UInt64
  index : Int32
  owner_index : Int32
  rect : @nb.Rect
  enabled : Bool
  focused : Bool
  pressable : Bool
}

///|
/// Read just the NBAX v5 fields used here, without importing the host package.
fn DockHarness::ax(
  self : DockHarness,
  label : String,
  role : @sg.AxRole,
) -> DockAx raise {
  let bytes = self.driver.encode_ax_packet_v7(1U).unwrap()
  let word = (off : Int32) => {
    bytes[off].to_uint() |
    (bytes[off + 1].to_uint() << 8) |
    (bytes[off + 2].to_uint() << 16) |
    (bytes[off + 3].to_uint() << 24)
  }
  let pool = word(20).reinterpret_as_int()
  let matches = []
  for i in 0..<word(16).reinterpret_as_int() {
    let rec = 32 + 72 * i
    let flags = word(rec + 56)
    let actual : @sg.AxRole = match word(rec + 12) {
      27U => Disclosure((flags & 256U) != 0U)
      28U =>
        Slider(Float::from_int(word(rec + 60).reinterpret_as_int()) / 10000.0)
      1U => Group
      2U => Button
      15U => TabList
      16U => Tab((flags & 128U) != 0U)
      17U => TabPanel
      _ => continue
    }
    if actual != role {
      continue
    }
    let off = pool + word(rec + 32).reinterpret_as_int()
    if word(rec + 36).reinterpret_as_int() != label.length() {
      continue
    }
    let mut same = true
    for j in 0..<label.length() {
      let pos = off + j * 2
      if label[j].to_int() !=
        (bytes[pos].to_int() | (bytes[pos + 1].to_int() << 8)) {
        same = false
        break
      }
    }
    if !same {
      continue
    }
    let id : @engine.StableId = {
      idx: word(rec).reinterpret_as_int(),
      gen: word(rec + 4),
    }
    matches.push(DockAx::{
      id,
      packed: word(rec).to_uint64() | (id.gen.to_uint64() << 32),
      index: i,
      owner_index: word(rec + 60).reinterpret_as_int(),
      rect: @nb.Rect::new(
        Float::reinterpret_from_uint(word(rec + 16)),
        Float::reinterpret_from_uint(word(rec + 20)),
        Float::reinterpret_from_uint(word(rec + 24)),
        Float::reinterpret_from_uint(word(rec + 28)),
      ),
      enabled: (flags & 1U) != 0U,
      focused: (flags & 2U) != 0U,
      pressable: (flags & 4U) != 0U,
    })
  }
  assert_eq(matches.length(), 1, msg=label)
  matches[0]
}

///|
fn DockHarness::pointer(
  self : DockHarness,
  phase : @engine.PointerPhase,
  x : Float,
  y : Float,
) -> Unit raise {
  self.driver.push_pointer(x, y, phase)
  self.frame()
}

///|
fn DockHarness::key(self : DockHarness, key : UInt32) -> Unit raise {
  self.driver.push_key(@sg.KeyInput::key(key)) |> ignore
  self.frame()
}

///|
fn DockHarness::press(self : DockHarness, label : String) -> Unit raise {
  let button = self.ax(label, Button)
  assert_true(button.enabled && button.pressable, msg=label)
  assert_true(self.driver.push_ax_action_packed(1, button.packed), msg=label)
  self.frame()
}

///|
fn center(r : @nb.Rect) -> (Float, Float) {
  (r.x + r.w / 2.0, r.y + r.h / 2.0)
}

///|
test "cross-group drop inserts before the target and updates both active panels" {
  let h = DockHarness::new()
  let original = h.tree()
  let (x, y) = center(h.ax("two", Tab(true)).rect)
  let target = h.ax("three", Tab(true)).rect
  let tx = target.x + target.w / 4.0
  let ty = target.y + target.h / 2.0
  h.pointer(Down, x, y)
  h.pointer(Move, tx, ty)
  assert_eq(h.tree(), original)
  h.pointer(Up, tx, ty)
  assert_eq(
    h.tree(),
    Split(
      "main",
      Horizontal,
      0.5,
      Tabs("left", ["one"], Some("one")),
      Tabs("right", ["two", "three"], Some("two")),
    ),
  )
  assert_true(h.ax("one", Tab(true)).rect.x < h.ax("two", Tab(true)).rect.x)
  assert_true(h.ax("two", Tab(true)).rect.x < h.ax("three", Tab(false)).rect.x)
  let state = h.state.peek()
  for tab in ["one", "two"] {
    let body = h.ax("body \{tab}", Group).rect
    assert_eq(state.content_bounds(tab, h.bounds), Some(body))
    assert_eq(h.ax(tab, TabPanel).rect, body)
  }
  assert_eq(state.content_bounds("three", h.bounds), None)
  assert_eq(state.content_bounds("missing", h.bounds), None)
}

///|
test "divider supports AX focus, keyboard adjustment, AX press and disabled limits" {
  let h = DockHarness::new()
  let grip = h.ax("main pane divider", Slider(0.50))
  assert_true(h.driver.push_ax_action_packed(6, grip.packed))
  h.frame()
  assert_eq(h.ratio(), 0.55)
  assert_true(h.driver.push_ax_action_packed(8, grip.packed, position=0.5))
  h.frame()
  assert_eq(h.ratio(), 0.5)
  assert_true(h.driver.push_ax_action_packed(2, grip.packed))
  h.key(@engine.vk_right)
  assert_eq(h.ratio(), 0.55)
  assert_true(h.ax("main pane divider", Slider(0.55)).focused)
  h.press("Shrink first pane, main pane divider")
  assert_eq(h.ratio(), 0.5)
  h.key(@engine.vk_end)
  assert_eq(h.ratio(), 0.9)
  let grow = h.ax("Grow first pane, main pane divider", Button)
  assert_false(grow.enabled)
  assert_false(h.driver.push_ax_action_packed(1, grow.packed))
  h.key(@engine.vk_home)
  assert_eq(h.ratio(), 0.1)
  assert_false(h.ax("Shrink first pane, main pane divider", Button).enabled)
  h.key(@engine.vk_return)
  assert_eq(h.ratio(), 0.5)
  h.key(@engine.vk_left)
  assert_eq(h.ratio(), 0.45)
  h.press("Grow first pane, main pane divider")
  assert_eq(h.ratio(), 0.5)
}

///|
test "Escape restores a live divider drag and the following release is ignored" {
  let h = DockHarness::new()
  let grip = h.ax("main pane divider", Slider(0.50)).rect
  let (x, y) = center(grip)
  h.pointer(Down, x, y)
  h.pointer(Move, x + 50.0, y)
  assert_true(h.ratio() > 0.5)
  h.key(@engine.vk_escape)
  assert_eq(h.ratio(), 0.5)
  h.pointer(Up, x + 50.0, y)
  assert_eq(h.ratio(), 0.5)
  assert_eq(h.ax("main pane divider", Slider(0.50)).rect, grip)
}

///|
test "nested vertical split follows vertical keys and commits a drag without resizing its parent" {
  let h = DockHarness::new(
    tree=Split(
      "main",
      Horizontal,
      0.5,
      Tabs("left", ["one"], Some("one")),
      Split(
        "inner",
        Vertical,
        0.5,
        Tabs("top", ["two"], Some("two")),
        Tabs("bottom", ["three"], Some("three")),
      ),
    ),
  )
  let grip = h.ax("inner pane divider", Slider(0.50))
  assert_true(h.driver.push_ax_action_packed(6, grip.packed))
  h.frame()
  assert_true(h.ax("inner pane divider", Slider(0.55)).rect.y > grip.rect.y)
  assert_eq(h.ratio(), 0.5)
  assert_true(h.driver.push_ax_action_packed(8, grip.packed, position=0.5))
  h.frame()
  assert_eq(h.ratio(), 0.5)
  assert_true(h.driver.push_ax_action_packed(2, grip.packed))
  h.key(@engine.vk_down)
  let lower = h.ax("inner pane divider", Slider(0.55))
  assert_true(lower.rect.y > grip.rect.y && lower.focused)
  h.key(@engine.vk_up)
  assert_eq(h.ax("inner pane divider", Slider(0.50)).rect, grip.rect)
  let (x, y) = center(grip.rect)
  let dy = (h.bounds.h - grip.rect.h) / 4.0
  h.pointer(Down, x, y)
  h.pointer(Move, x + 30.0, y + 8.0)
  h.pointer(Up, x + 30.0, y + dy)
  assert_eq(h.ratio(), 0.5)
  assert_eq(h.ax("inner pane divider", Slider(0.75)).rect.y, grip.rect.y + dy)
  for tab in ["one", "two", "three"] {
    assert_eq(
      h.state.peek().content_bounds(tab, h.bounds),
      Some(h.ax(tab, TabPanel).rect),
    )
  }
}

///|
fn find_descendant(
  scene : @engine.Scene,
  root : @engine.StableId,
  matches : (@engine.StableId) -> Bool,
) -> @engine.StableId? {
  for child in scene.children_ids(root) {
    if matches(child) {
      return Some(child)
    }
    if find_descendant(scene, child, matches) is Some(id) {
      return Some(id)
    }
  }
  None
}

///|
fn DockHarness::drop_marker(
  self : DockHarness,
  root : @engine.StableId,
) -> @engine.StableId? {
  let scene = self.driver.scene()
  find_descendant(scene, root, id => {
    scene.resolved_paint(id) is Some(p) &&
    p.bg == self.palette.accent &&
    scene.abs_rect(id) is Some(r) &&
    r.h > r.w
  })
}

///|
test "drop indicator starts at five points, stays latched and clears on Escape" {
  let h = DockHarness::new()
  let original = h.tree()
  let (x, y) = center(h.ax("one", Tab(false)).rect)
  let target = h.ax("two", Tab(true))
  let scene = h.driver.scene()
  let marker = () => h.drop_marker(target.id)
  h.pointer(Down, x, y)
  h.pointer(Move, x + 4.0, y)
  assert_eq(marker(), None)
  h.pointer(Move, x + 5.0, y)
  let edge = scene.abs_rect(marker().unwrap()).unwrap()
  assert_eq(edge.x, target.rect.x)
  h.pointer(Move, x + 1.0, y)
  assert_true(marker() is Some(_))
  h.key(@engine.vk_escape)
  assert_eq(marker(), None)
  h.pointer(Up, target.rect.x + target.rect.w - 2.0, y)
  assert_eq(h.tree(), original)
}

///|
test "same-group drops count the insertion slot after removing the source" {
  let h = DockHarness::new(
    tree=Tabs("row", ["one", "two", "three"], Some("two")),
  )
  let (x, y) = center(h.ax("one", Tab(false)).rect)
  let third = h.ax("three", Tab(false)).rect
  h.pointer(Down, x, y)
  h.pointer(Move, third.x + 2.0, y)
  h.pointer(Up, third.x + 2.0, y)
  assert_eq(h.tree(), Tabs("row", ["two", "one", "three"], Some("one")))
  let first = h.ax("two", Tab(false)).rect
  let (x, y) = center(h.ax("three", Tab(false)).rect)
  h.pointer(Down, x, y)
  h.pointer(Move, first.x + 2.0, y)
  h.pointer(Up, first.x + 2.0, y)
  assert_eq(h.tree(), Tabs("row", ["three", "two", "one"], Some("three")))
}

///|
test "the empty group placeholder accepts a tab and prunes the vacated group" {
  let h = DockHarness::new(
    tree=Split(
      "main",
      Horizontal,
      0.5,
      Tabs("left", ["one"], Some("one")),
      Tabs("right", [], None),
    ),
  )
  let scene = h.driver.scene()
  let placeholder = (group : String) => {
    find_descendant(scene, scene.root_id(), id => {
      scene.text_of(id) is Some((text, _)) && text == "\{group} · No tabs"
    })
  }
  let (x, y) = center(h.ax("one", Tab(true)).rect)
  let (tx, ty) = center(scene.abs_rect(placeholder("right").unwrap()).unwrap())
  h.pointer(Down, x, y)
  h.pointer(Move, tx, ty)
  h.pointer(Up, tx, ty)
  assert_eq(h.tree(), Tabs("right", ["one"], Some("one")))
  assert_eq(placeholder("left"), None)
  assert_eq(placeholder("right"), None)
}

///|
test "toolbar moves the selected tab both ways in its row and between groups" {
  let h = DockHarness::new()
  let original = h.tree()
  assert_false(h.ax("Move two one position right", Button).enabled)
  assert_false(h.ax("Move two to previous group", Button).enabled)
  h.press("Move two one position left")
  assert_true(h.ax("two", Tab(true)).rect.x < h.ax("one", Tab(false)).rect.x)
  assert_false(h.ax("Move two one position left", Button).enabled)
  h.press("Move two one position right")
  assert_eq(h.tree(), original)
  h.press("Move two to right")
  assert_eq(
    h.tree(),
    Split(
      "main",
      Horizontal,
      0.5,
      Tabs("left", ["one"], Some("one")),
      Tabs("right", ["three", "two"], Some("two")),
    ),
  )
  assert_false(h.ax("Move two to next group", Button).enabled)
  h.press("Move two to left")
  assert_eq(h.tree(), original)
}

///|
test "sub-threshold clicks move the selected underline or pill and mount the new content" {
  for pill_tabs in [false, true] {
    let h = DockHarness::new(pill_tabs~)
    let scene = h.driver.scene()
    let selected_mark = (tab : DockAx) => {
      find_descendant(scene, tab.id, id => {
        guard scene.resolved_paint(id) is Some(p) &&
          scene.abs_rect(id) is Some(r) else {
          return false
        }
        if pill_tabs {
          p.bg == h.palette.bg_hover && p.radius.tl >= r.h / 2.0
        } else {
          p.bg == h.palette.accent && r.w > r.h && r.h == 2.0
        }
      })
    }
    let first = h.ax("one", Tab(false))
    let second = h.ax("two", Tab(true))
    assert_true(selected_mark(second) is Some(_))
    assert_eq(selected_mark(first), None)
    let (x, y) = center(first.rect)
    h.pointer(Down, x, y)
    h.pointer(Move, x + 4.0, y)
    h.pointer(Up, x + 4.0, y)
    assert_true(selected_mark(h.ax("one", Tab(true))) is Some(_))
    assert_eq(selected_mark(h.ax("two", Tab(false))), None)
    assert_eq(h.ax("body one", Group).rect, h.ax("one", TabPanel).rect)
    assert_eq(h.state.peek().content_bounds("two", h.bounds), None)
  }
}

///|
test "two Returns move the selected tab from third to first without losing toolbar focus" {
  let h = DockHarness::new(
    tree=Tabs("row", ["one", "two", "three"], Some("three")),
  )
  let label = "Move three one position left"
  let button = h.ax(label, Button)
  let body = h.ax("body three", Group)
  assert_true(h.driver.push_ax_action_packed(2, button.packed))
  h.key(@engine.vk_return)
  assert_eq(h.tree(), Tabs("row", ["one", "three", "two"], Some("three")))
  let moved = h.ax(label, Button)
  assert_eq(moved.id, button.id)
  assert_true(moved.focused && moved.enabled)
  assert_eq(h.ax("body three", Group).id, body.id)
  assert_eq(h.ax("three", TabPanel).owner_index, h.ax("three", Tab(true)).index)
  h.key(@engine.vk_return)
  assert_eq(h.tree(), Tabs("row", ["three", "one", "two"], Some("three")))
  assert_false(h.ax(label, Button).enabled)
  assert_eq(h.ax("body three", Group).id, body.id)
  assert_eq(h.ax("three", TabPanel).owner_index, h.ax("three", Tab(true)).index)
}

///|
test "moving an inactive tab into a nested group preserves both unaffected bodies and their focus" {
  for focused in ["one", "four"] {
    let left : @layout.DockNode = Tabs("left", ["one", "two"], Some("one"))
    let right : @layout.DockNode = Tabs("right", ["four"], Some("four"))
    let h = DockHarness::new(
      tree=Split(
        "main",
        Horizontal,
        0.5,
        left,
        Split(
          "inner",
          Vertical,
          0.5,
          Tabs("mid", ["three"], Some("three")),
          right,
        ),
      ),
    )
    let one = h.ax("body one", Group)
    let four = h.ax("body four", Group)
    let target = h.ax("body \{focused}", Group)
    assert_true(h.driver.push_ax_action_packed(2, target.packed))
    h.frame()
    assert_true(h.ax("body \{focused}", Group).focused)
    h.driver.invoke_app(() => {
      h.state.update(s => s.update(MoveTab("two", "mid", 1)))
    })
    h.frame()
    assert_eq(
      h.tree(),
      Split(
        "main",
        Horizontal,
        0.5,
        Tabs("left", ["one"], Some("one")),
        Split(
          "inner",
          Vertical,
          0.5,
          Tabs("mid", ["three", "two"], Some("two")),
          right,
        ),
      ),
    )
    assert_eq(h.ax("body one", Group).id, one.id)
    assert_eq(h.ax("body four", Group).id, four.id)
    assert_true(h.ax("body \{focused}", Group).focused)
    for tab in ["one", "two", "four"] {
      assert_eq(h.ax(tab, TabPanel).owner_index, h.ax(tab, Tab(true)).index)
    }
  }
}

///|
test "moving a captured tab out of its group ends capture and clears the preview without Up" {
  let h = DockHarness::new()
  let scene = h.driver.scene()
  let source = h.ax("two", Tab(true))
  let target = h.ax("three", Tab(true))
  let (x, y) = center(source.rect)
  let tx = target.rect.x + 2.0
  h.pointer(Down, x, y)
  h.pointer(Move, tx, y)
  assert_true(h.driver.dragging())
  assert_true(h.drop_marker(target.id) is Some(_))
  assert_true(
    scene.resolved_paint(source.id) is Some(p) && p.bg == h.palette.bg_active,
  )
  // Move after three while the preview indicates a drop before it.
  h.driver.invoke_app(() => {
    h.state.update(s => s.update(MoveTab("two", "right", 1)))
  })
  h.frame()
  assert_false(h.driver.dragging())
  assert_false(h.driver.cancel_drag())
  let moved = h.ax("two", Tab(true))
  assert_true(moved.rect.x > h.ax("three", Tab(false)).rect.x)
  assert_eq(h.drop_marker(scene.root_id()), None)
  assert_false(
    scene.resolved_paint(moved.id) is Some(p) && p.bg == h.palette.bg_active,
  )
  let committed = h.tree()
  h.pointer(Up, tx, y)
  assert_eq(h.tree(), committed)
}
