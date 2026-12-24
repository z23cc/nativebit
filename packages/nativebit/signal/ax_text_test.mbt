///|
test "desktop text uses only acknowledged edits and never sends a secret" {
  let (_, d) = sig_driver()
  let root = d.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let s = root.scope()
  let b = @signal.TextBuffer::new(s, initial="é家👨‍👩‍👧‍👦")
  let f = d.mount_text_field(s, root, 2UL, b, layout=ax_row()).unwrap()
  let secret = @signal.SecretBuffer::new(s)
  d.mount_secret_field(s, root, 3UL, secret, layout=ax_row()).unwrap() |> ignore
  assert_true(secret.insert_text("hidden😀"))
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(d.frame(shaper) is Staged(_))
  let docs : Array[@signal.AxText] = []
  let send = (_, t) => {
    docs.push(t)
    true
  }
  let packet = d.encode_ax_text_v1(1U, true, send).unwrap()
  assert_false(ax_bytes_contain(packet, "hidden😀"))
  assert_eq(docs.length(), 2)
  let t = docs[0]
  assert_eq(docs[1].value, "")
  assert_eq(docs[1].focus, -1)
  assert_eq(docs[1].marks.length(), 0)
  assert_eq(t.marks[1], b'\x00')
  assert_eq(t.marks[2], b'\x03')
  assert_eq(t.marks[4], b'\x00')
  assert_true(t.boxes.length() > 0)
  let (nodes, _) = ax_view(packet)
  let base = 32 + 72 * ax_find(nodes, f.id())
  assert_eq(ax_u32(packet, base + 56) & 48U, 48U)
  d.ax_published()
  let same = d.encode_ax_text_v1(2U, false, send).unwrap()
  assert_eq(ax_u32(same, base + 56) & 48U, 32U)
  assert_true(d.reload_text(b, "é新家👨‍👩‍👧‍👦"))
  assert_true(d.frame(shaper) is Staged(_))
  assert_true(d.encode_ax_text_v1(3U, false, (_, _) => false) is None)
  docs.clear()
  d.encode_ax_text_v1(4U, false, send).unwrap() |> ignore
  assert_eq(docs[0].splice, (2, 0, 1))
}
