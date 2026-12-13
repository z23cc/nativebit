///|
let grid_child_labels : Array[String] = ["A", "Wider", "Mid", "Tail", "Box"]

///|
fn grid_fixture(
  width : Float,
  columns : Int32,
  gap : Float,
) -> ControlsHarness[Unit, Unit] raise {
  let app : @element.App[Unit, Unit] = {
    update: fn(_, _) { () },
    view: fn(_) {
      let heights : Array[Float] = [10.0, 16.0, 12.0, 14.0, 11.0]
      let children = grid_child_labels.mapi(fn(i, label) {
        let child = if i == 4 {
          @element.div().w_pt(9.0)
        } else {
          @element.text(label, size_pt=6.0)
        }
        child.key_str(label).h_pt(heights[i]) |> ignore
        child.seal()
        child
      })
      @element.div()
      .w_pt(width)
      .child(@base.grid(children, columns~, gap~).key_str("test-grid"))
    },
    on_host: fn(_) { None },
  }
  ControlsHarness::new(app, ())
}

///|
fn grid_test_tracks(
  h : ControlsHarness[Unit, Unit],
) -> Array[Array[@nb.Rect]] raise {
  let scene = h.rt.scene()
  let grid = h.id(@element.hash_key_str("test-grid"))
  let expected_children = grid_child_labels.map(label => {
    h.id(@element.hash_key_str(label))
  })
  let actual_children = []
  let rows = scene
    .children_ids(grid)
    .map(fn(row) {
      let tracks = []
      for track in scene.children_ids(row) {
        let children = scene.children_ids(track)
        if children is [child] {
          actual_children.push(child)
          tracks.push(scene.abs_rect(track).unwrap())
        }
      }
      tracks
    })
  assert_eq(actual_children, expected_children)
  rows
}

///|
test "grid keeps equal leading tracks with uneven child widths and an incomplete row" {
  let h = grid_fixture(100.0, 3, 8.0)
  let tracks = grid_test_tracks(h)
  assert_eq(tracks.map(row => row.map(r => r.x)), [
    [0.0, 36.0, 72.0],
    [0.0, 36.0],
  ])
  assert_eq(tracks.map(row => row.map(r => r.w)), [
    [28.0, 28.0, 28.0],
    [28.0, 28.0],
  ])
  assert_eq(tracks.map(row => row.map(r => r.y)), [
    [0.0, 0.0, 0.0],
    [24.0, 24.0],
  ])
  assert_eq(h.rect(@element.hash_key_str("Box")).w, 9.0)
}

///|
test "grid shrinks horizontal gaps only after tracks reach zero and keeps vertical gaps" {
  let cases : Array[(Float, Float, Float)] = [
    (22.0, 2.0, 10.0),
    (10.0, 0.0, 5.0),
  ]
  for case in cases {
    let (width, track_width, stride) = case
    let h = grid_fixture(width, 3, 8.0)
    let tracks = grid_test_tracks(h)
    assert_eq(tracks.map(row => row.map(r => r.x)), [
      [0.0, stride, 2.0 * stride],
      [0.0, stride],
    ])
    assert_eq(tracks.map(row => row.map(r => r.w)), [
      [track_width, track_width, track_width],
      [track_width, track_width],
    ])
    assert_eq(tracks[1][0].y - (tracks[0][0].y + tracks[0][0].h), 8.0)
  }
}

///|
test "grid floors the column count at one" {
  let h = grid_fixture(40.0, 0, 8.0)
  let tracks = grid_test_tracks(h)
  assert_eq(tracks.map(row => row.map(r => r.w)), [
    [40.0],
    [40.0],
    [40.0],
    [40.0],
    [40.0],
  ])
  assert_eq(tracks.map(row => row[0].y), [0.0, 18.0, 42.0, 62.0, 84.0])
}
