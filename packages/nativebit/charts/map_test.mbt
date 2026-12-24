///|
test "regions keep holes and multiple islands selectable by feature" {
  let json : Json = {
    "type": "FeatureCollection",
    "features": [
      {
        "type": "Feature",
        "geometry": {
          "type": "Polygon",
          "coordinates": [
            [[0, 0], [8, 0], [8, 8], [0, 8], [0, 0]],
            [[2, 2], [6, 2], [6, 6], [2, 6], [2, 2]],
          ],
        },
      },
      {
        "type": "Feature",
        "geometry": {
          "type": "MultiPolygon",
          "coordinates": [
            [[[10, 0], [12, 0], [12, 2], [10, 2], [10, 0]]],
            [[[10, 4], [12, 4], [12, 6], [10, 6], [10, 4]]],
          ],
        },
      },
    ],
  }
  for projection in [@charts.Mercator, EqualEarth, Albers] {
    let geo = @charts.regions(json, projection~)
    let frame = geo.map_chart(i => Some(i.to_double())).frame(360, 260)
    assert_eq(frame.hits.length(), 2)
    let hole = frame.hits[0]
    assert_true(frame.nearest(hole.x, hole.y) is None)
    assert_true(frame.hits[1].color != hole.color)
    assert_true(frame.svg().contains("evenodd"))
    if projection is Mercator {
      assert_true(frame.nearest(hole.x - 86, hole.y) is Some({ row: 0, .. }))
      let second = frame.hits[1]
      for offset in [-54.0, 54.0] {
        assert_true(
          frame.nearest(second.x, second.y + offset) is Some({ row: 1, .. }),
        )
      }
    }
  }
}

///|
test "date line splits, polar vertices stay finite, malformed rings fail" {
  for projection in [@charts.Mercator, EqualEarth, Albers] {
    let p = @charts.regions(
      {
        "type": "Polygon",
        "coordinates": [[[170, 0], [-170, 0], [-170, 20], [170, 20], [170, 0]]],
      },
      projection~,
    )
    let f = p.map_chart(_ => None).frame(400, 300)
    // The automatic meridian centers this ring at 180°, away from the cut.
    assert_eq(f.nearest(200, 138) is Some(_), projection is Albers)
    assert_eq(f.hits.length(), 1)
    let pole = @charts.regions(
      {
        "type": "Polygon",
        "coordinates": [[[-90, 75], [0, 85], [90, 75], [180, 80], [-90, 75]]],
      },
      projection~,
    )
    assert_eq(pole.map_chart(_ => Some(1)).frame(320, 220).hits.length(), 1)
  }
  for
    ring in (
      [[], [[0, 0], [0, 1], [1, 1], [2, 2]], [[0, 0], [181, 0], [1, 2], [0, 0]]] :
      Array[Json]) {
    assert_true(
      (Ok(@charts.regions({ "type": "Polygon", "coordinates": [ring] })) catch {
        e => Err(e)
      })
      is Err(@charts.InvalidGeometry),
    )
  }
  let many = Json::array(Array::make(200001, Json::null()))
  assert_true(
    (Ok(@charts.regions({ "type": "Polygon", "coordinates": [many] })) catch {
      e => Err(e)
    })
    is Err(@charts.MapLimit),
  )
}

///|
test "map reads region names and values in feature order" {
  let geo = @charts.regions(
    {
      "type": "FeatureCollection",
      "features": [
        {
          "type": "Feature",
          "geometry": {
            "type": "Polygon",
            "coordinates": [[[0, 0], [0, 5], [5, 5], [5, 0], [0, 0]]],
          },
        },
        {
          "type": "Feature",
          "geometry": {
            "type": "Polygon",
            "coordinates": [[[5, 0], [5, 5], [10, 5], [10, 0], [5, 0]]],
          },
        },
      ],
    },
    projection=Mercator,
  )
  let (ui, root, _) = live_window()
  let d = ui.driver
  let node = @charts.chart(
    ui,
    root.scope(),
    root,
    () => {
      geo
      .map_chart(i => Some(i.to_double()))
      .describe(s => if s.row == 0 { "West 0" } else { "East 1" })
    },
    alt="Sales",
  )
  settle(d)
  d.push_pointer(80, 75, Move)
  settle(d)
  assert_chart_ax(d, node, "West 0")
  assert_true(d.focus_id(node.id()))
  live_key(d, @engine.vk_right)
  assert_chart_ax(d, node, "East 1", focused=true)
}

///|
test "null geometries retain their slots and tiny coordinate overshoots clamp" {
  let empty : Json = { "type": "Feature", "geometry": Json::null() }
  let no_shape = @charts.regions(empty, projection=Albers)
    .map_chart(_ => Some(1))
    .frame(200, 200)
  assert_true(no_shape.hits.is_empty())
  let geo = @charts.regions({
    "type": "FeatureCollection",
    "features": [
      empty,
      {
        "type": "Feature",
        "geometry": {
          "type": "Polygon",
          "coordinates": [
            [
              [178, 88],
              [180.00000000000003, 88],
              [180, 90.0000001],
              [178, 90],
              [178, 88],
            ],
          ],
        },
      },
    ],
  })
  let f = geo.map_chart(i => Some(i.to_double())).frame(200, 200)
  assert_eq(f.hits.length(), 1)
  assert_eq(f.hits[0].row, 1)
}

///|
test "subdivision is bounded even on long zigzags" {
  let coords : Array[Json] = Array::makei(5001, i => {
    if i % 2 == 0 {
      [0, 0]
    } else {
      [170, 10]
    }
  })
  assert_true(
    (Ok(
      @charts.regions({
        "type": "Polygon",
        "coordinates": [Json::array(coords)],
      }),
    ) catch {
      e => Err(e)
    })
    is Err(@charts.MapLimit),
  )
}
