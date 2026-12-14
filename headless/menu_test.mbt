///|
priv struct MenuSkinItem {
  info : @headless.MenuItem
  caption : String
  caption_key : UInt64
}

///|
fn menu_skin_items(menu_id : UInt64) -> Array[MenuSkinItem] {
  if menu_id == 10UL {
    [
      {
        info: { id: 1UL, label: "Save", disabled: false, kind: Action, },
        caption: "Save document",
        caption_key: 101UL,
      },
      {
        info: {
          id: 2UL,
          label: "Export",
          disabled: false,
          kind: Submenu(20UL),
        },
        caption: "Export options",
        caption_key: 102UL,
      },
      {
        info: { id: 3UL, label: "Print", disabled: true, kind: Action, },
        caption: "Printing unavailable",
        caption_key: 103UL,
      },
      {
        info: { id: 4UL, label: "", disabled: false, kind: Separator, },
        caption: "—",
        caption_key: 104UL,
      },
    ]
  } else if menu_id == 20UL {
    [
      {
        info: { id: 1UL, label: "PDF", disabled: false, kind: Action, },
        caption: "Export as PDF",
        caption_key: 201UL,
      },
    ]
  } else {
    []
  }
}

///|
fn menu_test_message(event : @headless.MenuEvent) -> String {
  match event {
    SetActive(depth, row) => "select \{depth}:\{row}"
    Activate(depth, row) => "activate \{depth}:\{row}"
    ActivateItem(menu_id, item_id) => "click \{menu_id}:\{item_id}"
    OpenSub(depth) => "open \{depth}"
    Back(depth) => "back \{depth}"
    Dismiss(depth, Cancel) => "cancel \{depth}"
    Dismiss(depth, OutsideClick) => "outside \{depth}"
    Dismiss(depth, AnchorLost) => "anchor lost \{depth}"
  }
}

///|
fn menu_test_layers(
  levels : Array[@headless.MenuLevel],
) -> Array[@element.OverlayEntry[String]] {
  @headless.menu_view(
    levels,
    menu_test_message,
    50UL,
    menu_skin_items,
    item => item.info,
    (item, active) => {
      @element.div()
      .row()
      .h_pt(24.0)
      .flex_shrink(0.0)
      .child(
        @element.text(item.caption)
        .key(if active { item.caption_key + 1000UL } else { item.caption_key })
        .ax_hidden(),
      )
    },
    count => {
      @element.div()
      .col()
      .w_pt(112.0)
      .h_pt(Float::from_double(count.to_double() * 24.0))
    },
    row_h_pt=24.0,
    root_placement=BottomEnd,
    topmost=true,
  )
}

///|
fn menu_test_harness(
  levels : Array[@headless.MenuLevel],
) -> ControlHarness raise {
  ControlHarness::new(fn() {
    let main = @element.div()
      .key(51UL)
      .w_pt(320.0)
      .h_pt(240.0)
      .child(@element.div().key(50UL).w_pt(120.0).h_pt(20.0))
    @element.layer_stack(main, menu_test_layers(levels))
  })
}

///|
test "menu uses caller skins and only enabled rows emit clicks" {
  let h = menu_test_harness([{ menu_id: 10UL, active: 0, parent_item_id: 0UL, }])
  let scene = h.rt.scene()
  assert_true(scene.find_unique_by_key(1101UL).is_present())
  assert_true(scene.find_unique_by_key(102UL).is_present())
  assert_true(scene.find_unique_by_key(103UL).is_present())
  assert_true(scene.find_unique_by_key(104UL).is_present())
  let action = @headless.menu_item_key(10UL, 1UL)
  let row = scene.abs_rect(scene.find_unique_by_key(action)).unwrap()
  assert_eq(row.w, 112.0)
  assert_eq(row.h, 24.0)
  h.click(@headless.menu_item_key(10UL, 3UL))
  h.click(@headless.menu_item_key(10UL, 4UL))
  assert_eq(h.rt.state(), [])
  h.click(action)
  h.click(@headless.menu_submenu_anchor_key(10UL, 2UL, 20UL))
  assert_eq(h.rt.state(), ["click 10:1", "click 10:2"])
}

///|
test "nested menu anchors to the parent row and scopes reused item ids" {
  let levels : Array[@headless.MenuLevel] = [
    { menu_id: 10UL, active: 1, parent_item_id: 0UL, },
    { menu_id: 20UL, active: 0, parent_item_id: 2UL, },
  ]
  let layers = menu_test_layers(levels)
  assert_eq(layers.length(), 2)
  let root = layers[0]
  assert_eq(root.id, 10UL)
  assert_eq(root.anchor_key, 50UL)
  assert_true(root.placement is BottomEnd)
  assert_true(root.topmost && root.dismiss_on_outside)
  let nested = layers[1]
  assert_eq(nested.id, 20UL)
  assert_eq(nested.logical_parent_id, root.id)
  assert_eq(
    nested.anchor_key,
    @headless.menu_submenu_anchor_key(10UL, 2UL, 20UL),
  )
  assert_true(nested.placement is RightStart)
  assert_true(nested.topmost && !nested.dismiss_on_outside)

  let h = menu_test_harness(levels)
  let scene = h.rt.scene()
  let anchor = scene
    .abs_rect(scene.find_unique_by_key(nested.anchor_key))
    .unwrap()
  let root_item = scene.find_unique_by_key(@headless.menu_item_key(10UL, 1UL))
  let nested_key = @headless.menu_item_key(20UL, 1UL)
  let nested_item = scene.find_unique_by_key(nested_key)
  assert_true(root_item.is_present() && nested_item.is_present())
  assert_true(root_item != nested_item)
  let nested_row = scene.abs_rect(nested_item).unwrap()
  assert_true(nested_row.x >= anchor.x + anchor.w)
  assert_eq(nested_row.y, anchor.y)
  h.key(@engine.vk_left)
  h.key(@engine.vk_escape)
  h.click(nested_key)
  assert_eq(h.rt.state(), ["back 1", "cancel 1", "click 20:1"])
}

///|
test "menu dismisses an orphaned submenu at its own depth" {
  let h = menu_test_harness([
    { menu_id: 10UL, active: 0, parent_item_id: 0UL, },
    { menu_id: 20UL, active: 0, parent_item_id: 1UL, },
  ])
  let scene = h.rt.scene()
  assert_true(
    scene.find_unique_by_key(@headless.menu_item_key(10UL, 1UL)).is_present(),
  )
  assert_false(
    scene.find_unique_by_key(@headless.menu_item_key(20UL, 1UL)).is_present(),
  )
  assert_eq(h.rt.state(), ["anchor lost 1"])
}

///|
test "root menu forwards keyboard navigation and outside dismissal" {
  let h = menu_test_harness([{ menu_id: 10UL, active: 0, parent_item_id: 0UL, }])
  h.key(@engine.vk_down)
  h.key(@engine.vk_return)
  h.key(@engine.vk_right)
  h.key(@engine.vk_escape)
  h.click(51UL)
  assert_eq(h.rt.state(), [
    "select 0:1", "activate 0:0", "open 0", "cancel 0", "outside 0",
  ])
}
