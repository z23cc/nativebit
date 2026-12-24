///|
test "invoice cell displays a total, edits its source, and recalculates on commit" {
  for width in [390.0F, 960.0F] {
    let app = Catalog::load(
      platform="test",
      width~,
      height=900,
      page="data",
      open="sheets",
    )
    assert_eq(app.host().mount(), 0)
    let driver = app.host().driver()
    driver.push_window_focus(true)
    let frame = fn() raise {
      for _ in 0..<3 {
        catalog_frame(app, width)
      }
    }
    let scene = driver.scene()
    let find = (text : String) => {
      let stack = [scene.find_unique_by_key(1440UL)]
      while stack.pop() is Some(id) {
        if scene.text_of(id) is Some((s, _)) && s == text {
          return Some(id)
        }
        stack.append(scene.children_ids(id))
      }
      None
    }
    frame()
    let cell = scene.abs_rect(find("144").unwrap()).unwrap()
    assert_true(cell.x + cell.w <= width - 30)
    assert_true(find("370") is Some(_))
    driver.push_pointer(cell.x + 3, cell.y + 8, Down)
    driver.push_pointer(cell.x + 3, cell.y + 8, Up)
    frame()
    ignore(driver.push_key(@signal.KeyInput::key(@engine.vk_f2)))
    frame()
    let ax = @host.decode_nbax_v7(driver.encode_ax_packet_v7(1U).unwrap()).unwrap()
    assert_true(ax.nodes.any(n => n.inline_value == "=A1*B1"))
    assert_eq(driver.ime_model().map(i => i.text), Some("=A1*B1"))
    assert_true(driver.push_paste("=A1*B1+1"))
    frame()
    ignore(driver.push_key(@signal.KeyInput::key(@engine.vk_return)))
    frame()
    assert_true(find("145") is Some(_))
    assert_true(find("371") is Some(_))
  }
}
