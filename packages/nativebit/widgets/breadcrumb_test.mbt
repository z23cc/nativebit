///|
test "breadcrumb counts the menu width and protects the first and last parts" {
  let widths : Array[Float] = [20.0, 40.0, 50.0, 30.0]
  assert_eq(@widgets.breadcrumb_hidden([], 0.0, 15.0, 0), 0)
  assert_eq(@widgets.breadcrumb_hidden([20.0, 30.0], 0.0, 15.0, 1), 0)
  assert_eq(@widgets.breadcrumb_hidden(widths, 140.0, 15.0, 0), 0)
  assert_eq(@widgets.breadcrumb_hidden(widths, 115.0, 15.0, 0), 1)
  assert_eq(@widgets.breadcrumb_hidden(widths, 114.0, 15.0, 0), 2)
  assert_eq(@widgets.breadcrumb_hidden(widths, 500.0, 15.0, 3), 1)
  assert_eq(@widgets.breadcrumb_hidden(widths, 500.0, 15.0, 1), 2)
}

///|
test "breadcrumb keeps the ends and lists only hidden ancestors in a row or column" {
  for in_row in [true, false] {
    let f = layered_fx(w=900.0)
    let (host, width) = f.resize_host(in_row)
    let opened = Ref(0UL)
    let path = Array::makei(6, i => {
      @widgets.Choice::new(i.to_uint64() + 1UL, "Folder \{i}", disabled=i == 1)
    })
    let _ = f.ui.breadcrumb(f.scope, host, 200UL, () => path, k => {
      opened.val = k
    })
    let slot = (k : UInt64) => {
      @widgets.part_key(@widgets.part_key(200UL, 0x42435349UL), k)
    }
    let hidden = () => path.filter(item => f.key_rect(slot(item.key)).w == 0.0)
    f.settle_layout()
    assert_true(hidden().is_empty())
    f.step_key(@engine.vk_tab)
    f.step_key(@engine.vk_tab)
    let link = @widgets.part_key(slot(3UL), 0x4C494E4BUL)
    assert_true(f.on(link))
    width.set(260.0)
    f.settle_layout()
    let folded = hidden()
    assert_true(folded.length() >= 2 && folded.length() <= 4)
    assert_eq(
      folded.map(item => item.key),
      Array::makei(folded.length(), i => i.to_uint64() + 2UL),
    )
    let more = @widgets.part_key(200UL, 0x42434D42UL)
    assert_true(f.on(more))
    width.set(800.0)
    f.settle_layout()
    assert_true(f.on(@widgets.part_key(slot(1UL), 0x4C494E4BUL)))
    width.set(260.0)
    f.settle_layout()
    f.click_key(more)
    f.frame()
    let rows = f.menu_rows()
    assert_eq(rows.map(r => r.label), folded.map(item => item.label))
    assert_false(has(rows[0].flags, ax_enabled))
    f.step_key(@engine.vk_return)
    assert_eq(opened.val, 3UL)
    width.set(800.0)
    f.settle_layout()
    assert_true(hidden().is_empty())
    assert_true(f.ax().iter().any(r => r.label == "Folder 5, current page"))
    // Neither the disabled step nor the last one is a link.
    assert_eq(f.ax().filter(r => r.role == 25U).map(r => r.label), [
      "Folder 0", "Folder 2", "Folder 3", "Folder 4",
    ])
  }
}
