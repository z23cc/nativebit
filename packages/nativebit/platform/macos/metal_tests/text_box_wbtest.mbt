///|
test "CoreText gives the box its full advance and splits hits at the middle" {
  let p = CutProbe::new()
  defer p.app.destroy()
  for before in ["T", "V", "f", "ff", "中", "」", "。", "，", "אב"] {
    let rtl = before == "אב"
    let i = before.length()
    let run = @engine.TextRun::inline_box(i, 23.25, 14, 6)
    let text = before + "\u{FFFC}" + (if rtl { "ג" } else { "a" })
    let (s, id) = p.label(text, 200, sixteen_pt().with_runs([run]))
    let shape = s.shaped_of(id).unwrap().shape_id
    let x = s.inline_box_rect(p.shaper, id, i).unwrap().x
    let a = p.shaper.caret_x_for_utf16(shape, 0, i).unwrap()
    let b = p.shaper.caret_x_for_utf16(shape, 0, i + 1).unwrap()
    assert_eq((a.min(b), a.max(b)), (x, x + 23.25), msg=before)
    assert_eq(a > b, rtl)
    let hit = dx => p.shaper.utf16_for_x(shape, 0, x + dx).unwrap()
    assert_eq((hit(11), hit(12)), if rtl { (i + 1, i) } else { (i, i + 1) })
  }
}

///|
test "CoreText keeps the punctuation after a wrapped box" {
  let p = CutProbe::new()
  defer p.app.destroy()
  for (text, i) in [("xx (\u{FFFC}),", 4), ("中文\u{FFFC}，", 2)] {
    let run = @engine.TextRun::inline_box(i, 24, 14, 6)
    let (s, id) = p.label(text, 50, sixteen_pt().with_runs([run]))
    let lines = s.shaped_of(id).unwrap().lines
    assert_eq(lines.length(), 2)
    assert_true(lines[1].utf16_start <= i)
    assert_eq(lines[1].utf16_start + lines[1].utf16_len, text.length())
  }
}

///|
test "Metal draws the ellipsis after the box but no ink inside it" {
  let p = CutProbe::new()
  defer p.app.destroy()
  let target = @macos_host.OffscreenTarget::new(p.app, 300, 100)
  defer target.destroy()
  let style = sixteen_pt(wrap=false)
    .with_format(ellipsis=true)
    .with_runs([@engine.TextRun::inline_box(0, 32, 14, 6)])
  let (s, id) = p.label("\u{FFFC}abcdefgh", 50, style)
  let line = s.shaped_of(id).unwrap().lines[0]
  assert_eq(line.utf16_len, 1)
  assert_true(line.cut is Dotted)
  let black = @nb.Color::rgb(0, 0, 0)
  assert_eq(target.submit_packet(s.encode(300, 100, 1, black)), Accepted)
  let px = target.read_all_rgba()
  let mut dots = 0
  for y in 0..<30 {
    for x in 0..<50 {
      if px[(300 * y + x) * 4].to_int() > 0 {
        assert_true(x >= 32)
        dots += 1
      }
    }
  }
  assert_true(dots > 0)
}
