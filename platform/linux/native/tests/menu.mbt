///|
extern "C" fn offer(which : Int32) -> Bool = "nb_test_offer"

///|
fn menu_test() -> Unit raise {
  guard offer(1) else { return }
  defer offer(0) |> ignore
  for value in ["first", "second"] {
    if value == "second" { assert_true(offer(2)) }
    let driver = @signal.SceneDriver::new(@signal.Graph::new())
    let root = driver.mount_layered_root(
      1UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(480)).with_h(Pt(640)),
    ).unwrap()
    let sc = root.scope()
    defer sc.dispose()
    let ui = @widgets.Ui::new(driver, sc)
    let buf = @signal.TextBuffer::new(sc)
    let field = ui.text_input(sc, root, 2UL, buf)
    driver.set_clipboard_reader(Some(@native.clipboard_get_text))
    let model = sc.signal(@widgets.MenuModel::closed())
    let pending : Array[@signal.KeyInput] = []
    let items = [@widgets.menu_action(1UL, "Paste", 'v'.to_uint())]
    assert_true(ui.context_menu(sc, field, 100UL, model, _ => items, cmd => {
      pending.push(@signal.KeyInput::chord(driver.primary_mod(),cmd.reinterpret_as_int().to_char().unwrap()))
    }))
    let frame = () => driver.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
    frame()
    let r = driver.scene().abs_rect(field.id()).unwrap()
    driver.push_pointer(r.x + 3, r.y + 3, Down)
    driver.push_pointer(r.x + 3, r.y + 3, Up)
    frame()
    driver.push_pointer(r.x + 3, r.y + 3, Down, button=Secondary)
    frame()
    assert_true(model.peek().is_open())
    let row = driver.scene().find_unique_by_key(@widgets.menu_item_key(100UL, 1UL))
    let rect = driver.scene().abs_rect(row).unwrap()
    driver.push_pointer(rect.x + 3, rect.y + 3, Down)
    driver.push_pointer(rect.x + 3, rect.y + 3, Up)
    frame()
    assert_eq(driver.push_key(pending.pop().unwrap()), L2)
    assert_eq(buf.text(), value)
  }
  println("LINUX_EDIT_MENU_PASTE_PASS")
}
