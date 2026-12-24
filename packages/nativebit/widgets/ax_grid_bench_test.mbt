///|
test "AX encode after scrolling a 10k grid" (b : @bench.T) {
  let g = make_grid(rows=Array::makei(10_000, i => i.to_uint64()))
  let scroll = g.f.driver.watch_scroll(g.grid.body.node())
  scroll.scroll_by(0.0, 168.0, smooth=false)
  g.f.frame()
  let (_, y) = g.f.scene().scroll_offset_d(g.grid.body.node().id()).unwrap()
  assert_eq(y, 168.0)
  b.bench(fn() { b.keep(g.f.driver.encode_ax_packet_v7(1U).unwrap()) })
}
