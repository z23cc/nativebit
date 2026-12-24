///|
test "content_cap in Scene::layout leaves on-screen shapes identical and skips shaper on paint-only pass" {
  let (s, root, card) = direct_ext_scene()
  let (ref_s, ref_root, ref_card) = direct_ext_scene()
  let st = @engine.LayoutStyle::default()
  let text_str = "one two three four five six seven eight nine ten"
  let tstyle = { ..@engine.TextStyle::default(), wrap: true, }
  s.set_layout(root, { ..st, align_items: Start, }) |> ignore
  s.set_layout(card, st.with_w(Pct(50))) |> ignore
  let text = s.create_text(57, st, text_str, tstyle)
  assert_true(s.append_child(card, text))
  ref_s.set_layout(ref_root, { ..st, align_items: Start, }) |> ignore
  ref_s.set_layout(ref_card, st.with_w(Pct(50))) |> ignore
  let ref_text = ref_s.create_text(57, st, text_str, tstyle)
  assert_true(ref_s.append_child(ref_card, ref_text))
  let shaper = @engine.DeterministicMetricsShaper::new()
  ref_s.layout(300, 200, shaper)
  let expected = ref_s.shaped_paragraph(ref_text).unwrap()
  s.set_content_cap(Some((1000.0, 760.0)))
  s.layout(300, 200, shaper)
  let actual = s.shaped_paragraph(text).unwrap()
  assert_eq(
    (actual.width_pt, actual.height_pt),
    (expected.width_pt, expected.height_pt),
  )
  assert_true(s.content_size() is Some(_))
  // A paint-only pass must not call the shaper at all.
  let counter : CountingShaper = { inner: shaper, calls: 0, releases: 0, }
  s.mark_dirty(@engine.dirty_paint)
  s.layout(300, 200, counter)
  assert_eq(counter.calls, 0)
}
