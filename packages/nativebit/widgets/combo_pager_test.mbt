///|
test "combo mouse and AX paging keep search focused and a new query resets the page without picking" {
  let next = part_key_of(50UL, 0x5047444EUL)
  let previous = part_key_of(50UL, 0x50475550UL)
  for via_ax in [false, true] {
    let f = layered_fx()
    let t = make_combo(f, rows=2)
    fn page(key : UInt64) -> Unit raise {
      if via_ax {
        let button = f.ax_by_key(key)
        assert_true(has(button.flags, ax_enabled | ax_press))
        assert_true(f.driver.push_ax_action_packed(1, button.packed))
      } else {
        f.click_key(key)
      }
      f.frame()
      assert_true(t.model.peek().open && f.on(combo_field))
      assert_eq(t.picks, [])
    }
    t.open()
    assert_eq(t.labels(), ["Lime", "Apple"])
    page(next)
    assert_eq(t.labels(), ["Apricot", "Avocado"])
    page(previous)
    assert_eq(t.labels(), ["Lime", "Apple"])
    page(next)
    assert_eq(t.model.peek().top, 2)
    t.type_text("ap")
    t.check_active(0, 0, "Apple")
    assert_eq(t.labels(), ["Apple", "Apricot"])
    assert_true(f.on(combo_field))
    assert_eq(t.picks, [])
  }
}
