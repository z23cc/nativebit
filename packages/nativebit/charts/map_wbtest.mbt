///|
test "Albers fits the short arc in both hemispheres and handles a zero cone" {
  for
    (west, east, south, north, mid) in [
      (-126, -66, 24, 48, -96),
      (170, -150, -48, -24, -170),
      (-32, 32, -12, 12, 0),
    ] {
    let xy = (x : Int32, y : Int32) => {
      Json::array([Json::number(x.to_double()), Json::number(y.to_double())])
    }
    let data : Json = {
      "type": "Polygon",
      "coordinates": [
        [
          xy(west, south),
          xy(east, south),
          xy(east, north),
          xy(west, north),
          xy(west, south),
        ],
      ],
    }
    let auto = regions(data, projection=Albers)
    let d = (north - south).to_double() / 6
    let manual = regions(
      data,
      projection=AlbersAt(
        center=mid.to_double(),
        south=south.to_double() + d,
        north=north.to_double() - d,
      ),
    )
    assert_eq(auto.parts[0].length(), 1)
    let points = auto.parts[0][0]
    for i, point in points {
      let other = manual.parts[0][0][i]
      assert_true(
        (point.x - other.x).abs() < 0.000001 &&
        (point.y - other.y).abs() < 0.000001,
      )
    }
    assert_true((auto.bounds.x * 2 + auto.bounds.w).abs() < 0.000001)
    if mid == 0 {
      assert_true(
        (auto.bounds.w - @math.cos(8 * @math.PI / 180) * 64 * @math.PI / 180).abs() <
        0.000001,
      )
    }
  }
}

///|
test "the north edge of a wide Albers box bends through its projected midpoint" {
  let map = regions(
    {
      "type": "Polygon",
      "coordinates": [
        [[-136, 25], [-56, 25], [-56, 49], [-136, 49], [-136, 25]],
      ],
    },
    projection=AlbersAt(center=-96, south=29.5, north=45.5),
  )
  let line = map.parts[0][0]
  // At 49°N the middle lies at radius r and both ends at r·cos(40°·n).
  assert_true((map.bounds.y - 1.005789575315).abs() < 0.000001)
  assert_true(
    line.any(p => {
      p.x.abs() < 0.000001 && (p.y - 1.101947639201).abs() < 0.000001
    }),
  )
}

///|
test "the full south pole parallel follows the rim instead of hiding the equator" {
  let map = regions(
    {
      "type": "Polygon",
      "coordinates": [
        [
          [180, -80],
          [180, -90],
          [-180, -90],
          [-180, -80],
          [-60, -80],
          [60, -80],
          [180, -80],
        ],
      ],
    },
    projection=AlbersAt(center=0, south=20, north=50),
  )
  let f = map.map_chart(_ => Some(1)).frame(640, 420)
  assert_true(f.nearest(320, 125) is None)
  assert_true(map.parts[0][0].length() > 300)
}
