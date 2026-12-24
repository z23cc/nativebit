///|
test "a picture matrix shares its surface entry and rejects bad factors and spare fields" {
  let (s, _, node) = direct_ext_scene()
  s.set_node_surface(
    node,
    Some({ surface: { id: 1U, gen: 1U, }, fit: Stretch, straight_alpha: true, }),
  )
  |> ignore
  let (b, side, _) = fill_frame(s)
  s.set_picture_matrix(node, @engine.PictureMatrix::new(contrast=1.2)) |> ignore
  let (base, extra, caps) = fill_frame(s)
  assert_eq((b.length(), side.length()), (base.length(), extra.length()))
  assert_eq(
    caps,
    @engine.host_cap_picture_matrix | @engine.host_cap_offscreen_surface,
  )
  for
    (word, value) in [
      (4, 2U),
      (5, 0x7f800000U),
      (6, 0x7fc00000U),
      (7, 0x40000000U),
      (8, 1U),
      (9, 1U),
    ] {
    let bad = extra.copy()
    bad.unsafe_write_uint32_le(40 + word * 4, value)
    let result = try {
      @engine.decode_sidecar_ext(base, bad, caps) |> ignore
      @engine.SubmitResult::Accepted
    } catch {
      e => e.to_submit_result()
    }
    assert_eq(result, Retry)
  }
  s.set_picture_matrix(node, @engine.PictureMatrix::new()) |> ignore
  let (_, _, plain) = fill_frame(s)
  assert_eq(plain, @engine.host_cap_offscreen_surface)
}
