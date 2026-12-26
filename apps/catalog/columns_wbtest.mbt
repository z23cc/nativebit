///|
test "static text reflows and keeps its logical selection and accessible reading order" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let root = driver
    .mount_layered_root(
      1UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(480)).with_h(Pt(500)),
    )
    .unwrap()
  assert_true(driver.surface_ext().install())
  let sc = root.scope()
  let width = sc.signal(160.0F)
  let ui = @widgets.Ui::new(driver, sc)
  let text = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"
  let area = ui.text_columns(sc, root, 90UL, text, columns=3, gap=8, size=10, color=p => {
    p.text_primary
  })
  area.node.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pt(width.get())),
    direction: Row,
    align_items: Start,
    gap: 8,
  })
  let shaper = @engine.DeterministicMetricsShaper::new()
  let mut copied = ""
  for w in [160.0F, 310, 110, 24, 140] {
    width.set(w)
    for _ in 0..<3 {
      assert_true(
        driver.frame_ext(shaper, viewport_w=480, viewport_h=500)
        is (Staged(Accepted) | Unchanged),
      )
    }
    let items = area.region.text_items()
    let count = (items.count)()
    assert_eq(count, if w == 24 { 1 } else { 3 })
    let ax = @host.decode_nbax_v7(driver.encode_ax_packet_v7(1U).unwrap()).unwrap()
    let strings = ax.nodes.map(n => n.inline_value + n.label).join("")
    let mut pos = -1
    for i in 0..<count {
      let segment = (items.text)(i)
      let index = strings.find(segment).unwrap()
      assert_true(index > pos)
      pos = index
    }
    if w == 160 {
      area.region.select_all()
      assert_eq(area.region.selected_text(), text)
      assert_true(
        area.region.select({ key: (items.key)(0), offset: 3, }, {
          key: (items.key)(2),
          offset: 5,
        }),
      )
      copied = area.region.selected_text()
      assert_true(copied.has_prefix("defghi"))
    } else {
      assert_eq(area.region.selected_text(), copied)
    }
  }
}
