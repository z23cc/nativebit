///|
test "shortening a file name preserves its spoken label and follows available width" {
  let f = layered_fx(w=120)
  let path = f.scope.signal("abcd.txt")
  let short = side => {
    f.ui.ellipsized_text(
      f.scope,
      f.root,
      () => path.get(),
      side,
      size=10,
      color=p => p.text_primary,
      layout=@engine.LayoutStyle::default().with_w(Pt(31)),
    )
  }
  let labels = [short(Start), short(Middle), short(End)]
  let s = f.driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  f.frame_with(shaper)
  let names = () => labels.map(l => s.text_of(l.id()).unwrap().0)
  assert_eq(names(), ["….txt", "ab…xt", "abcd…"])
  let ax = ax_view(f.driver.encode_ax_packet_v7(1U).unwrap())
  assert_true(ax.any(n => n.label + n.value == "abcd.txt"))
  labels[1].write_layout(@engine.LayoutStyle::default().with_w(Pt(90)))
  |> ignore
  f.frame_with(shaper)
  assert_eq(names()[1], "abcd.txt")
  path.set("efgh.png")
  f.frame_with(shaper)
  assert_eq(names(), ["….png", "efgh.png", "efgh…"])
}

///|
test "the control on an inline box answers pointer, keyboard and accessibility" {
  let f = layered_fx(w=230)
  let label = f.ui.styled_text(
    f.scope,
    f.root,
    () => "a\u{FFFC}b",
    runs=() => [@engine.TextRun::inline_box(1, 78, 24, 12)],
    size=16,
    color=p => p.text_primary,
  )
  let holder = f.ui.inline_control(f.scope, label, () => 1)
  let hits = Ref(0)
  let enabled = f.scope.signal(true)
  f.ui.button(f.scope, holder, 1199UL, () => "Add", () => hits.val += 1, enabled=() => {
    enabled.get()
  })
  |> ignore
  let shaper = @engine.DeterministicMetricsShaper::new()
  f.frame_with(shaper)
  let r = f.driver.scene().abs_rect(holder.id()).unwrap()
  assert_eq((r.w, r.h), (78, 36))
  f.press(@engine.vk_tab) |> ignore
  f.press(@engine.vk_return) |> ignore
  assert_eq(hits.val, 1)
  let (x, y) = center(r)
  f.click_at(x, y)
  assert_eq(hits.val, 2)
  f.frame_with(shaper)
  let ax = ax_view(f.driver.encode_ax_packet_v7(1U).unwrap())
  assert_eq(ax.filter(n => n.label == "Add").length(), 1)
  enabled.set(false)
  f.frame_with(shaper)
  f.click_at(x, y)
  assert_eq(hits.val, 2)
}
