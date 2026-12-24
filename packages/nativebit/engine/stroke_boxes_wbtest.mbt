///|
/// The boxes of one stroke in a window of 1,000 by 1,000 px, at most `most`: more is no end.
fn boxes_in_view(s : Stroke, place : StrokePlace, most : Int32) -> Int32 {
  let mut n = 0
  StrokeSet::new([s][:]).boxes(
    1,
    place,
    { x0: 0L, y0: 0L, x1: 1000L, y1: 1000L, },
    (_, _) => {
      n += 1
      if n > most {
        abort("boxes without end")
      }
    },
  )
  n
}

///|
test "the boxes of a stroke come to an end at the largest numbers of the format" {
  let color = @nb.Color::rgb(0, 0, 0)
  let far : Float = 1.0e9
  let at = (x, y, sx, sy) => { x, y, sx, sy, opacity_u16: 65535U, }
  for y1 in [0.0, 1.0e9] {
    for width in [1.0e-9, 1.0, 1.0e9] {
      let line = Stroke::line(-1.0e9, 0.0, 1.0e9, y1, width~, color~)
      for
        s in [
          line,
          line.round_ends(),
          line.dashed(1.0e-9, 1.0e-9),
          line.dashed(1.0, 1.0, phase=0.5),
          line.dashed(1.0e9, 1.0e9),
        ] {
        for
          place in [
            at(0.0, 500.0, far, far),
            at(far, 500.0, 1.0, 1.0),
            at(-far, 0.0, far, 1.0e-3),
          ] {
          boxes_in_view(s, place, 200000) |> ignore
        }
      }
    }
  }
}
