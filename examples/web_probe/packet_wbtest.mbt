///|
test "scroll accepted NBFP packets from the real 100k workbench" {
  assert_eq(probe_scroll(0), 100_000)
  let first = accepted_packet()
  assert_eq(probe_scroll(1), 100_000)
  let second = accepted_packet()
  let decoded = @engine.decode_packet(second)
  assert_true(decoded.quads.length() > 0)
  assert_false(@wb_app.wb_bytes_eq(first, second))
}
