///|
/// Mirrors p32_standard_edit_menu_actions_select_copy_cut_paste. Each menu
/// command carries its primary-mod letter. Input pushed inside on_pick
/// drains before focus returns, so deliver the pick after the closing frame.
test "edit context menu selects, copies, cuts and pastes into the restored field" {
  let f = layered_fx()
  let buf = @signal.TextBuffer::new(
    f.scope,
    initial="Hello World",
    multiline=true,
  )
  let field = f.ui.text_input(f.scope, f.root, 2UL, buf)
  let clip = Ref("")
  f.driver.set_clipboard_reader(Some(() => clip.val))
  let model = f.scope.signal(@widgets.MenuModel::closed())
  let pending : Array[@signal.KeyInput] = []
  let items = [
    @widgets.menu_action(1UL, "Select All", 'a'.to_uint()),
    @widgets.menu_action(2UL, "Copy", 'c'.to_uint()),
    @widgets.menu_action(3UL, "Cut", 'x'.to_uint()),
    @widgets.menu_action(4UL, "Paste", 'v'.to_uint()),
  ]
  assert_true(
    f.ui.context_menu(f.scope, field, 100UL, model, _ => items, cmd => {
      let key = @signal.KeyInput::chord(
        f.driver.primary_mod(),
        cmd.reinterpret_as_int().to_char().unwrap(),
      )
      pending.push(key)
    }),
  )
  f.frame()
  f.click(field)
  f.frame()
  assert_true(f.is_focused(field))
  let pick = fn(row : UInt64) raise {
    let r = f.scene().abs_rect(field.id()).unwrap()
    f.driver.push_pointer(r.x + 3.0, r.y + 3.0, Down, button=Secondary)
    f.frame()
    assert_true(model.peek().is_open())
    assert_false(f.is_focused(field))
    f.click_key(@widgets.menu_item_key(100UL, row))
    f.frame()
    assert_false(model.peek().is_open())
    assert_true(f.is_focused(field))
    assert_eq(pending.length(), 1)
    assert_eq(f.driver.push_key(pending.pop().unwrap()), L2)
    for action in f.driver.take_actions() {
      if action is ClipboardWrite(text) {
        clip.val = text
      }
    }
  }
  pick(1UL)
  assert_eq(buf.selected_text(), "Hello World")
  assert_eq(clip.val, "")
  pick(2UL)
  assert_eq(clip.val, "Hello World")
  assert_eq(buf.selected_text(), "Hello World")
  clip.val = ""
  pick(3UL)
  assert_eq(buf.text(), "")
  assert_eq(clip.val, "Hello World")
  clip.val = "NativeBit"
  pick(4UL)
  assert_eq(buf.text(), "NativeBit")
}
