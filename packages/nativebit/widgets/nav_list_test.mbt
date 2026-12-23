///|
test "nav list enters on the current page and selects the focused page in AX" {
  let f = fx()
  let current = f.scope.signal(13UL)
  let nav = f.ui.nav_list(
    f.scope,
    f.root,
    10UL,
    "Pages",
    [
      @widgets.Choice::new(11UL, "Inbox"),
      @widgets.Choice::new(12UL, "Drafts", disabled=true),
      @widgets.Choice::new(13UL, "Sent"),
      @widgets.Choice::new(14UL, "Trash"),
    ],
    () => current.get(),
    key => current.set(key),
  )
  assert_eq(f.ax_of(nav).role, 15U)
  for
    step in [
      (@engine.vk_tab, 13UL, "Sent"),
      (@engine.vk_up, 11UL, "Inbox"),
      (@engine.vk_down, 13UL, "Sent"),
      (@engine.vk_end, 14UL, "Trash"),
      (@engine.vk_home, 11UL, "Inbox"),
    ] {
    let (key, id, name) = step
    f.step_key(key)
    assert_true(f.on(id))
    assert_eq(current.get(), id)
    let selected = f
      .ax()
      .filter(r => r.role == 16U && has(r.flags, ax_selected))
    assert_eq(selected.map(r => r.label), [name])
  }
}
