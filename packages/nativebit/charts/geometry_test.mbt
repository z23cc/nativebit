///|
fn pick(mark : Int32, row : Int32) -> @charts.Selection? {
  Some({ mark, row, })
}

///|
test "linear ticks use 1, 2 and 5 steps, with mirrored and constant domains" {
  for step in [1.0, 2.0, 5.0] {
    let a = @charts.linear(domain=(0, 4 * step)).resolve(3, 180)
    assert_eq(a.ticks, [0, step, 2 * step, 3 * step, 4 * step])
  }
  let reversed = @charts.linear(reverse=true).resolve(2, 160, extent=(-2, 6))
  assert_eq(reversed.position(0), 120.0)
  let equal = @charts.linear().resolve(4, 160, extent=(7, 7))
  assert_eq(equal.position(7), 80.0)
  assert_eq(equal.ticks, [7.0])
}

///|
test "point endpoints and category bands use different spacing" {
  let points = @charts.point().resolve(4, 120)
  assert_eq((points.position(0), points.position(3)), (0.0, 120.0))
  assert_eq(@charts.point().resolve(1, 120).position(0), 60.0)
  let categories = ["A", "B", "C"]
  let bands = @charts.band(categories~, inner=0.5, outer=0.25).resolve(12, 120)
  assert_eq(bands.ticks, [0.0, 1.0, 2.0])
  assert_eq(
    (bands.position(0), bands.position(2), bands.width),
    (20.0, 100.0, 20.0),
  )
  let capped = @charts.band(
    categories~,
    inner=0.5,
    outer=0.25,
    reverse=true,
    max_width=12,
  ).resolve(12, 120)
  assert_eq(
    (capped.position(0), capped.position(2), capped.width),
    (100.0, 20.0, 12.0),
  )
}

///|
test "line gaps preserve row identity, empty viewports have no targets" {
  let values : Array[Double?] = [
    Some(2),
    None,
    Some(@double.not_a_number),
    Some(@double.infinity),
    Some(-@double.infinity),
    Some(4),
  ]
  let plot = @charts.line_chart(values.length(), i => values[i])
  let f = plot.frame(300, 160)
  assert_eq(f.hits.map(h => h.row), [0, 5])
  assert_true(f.hits[0].y > f.hits[1].y)
  assert_eq(f.nearest(290, 120), pick(1, 5))
  assert_eq(f.nearest(-1, 10), None)
  assert_true(plot.frame(0, 160).hits.is_empty())
  assert_true(plot.frame(300, 0).hits.is_empty())
}

///|
test "dual automatic axes align tick counts and zero without changing the data" {
  let left : Array[Double] = [-1, 0, 9]
  let right : Array[Double] = [-80, 0, 20]
  let marks = [
    @charts.line(i => Some(left[i])),
    @charts.line(i => Some(right[i]), secondary=true),
  ]
  let a = []
  let b = []
  let f = @charts.plot(
    3,
    marks,
    format_y=v => {
      a.push(v)
      v.to_string()
    },
    format_y2=v => {
      b.push(v)
      v.to_string()
    },
  ).frame(320, 200)
  assert_true(a.length() > 2)
  assert_eq(a.length(), b.length())
  assert_eq(f.hits.length(), 6)
  assert_eq(f.hits[1].y, f.hits[4].y)
  let unaligned = @charts.plot(3, marks, align_ticks=false).frame(320, 200)
  assert_true(unaligned.hits[1].y != unaligned.hits[4].y)
}

///|
test "grouped, stacked and range bars share the same geometry in both orientations" {
  for horizontal in [false, true] {
    let band = @charts.band()
    let value = @charts.linear(domain=(-2, 6))
    let frame = (marks : Array[@charts.Mark]) => {
      @charts.plot(
        1,
        marks,
        x=if horizontal { value } else { band },
        y=if horizontal { band } else { value },
      ).frame(250, 176)
    }
    let cross = (h : @charts.Hit) => if horizontal { h.y } else { h.x }
    let length = (h : @charts.Hit) => if horizontal { h.w } else { h.h }
    let along = (h : @charts.Hit) => if horizontal { h.x } else { -h.y }
    let grouped = frame([@charts.bar(_ => Some(2)), @charts.bar(_ => Some(4))]).hits
    assert_eq(grouped.length(), 2)
    assert_true(cross(grouped[0]) < cross(grouped[1]))
    assert_eq(length(grouped[1]), 2 * length(grouped[0]))
    let stacked = frame([
        @charts.bar(_ => Some(2), stack="s"),
        @charts.bar(_ => Some(4), stack="s"),
        @charts.bar(_ => Some(-2), stack="s"),
      ]).hits
    assert_eq(stacked.length(), 3)
    let low = stacked[0]
    let high = stacked[1]
    let neg = stacked[2]
    assert_eq(cross(low), cross(high))
    assert_eq(along(low) + length(low) / 2, along(high) - length(high) / 2)
    assert_eq(along(neg) + length(neg) / 2, along(low) - length(low) / 2)
    let range = frame([@charts.bar(_ => Some(6), base=_ => Some(2))]).hits
    assert_eq(range.length(), 1)
    assert_eq((along(range[0]), length(range[0])), (along(high), length(high)))
  }
}

