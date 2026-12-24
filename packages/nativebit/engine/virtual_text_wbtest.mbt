///|
test "virtual text property: source round trips, hit collapse and identity without hints" {
  let mut seed = 31271
  let pick = (n : Int32) => {
    seed = (seed * 25173 + 13849) % 65536
    seed % n
  }
  let base = DeterministicMetricsShaper::new()
  let port = virtual_text_port()(base)
  port.font_epoch() |> ignore
  let tokens = ["a", "\t", "中", "🙂", "👩‍💻", "é", " ", "c", "\n"]
  for trial in 0..<64 {
    let mut source = "\t中👩‍💻"
    for _ in 0..<pick(20) {
      source += tokens[pick(tokens.length())]
    }
    let n = source.length()
    let hint = (at : Int32) => VirtualText::{
      at,
      text: ":T",
      color: @nb.Color::rgb(80, 90, 100),
      ghost: false,
    }
    let pieces = [hint(0), hint(1), hint(1), hint(2), hint(7), hint(n)]
    for _ in 0..<pick(7) {
      pieces.push(hint(align_utf16_down(source, pick(n + 1))))
    }
    pieces.sort_by((a, b) => a.at.compare(b.at))
    let style = { ..TextStyle::default().with_family(Mono), wrap: true, }
    let w : Float = if trial % 7 == 0 {
      -1.0
    } else {
      Float::from_int(21 + pick(91))
    }
    let req = StyledText::new(source, style.with_virtual_text(pieces), w)
    let (shown, offsets) = project_text(req, pieces)
    let raw = TextLayoutPort::shape_styled(base, shown)
    let map = { offsets, lines: raw.lines, }
    let sp = port.shape_styled(req)
    let id = sp.shape_id
    let seen = Array::make(n + 1, false)
    for i, line in sp.lines {
      for o in line.utf16_start..<(line.utf16_start + line.utf16_len + 1) {
        seen[o] = true
        let x = port.caret_x_for_utf16(id, i, o).unwrap()
        // A low surrogate shares the preceding scalar's caret in the base port.
        assert_eq(port.utf16_for_x(id, i, x), Some(align_utf16_down(source, o)))
      }
      let row = raw.lines[i]
      for piece in offsets {
        let lo = row.utf16_start.max(piece.lo)
        let hi = (row.utf16_start + row.utf16_len).min(piece.hi)
        if lo < hi {
          let l = base.caret_x_for_utf16(raw.shape_id, i, lo).unwrap()
          let r = base.caret_x_for_utf16(raw.shape_id, i, hi).unwrap()
          let x = (l + r) / 2
          assert_eq(port.utf16_for_x(id, i, x), Some(piece.at))
          assert_eq(port.glyph_utf16_for_x(id, i, x), Some(piece.at))
        }
      }
    }
    for o in 0..<(n + 1) {
      assert_eq(map.source(map.shown(o)), o)
      assert_true(seen[o])
    }
    port.release_shape(id)
    base.release_shape(raw.shape_id)
    let plain = StyledText::new(
      source,
      style.with_virtual_text(pieces).with_virtual_text([]),
      w,
    )
    let a = port.shape_styled(plain)
    let b = TextLayoutPort::shape_styled(base, plain)
    assert_true(a.lines == b.lines)
    assert_eq(a.width_pt, b.width_pt)
    assert_eq(a.height_pt, b.height_pt)
    for i, line in a.lines {
      let start = line.utf16_start
      let end = start + line.utf16_len
      for o in start..<(end + 1) {
        let x = base.caret_x_for_utf16(b.shape_id, i, o).unwrap()
        assert_eq(port.caret_x_for_utf16(a.shape_id, i, o), Some(x))
        assert_eq(
          port.utf16_for_x(a.shape_id, i, x),
          base.utf16_for_x(b.shape_id, i, x),
        )
        assert_eq(
          port.glyph_utf16_for_x(a.shape_id, i, x),
          base.glyph_utf16_for_x(b.shape_id, i, x),
        )
        assert_eq(
          port.line_spans(SpanQuery::new(a.shape_id, i, o, end)),
          TextLayoutPort::line_spans(
            base,
            SpanQuery::new(b.shape_id, i, o, end),
          ),
        )
      }
    }
    port.release_shape(a.shape_id)
    base.release_shape(b.shape_id)
  }
}

///|
test "projection belongs to a live shape, selection skips insertions and caret separates hints from ghost" {
  let base = DeterministicMetricsShaper::new()
  let p : Projector = { base, shapes: Map([]), epoch: Ref(1U), }
  let port = p as &TextLayoutPort
  let piece : VirtualText = {
    at: 1,
    text: "int",
    color: @nb.Color::rgb(80, 90, 100),
    ghost: false,
  }
  let shape = (pieces : Array[VirtualText]) => {
    port.shape_styled(
      StyledText::new("ab", TextStyle::default().with_virtual_text(pieces), -1),
    )
  }
  let old = shape([piece])
  let next = shape([{ ..piece, ghost: true, }, piece])
  let id = next.shape_id
  assert_true(id != old.shape_id)
  let spans = port.line_spans(SpanQuery::new(id, 0, 0, 2))
  assert_eq(spans.length(), 2)
  let x = port.caret_x_for_utf16(id, 0, 1).unwrap()
  assert_true(spans[0].1 < x && x < spans[1].0)
  assert_eq(Some(x), base.caret_x_for_utf16(id, 0, 4))
  port.release_shape(old.shape_id)
  assert_true(p.shapes.get(old.shape_id) is None)
  assert_true(p.shapes.get(id) is Some(_))
  base.bump_font_epoch() |> ignore
  port.font_epoch() |> ignore
  assert_true(p.shapes.is_empty())
}
