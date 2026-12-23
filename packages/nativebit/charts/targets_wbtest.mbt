///|
test "axis captions reserve room for the full number, CJK day and category" {
  let f = plot(
    4,
    [line(i => Some([1200000.0, 2500000, 1900000, 3400000][i]))],
    format_x=i => ["周一", "周二", "周三", "周四"][i.to_int()],
    format_y=v => v.to_int().to_string(),
  ).frame(400, 200)
  assert_true(
    f.labels.any(l => l.text == "周四" && l.w >= 22 && l.x + l.w <= 400),
  )
  assert_true(f.labels.any(l => l.text == "2000000" && l.w >= 42))
  let h = plot(
    3,
    [bar(i => Some(i.to_double() + 1))],
    x=linear(),
    y=band(categories=["Engineering", "Customer success", "Marketing"]),
  ).frame(400, 200)
  assert_true(
    h.labels.any(l => {
      l.text == "Customer success" && l.w >= 80 && l.x + l.w <= h.box.x
    }),
  )
}

///|
test "endpoints and maxima keep their names on lines, bars and pies" {
  let v : Value = i => Some([10.0, 40, 25, 38, 12][i])
  let names = (i : Int32) => "v" + i.to_string()
  let l = plot(5, [line(v)], label=names).frame(400, 240)
  let b = plot(5, [bar(v)], x=band(), label=names).frame(400, 240)
  let p = plot(3, pie_chart(3, _ => Some(1)).marks, label=names).frame(400, 240)
  assert_eq(
    (l.labels.length(), b.labels.length(), p.labels.length()),
    (5, 5, 3),
  )
  for f in [l, b, p] {
    for h in f.hits {
      assert_true(
        f.labels.any(c => {
          c.text == names(h.row) &&
          c.x >= 0 &&
          c.x + c.w <= 400 &&
          c.y >= 0 &&
          c.y + 16 <= 240
        }),
      )
    }
  }
}

///|
test "bar hits use the visible intersection when the domain clips either end" {
  for across in [false, true] {
    let make = (lo : Double, hi : Double) => {
      let a = linear(domain=(lo, hi))
      plot(
        3,
        [bar(i => Some([80.0, 30, 120][i]))],
        x=if across { a } else { band() },
        y=if across { band() } else { a },
      ).frame(300, 200)
    }
    let f = make(50, 100)
    assert_eq(f.hits.map(h => h.row), [0, 2])
    let g = make(0, 50)
    assert_eq(g.hits.map(h => h.row), [0, 1, 2])
    for h in [f.hits[1], g.hits[2]] {
      if across {
        assert_eq((h.x, h.w), (f.box.x + f.box.w / 2, f.box.w))
      } else {
        assert_eq((h.y, h.h), (f.box.y + f.box.h / 2, f.box.h))
      }
    }
  }
}

///|
test "scatter series at opposite edges have distinct selections for the same row" {
  let f = plot(
    2,
    [
      grid(),
      dot(i => Some([10.0, 20][i]), x=_ => Some(0)),
      dot(i => Some([90.0, 80][i]), x=_ => Some(100)),
    ],
    x=linear(),
  ).frame(400, 200)
  let a = f.hits[0]
  let b = f.hits[2]
  assert_eq(f.nearest(a.x, a.y), Some({ mark: 1, row: 0, }))
  assert_eq(f.nearest(b.x, b.y), Some({ mark: 2, row: 0, }))
}

///|
test "isolated Sankey rows do not consume space before a linked node" {
  let f = sankey(7, [{ source: 5, target: 6, value: 10, }]).frame(300, 200)
  assert_eq(f.hits.map(h => h.row), [5, 6])
  assert_eq(f.hits[0].y, f.hits[1].y)
  for h in f.hits {
    assert_true(h.y - h.h / 2 >= f.box.y && h.y + h.h / 2 <= f.box.y + f.box.h)
  }
}

///|
test "sparse heatmap skips holes and reaches every populated tile with arrows" {
  let f = heatmap(
    25,
    ["a", "b", "c", "d", "e"],
    ["1", "2", "3", "4", "5"],
    i => Some((i % 5).to_double()),
    i => Some((i / 5).to_double()),
    i => if i % 6 == 0 || i == 3 { Some(0.5) } else { None },
  ).frame(300, 200)
  let queue = [None]
  let seen : Map[Int32, Bool] = Map([])
  for i = 0; i < queue.length(); i = i + 1 {
    for delta in [-1, 1] {
      for vertical in [false, true] {
        if f.step(queue[i], delta, vertical) is Some(s) && !seen.contains(s.row) {
          seen[s.row] = true
          queue.push(Some(s))
        }
      }
    }
  }
  assert_eq(queue.length(), 7)
  assert_true(f.nearest(f.box.x + f.box.w / 2, f.box.y + f.box.h / 10) is None)
}

///|
test "shared columns choose the closer line or the containing stack segment" {
  for
    marks in [
      [line(_ => Some(90)), line(_ => Some(10))],
      [bar(_ => Some(90), stack="a"), bar(_ => Some(10), stack="a")],
    ] {
    let f = plot(1, marks).frame(300, 200)
    let h = f.hits[1]
    assert_eq(f.nearest(h.x, h.y), Some({ mark: 1, row: 0, }))
  }
}

///|
test "point bars have width and a doji still has a body" {
  let f = plot(2, [bar(_ => Some(3))]).frame(300, 160)
  assert_true(f.hits[0].w > 0 && f.hits[0].x > f.box.x)
  let candle = candlestick_chart(1, _ => Some(4), _ => Some(6), _ => Some(2), _ => {
    Some(4)
  }).frame(300, 160)
  assert_true(candle.hits.any(h => h.mark == 2 && h.h == 1 && h.w > 0))
}

///|
test "compact charts use the full box, hidden series reserve their colors and ticks round to step" {
  let f = plot(2, [grid(), line(_ => Some(5)).shown(false), line(_ => Some(8))]).frame(
    300,
    32,
    compact=true,
  )
  assert_eq((f.box.x, f.box.y, f.box.w, f.box.h), (0.0, 0.0, 300.0, 32.0))
  assert_true(
    f.hits.length() == 2 &&
    f.hits[0].color == categorical(1) &&
    f.hits[0].mark == 2,
  )
  assert_eq(tick(3, 0.2).to_string(), "0.6")
}
