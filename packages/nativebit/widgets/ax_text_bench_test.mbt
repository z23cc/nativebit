///|
test "AX publication after one key in 100000 lines (1 MB UTF-16)" (b : @bench.T) {
  let half = "abcd\n".repeat(50000)
  let d = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=400.0,
    viewport_h=200.0,
  )
  let root = d.mount_root(1UL, layout=zoom_box_layout(400.0, 200.0)).unwrap()
  let buffer = @signal.TextBuffer::new(
    root.scope(),
    multiline=true,
    initial=half + half,
  )
  d
  .mount_code_field(
    root.scope(),
    root,
    2UL,
    buffer,
    layout=zoom_box_layout(360.0, 80.0),
  )
  .unwrap()
  |> ignore
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(d.frame(shaper) is Staged(Accepted))
  d.encode_ax_text_v1(1U, true, (_, t) => t.value.length() == 500000).unwrap()
  |> ignore
  d.ax_published()
  assert_true(d.reload_text(buffer, half + "x" + half))
  assert_true(d.frame(shaper) is Staged(Accepted))
  let mut seen = 0
  let encode = () => {
    d
    .encode_ax_text_v1(2U, false, (_, t) => {
      seen += 1
      t.splice == (250000, 0, 1) && t.boxes.length() > 0
    })
    .unwrap()
  }
  encode() |> ignore
  assert_eq(seen, 1)
  b.bench(fn() { b.keep(encode()) })
}
