///|
test "linked charts brush and pan without reading the series again" {
  let (ui, root, _) = live_window()
  let sc = root.scope()
  let d = ui.driver
  let view : @signal.Signal[(Double, Double)?] = sc.signal(None)
  let enabled = sc.signal(true)
  let mut reads = 0
  let mount = () => {
    @charts.chart(
      ui,
      sc,
      root,
      () => {
        @charts.plot(
          101,
          [
            @charts.line(i => {
              reads += 1
              Some(i.to_double())
            }),
          ],
          format_x=x => x.to_int().to_string(),
        )
      },
      alt="Sales",
      height=94,
      domain=() => view.get(),
      on_domain=v => view.set(v),
      enabled=() => enabled.get(),
    )
  }
  let a = mount()
  let b = mount()
  settle(d)
  assert_chart_ax(d, b, "0 – 100")
  let drag = (x : Float, y : Float) => {
    d.push_pointer(x, 40, Down)
    d.push_pointer(y, 40, Move)
    d.push_pointer(y, 40, Up)
  }
  drag(63, 208)
  settle(d)
  assert_true(view.get() is Some(_))
  assert_chart_ax(d, b, "20 – 70")
  drag(150, 92)
  settle(d)
  assert_chart_ax(d, b, "30 – 80")
  assert_true(d.focus_id(a.id()))
  d.push_key(@signal.KeyInput::chord(0U, '=')) |> ignore
  settle(d)
  assert_true(view.get() is Some((lo, hi)) && (hi - lo - 25).abs() < 0.01)
  d.push_key(@signal.KeyInput::key(@engine.vk_right, mods=@engine.mod_shift))
  |> ignore
  settle(d)
  assert_true(view.get() is Some((lo, _)) && lo > 47)
  d.push_key(@signal.KeyInput::chord(0U, '0')) |> ignore
  settle(d)
  assert_true(view.get() is None)
  assert_true(d.push_scroll(150, 40, 0, -100))
  settle(d)
  let (lo, hi) = view.get().unwrap()
  assert_true(d.push_pinch(150, 40, 1, Began))
  d.push_pinch(150, 40, 2, Changed) |> ignore
  d.push_pinch(150, 40, 1, Ended) |> ignore
  settle(d)
  assert_true(view.get() is Some((x, y)) && y - x < hi - lo)
  assert_eq(reads, 202)
  enabled.set(false)
  view.set(None)
  settle(d)
  drag(20, 220)
  d.push_scroll(130, 40, 0, -120) |> ignore
  settle(d)
  assert_true(view.get() is None)
}

///|
test "zoom retains extremes and row indices, including on reversed axes" {
  let p = @charts.plot(
    10000,
    [
      @charts.line(i => {
        Some(if i == 4097 { -200 } else if i == 4098 { 600 } else { 3 })
      }),
    ],
    x=@charts.point(reverse=true),
  ).indexed()
  let f = p.frame(300, 200, domain=(2000, 8000))
  assert_true(f.hits.length() <= 1204)
  for i in [4097, 4098] {
    assert_true(f.hits.any(h => h.row == i))
  }
  assert_true(f.hits[0].x > f.hits[1].x)
  for bad in [(@double.not_a_number, 0.0), (0.0, @double.infinity), (7.0, 6.0)] {
    assert_eq(
      p.frame(300, 200, domain=bad).hits.length(),
      p.frame(300, 200).hits.length(),
    )
  }
}
