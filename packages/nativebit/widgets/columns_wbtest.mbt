///|
test "a tall first line balances against three ordinary lines" {
  let text = "A\nB\nC\nD"
  let shaper = @engine.DeterministicMetricsShaper::new()
  let p = @engine.TextLayoutPort::shape_paragraph(shaper, text, 10, 80)
  defer shaper.release_shape(p.shape_id)
  let lines = p.lines.mapi((i, l) => {
    ..l,
    ascent_pt: if i == 0 {
      28
    } else {
      8
    },
    descent_pt: 2,
    leading_pt: 0,
    gap_after_pt: 0,
  })
  let parts = split_columns(text, lines, 2)
  assert_eq(parts.map(p => p.text), ["A", "B\nC\nD"])
}