///|
test "bubble nearest uses both axes and the supplied radius" {
  let f = @charts.scatter_chart(3, _ => Some(1), i => Some(i.to_double()), radius=i => {
    if i == 1 {
      None
    } else {
      Some(3 + i.to_double())
    }
  }).frame(200, 150)
  assert_eq(f.hits.map(h => h.row), [0, 2])
  assert_eq(f.hits.map(h => h.w), [6.0, 10.0])
  assert_eq(f.nearest(100, 15), pick(1, 2))
  assert_eq(f.nearest(100, 130), pick(1, 0))
}

///|
test "heatmap maps row and column independently and drops missing intensities" {
  let f = @charts.heatmap(
    4,
    ["A", "B"],
    ["X", "Y"],
    i => Some((i % 2).to_double()),
    i => Some((i / 2).to_double()),
    i => if i == 2 { None } else { Some(i.to_double() / 3) },
  ).frame(300, 200)
  assert_eq(f.hits.map(h => h.row), [0, 1, 3])
  assert_eq(f.hits[0].y, f.hits[1].y)
  assert_eq(f.hits[1].x, f.hits[2].x)
  assert_true(f.hits[0].color != f.hits[2].color)
  assert_eq(f.nearest(230, 140), pick(0, 3))
}

///|
test "pie runs clockwise from noon and donut misses its hole" {
  let pie = @charts.pie_chart(4, _ => Some(1)).frame(200, 200)
  assert_eq(pie.nearest(101, 40), pick(0, 0))
  assert_eq(pie.nearest(140, 140), pick(0, 1))
  assert_eq(pie.nearest(60, 140), pick(0, 2))
  assert_eq(pie.nearest(99, 40), pick(0, 3))
  let donut = @charts.pie_chart(2, _ => Some(1), hole=0.5).frame(200, 200)
  assert_eq(donut.nearest(110, 100), None)
  assert_eq(donut.nearest(160, 100), pick(0, 0))
  assert_eq(donut.nearest(40, 100), pick(0, 1))
  assert_eq(donut.nearest(15, 15), None)
}

///|
test "radar scales spoke lengths and selects by angle" {
  let f = @charts.radar_chart(4, i => Some(i.to_double() + 1), maximum=4).frame(
    200, 200,
  )
  assert_eq(f.hits.length(), 4)
  assert_eq(f.nearest(100, 30), pick(1, 0))
  assert_eq(f.nearest(135, 100), pick(1, 1))
  assert_eq(f.nearest(100, 140), pick(1, 2))
  assert_eq(f.nearest(60, 100), pick(1, 3))
  assert_true(((100.0 - f.hits[0].y) * 2 - (f.hits[1].x - 100)).abs() < 0.001)
}

///|
test "Sankey nodes scale with flow and ribbons do not capture hits" {
  let f = @charts.sankey(3, [
    { source: 0, target: 1, value: 1, },
    { source: 0, target: 2, value: 3, },
  ]).frame(300, 200)
  assert_eq(f.hits.length(), 3)
  for hit in f.hits {
    assert_eq(f.nearest(hit.x, hit.y), pick(0, hit.row))
  }
  assert_eq(f.hits[0].h, f.hits[1].h + f.hits[2].h)
  assert_eq(f.hits[2].h, 3 * f.hits[1].h)
  assert_eq(f.nearest(150, 100), None)
}

///|
test "treemap uses only leaf weights, including across parent boundaries" {
  let weights : Array[Double] = [100, 1, 3, 4]
  let f = @charts.treemap(4, i => Some(weights[i]), parent=i => {
    if i == 1 || i == 2 {
      Some(0)
    } else {
      None
    }
  }).frame(330, 176)
  assert_eq(f.hits.length(), 3)
  let area = Array::make(4, 0.0)
  for h in f.hits {
    assert_eq(f.nearest(h.x, h.y), pick(0, h.row))
    area[h.row] = h.w * h.h
  }
  assert_eq(area[0], 0.0)
  assert_true(area[1] > 0)
  assert_eq(area[2], area[1] * 3)
  assert_eq(area[3], area[1] * 4)
}
