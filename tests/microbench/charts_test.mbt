///|
test "chart layout, hit targets, clear and raster at 800 x 300 points @2x" {
  let canvas = @vector.Canvas::new(try! @vector.Bitmap::new(1600, 600), scale=2)
  for n in [1000, 10000] {
    let values = Array::makei(n, i => {
      let x = i.to_double() * 1000 / n.to_double()
      300.0 + 200.0 * @math.sin(x * 0.03) + 40.0 * @math.sin(x * 0.13)
    })
    let p = @charts.line_chart(n, i => Some(values[i]))
    vector_sample("chart redraw \{n}", () => {
      canvas.clear()
      p.frame(800, 300, scale=2).draw(canvas)
    })
    let f = p.frame(800, 300, scale=2)
    vector_sample("chart hit \{n}", () => f.nearest(300, 120) |> ignore)
  }
}

///|
test "chart window 100k" {
  let p = @charts.line_chart(100000, i => {
    Some(@math.sin(i.to_double() * 0.0003))
  }).indexed()
  let c = @vector.Canvas::new(try! @vector.Bitmap::new(800, 300))
  let mut offset = 0.0
  vector_sample("100000 samples, pan, clear and draw 800x300", () => {
    offset += 1
    c.clear()
    p.frame(800, 300, domain=(offset, offset + 85000)).draw(c)
  })
}

///|
test "region raster 50k" {
  let coords : Array[Json] = Array::makei(49999, i => {
    let a = i.to_double() * 2 * @math.PI / 49999
    [Json::number(30.0 * @math.cos(a)), Json::number(20.0 * @math.sin(a))]
  })
  coords.push(coords[0])
  let map = @charts.regions({
    "type": "Polygon",
    "coordinates": [Json::array(coords)],
  })
  let plot = map.map_chart(_ => Some(42))
  let c = @vector.Canvas::new(try! @vector.Bitmap::new(800, 300))
  vector_sample("50000 points, simplify, clear and draw 800x300", () => {
    c.clear()
    plot.frame(800, 300).draw(c)
  })
}
