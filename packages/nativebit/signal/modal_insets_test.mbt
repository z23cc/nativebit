///|
test "the inset of a small close button stays interactive inside a modal" {
  let (d, main) = layered()
  let open = main.scope().signal(true)
  assert_true(
    d.show_layer(
      main.scope(),
      () => open.get(),
      @signal.LayerSpec::new(71UL, modal=true),
      (sc, mount) => {
        let close = lbtn(d, sc, mount, 72UL, 42)
        close.bind_layout(() => {
          ..@engine.LayoutStyle::default()
          .with_w(Pt(16))
          .with_h(Pt(16))
          .with_press_insets(left=8),
          margin_l: 12,
        })
      },
    ),
  )
  assert_true(lframe(d) is Staged(_))
  let rect = d
    .scene()
    .accepted_node(d.scene().find_unique_by_key(72UL))
    .unwrap()
    .window_rect()
  lclick_at(d, rect.x - 4, rect.y + 8)
  assert_eq(invoked(d), [42])
}
