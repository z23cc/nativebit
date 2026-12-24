///|
test "svg exports the clipped paths, editable escaped labels and font" {
  let frame = @charts.plot(
    4,
    [@charts.line(i => Some(i.to_double()), curve=Natural)],
    x=@charts.linear(domain=(0, 3)),
    format_x=_ => "<&>'\"",
  ).frame(420, 130)
  let svg = frame.svg(family="A&B's")
  for
    token in [
      "clip-path=", "C", "<text ", "A&amp;B&apos;s", "&lt;&amp;&gt;&apos;&quot;",
    ] {
    assert_true(svg.contains(token), msg=svg)
  }
  assert_false(svg.contains("<image"))
}

///|
test "png replays the same paths and asks the supplied shaper for text" {
  let p = @charts.bar_chart(3, i => Some(i.to_double() + 1))
  let frame = p.frame(160, 90)
  let bitmap = @vector.Bitmap::new(320, 180)
  frame.draw(@vector.Canvas::new(bitmap, scale=2))
  assert_eq(frame.png(@vector.TextCache::new(), scale=2), bitmap.png())
  let labelled = p.describe(_ => "", label=_ => "A").frame(160, 90)
  let mut used = false
  let font = @vector.TextCache::new(glyphs=q => {
    used = q.spans[0].family == "Test"
    [
      10, 8, 2, 5, 1, 3, 1, 1, 4, 1, 0, 0, 0, 0, 5, 0, 0, 0, 1, 5, 0, 1, 5, -5, 1,
      0, -5, 4,
    ]
  })
  assert_true(labelled.png(font, scale=2, family="Test") != bitmap.png())
  assert_true(used)
  assert_true((Ok(labelled.png(font, scale=0)) catch { _ => Err(0) }) is Err(_))
  assert_true(
    (Ok(labelled.png(@vector.TextCache::new())) catch { _ => Err(0) }) is Err(_),
  )
}

///|
test "export reads the displayed frame after a domain change" {
  let (ui, root, _) = live_window()
  let sc = root.scope()
  let view : @signal.Signal[(Double, Double)?] = sc.signal(None)
  let mut saved : @charts.Frame? = None
  @charts.chart(
    ui,
    sc,
    root,
    () => @charts.line_chart(11, i => Some(i.to_double())),
    alt="Sales",
    domain=() => view.get(),
    on_frame=f => saved = f,
  )
  |> ignore
  settle(ui.driver)
  let full = saved.unwrap().svg()
  view.set(Some((4, 8)))
  settle(ui.driver)
  let current = saved.unwrap()
  assert_eq(current.hits.length(), 5)
  assert_true(full != current.svg())
  let rendered = @vector.parse_svg(current.svg())
  assert_eq(rendered.width, 300.0)
}

///|
test "two inline charts refer to their own plot clips" {
  let p = @charts.line_chart(4, i => Some(i.to_double()))
  let clip_id = (s : String) => {
    s.split("clipPath id='").to_array()[1].split("'").to_array()[0].to_owned()
  }
  let a = p.frame(200, 150, domain=(1, 3)).svg()
  let b = p.frame(400, 150, domain=(1, 3)).svg()
  let first = clip_id(a)
  let second = clip_id(b)
  assert_true(first != second)
  assert_true(a.contains("url(#\{first})"))
  assert_true(b.contains("url(#\{second})"))
}
