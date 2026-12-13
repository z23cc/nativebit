///|
let p51b3_tabs_key : UInt64 = @element.hash_key_str("p51b3-tabs")

///|
let p51b3_panel_key : UInt64 = @element.hash_key_str("p51b3-tab-content")

///|
let p51b3_tab_labels : Array[String] = [
  "Basics", "Choices", "History", "Schedule",
]

///|
let p51b3_tab_keys : Array[UInt64] = p51b3_tab_labels.map(@element.hash_key_str)

///|
fn[M] p51b3_run(
  view : () -> @element.Element[M],
) -> ControlsHarness[Array[M], M] raise {
  let app : @element.App[Array[M], M] = {
    update: fn(messages, msg) { messages + [msg] },
    view: fn(_) { view() },
    on_host: fn(_) { None },
  }
  ControlsHarness::new(app, [])
}

///|
fn p51b3_tabs_view(
  theme : @base.Theme,
  selected~ : UInt64 = p51b3_tab_keys[1],
  disabled~ : Bool = false,
) -> @element.Element[Int32] {
  @base.tabs(
    "Sections",
    p51b3_tab_keys.mapi((i, key) => {
      @base.TabItem::new(key, p51b3_tab_labels[i], i, disabled=i == 2)
    }),
    selected,
    @element.div().key(p51b3_panel_key).h_pt(30.0),
    theme,
    p51b3_tabs_key,
    disabled~,
  )
}

///|
test "5.1B3 Tabs roving focus, automatic activation and pointer activation" {
  for theme in [@base.Theme::dark(), @base.Theme::light()] {
    let h = p51b3_run(fn() { p51b3_tabs_view(theme) })
    h.frame([p51_key(@engine.vk_tab)])
    assert_eq(h.rt.scene().focused_id(), h.id(p51b3_tab_keys[1]))
    assert_eq(h.rt.state(), [])

    for
      (key, target) in [
        (@engine.vk_right, 3),
        (@engine.vk_left, 1),
        (@engine.vk_end, 3),
        (@engine.vk_home, 0),
        (@engine.vk_space, 0),
      ] {
      let before = h.rt.state()
      h.frame([p51_key(key)])
      assert_eq(h.rt.scene().focused_id(), h.id(p51b3_tab_keys[target]))
      assert_eq(h.rt.state(), before + [target])
    }
    let before = h.rt.state()
    h.frame([p51_key(@engine.vk_return)])
    assert_eq(h.rt.state(), before)
    h.click(p51b3_tab_keys[3])
    assert_eq(h.rt.state(), before + [3])
    h.click(p51b3_tab_keys[2])
    assert_eq(h.rt.state(), before + [3])
    assert_true(h.rt.scene().focused_id() != h.id(p51b3_tab_keys[2]))
  }
}

///|
test "5.1B3 disabled Tabs reject focus and clicks in both themes" {
  for theme in [@base.Theme::dark(), @base.Theme::light()] {
    let h = p51b3_run(fn() { p51b3_tabs_view(theme, disabled=true) })
    h.frame([p51_key(@engine.vk_tab)])
    assert_false(h.rt.scene().focused_id().is_present())
    for key in p51b3_tab_keys {
      h.click(key)
      assert_false(h.rt.scene().focused_id().is_present())
      assert_eq(h.rt.state(), [])
    }
  }
}

///|
test "5.1B3 whole Tabs map forwards clicks, Space and roving activation" {
  let h = p51b3_run(fn() {
    p51b3_tabs_view(@base.Theme::light(), selected=p51b3_tab_keys[2]).map(i => {
      "tab-\{i}"
    })
  })
  h.frame([p51_key(@engine.vk_tab)])
  assert_eq(h.rt.scene().focused_id(), h.id(p51b3_tab_keys[0]))
  h.frame([p51_key(@engine.vk_right)])
  assert_eq(h.rt.scene().focused_id(), h.id(p51b3_tab_keys[1]))
  assert_eq(h.rt.state(), ["tab-1"])
  h.frame([p51_key(@engine.vk_space)])
  assert_eq(h.rt.state(), ["tab-1", "tab-1"])
  h.click(p51b3_tab_keys[3])
  assert_eq(h.rt.state(), ["tab-1", "tab-1", "tab-3"])
}

///|
test "5.1B3 Tabs fit four complete labels at 390pt viewport width" {
  let content_key = @element.hash_key_str("p51b3-narrow")
  for theme in [@base.Theme::dark(), @base.Theme::light()] {
    let h = p51b3_run(fn() {
      @element.div()
      .col()
      .w_pt(390.0)
      .padding_xy(12.0, 0.0)
      .child(
        @element.div().key(content_key).col().child(p51b3_tabs_view(theme)),
      )
    })
    assert_true(h.rt.set_viewport(390.0, 240.0, 1.0))
    h.rt.set_inspector_capture(true)
    h.frame([])
    let scene = h.rt.scene()
    let content = h.rect(content_key)
    let tabs = scene.children_ids(h.id(p51b3_tabs_key))
    let parts = scene.children_ids(tabs[0])
    let list = scene.abs_rect(parts[0]).unwrap()
    let divider = scene.abs_rect(parts[1]).unwrap()
    let panel = scene.abs_rect(tabs[1]).unwrap()
    assert_eq((content.x, content.w), (12.0, 366.0))
    assert_eq((list.x, list.y, list.w, list.h), (12.0, 0.0, 366.0, 34.0))
    assert_eq(
      (divider.x, divider.y, divider.w, divider.h),
      (12.0, 34.0, 366.0, 1.0),
    )
    assert_eq(panel.y - (divider.y + divider.h), 12.0)
    assert_eq((panel.x, panel.y, panel.w), (12.0, 47.0, 366.0))
    assert_eq(h.rect(p51b3_panel_key).y, panel.y)

    let inspector = h.rt.capture_inspector_snapshot().unwrap()
    let mut right = list.x
    for i, key in p51b3_tab_keys {
      let tab = h.rect(key)
      assert_true(tab.x >= right)
      assert_eq(tab.y, list.y)
      assert_eq(tab.h, list.h)
      right = tab.x + tab.w
      assert_true(right <= list.x + list.w)
      let labels = inspector.nodes.filter(n => {
        n.text_preview == p51b3_tab_labels[i]
      })
      assert_eq(labels.length(), 1)
      let label = labels[0]
      let r = label.presented_rect
      let clip = label.clip_rect
      assert_true(r.w > 0.0 && r.h > 0.0)
      assert_true(r.x >= tab.x && r.x + r.w <= right)
      assert_true(r.y >= tab.y && r.y + r.h <= tab.y + tab.h)
      assert_true(r.x >= clip.x && r.x + r.w <= clip.x + clip.w)
      assert_true(r.y >= clip.y && r.y + r.h <= clip.y + clip.h)
      let shaped = scene.shaped_paragraph(label.id).unwrap()
      assert_eq(shaped.lines.length(), 1)
      assert_true(r.w >= shaped.width_pt)
    }
  }
}
