///|
/// The share of the pixel at `(px, py)` a rounded box covers, as the desktop
/// shaders have it (`sd_rounded_box`).
fn shader_cover(px : Double, py : Double, box : Array[Double]) -> Double {
  let (hw, hh) = (box[2] / 2.0, box[3] / 2.0)
  let (x, y) = (px - box[0] - hw, py - box[1] - hh)
  let r = if y > 0.0 {
    if x > 0.0 {
      box[6]
    } else {
      box[7]
    }
  } else if x > 0.0 {
    box[5]
  } else {
    box[4]
  }
  let r = r.clamp(min=0.0, max=hw.min(hh))
  let (qx, qy) = (x.abs() - hw + r, y.abs() - hh + r)
  let (ox, oy) = (max_d(qx, 0.0), max_d(qy, 0.0))
  let sd = max_d(qx, qy).min(0.0) + (ox * ox + oy * oy).sqrt() - r
  (0.5 - sd).clamp(min=0.0, max=1.0)
}

///|
test "what is said to be drawn is what the shaders draw a pixel of" {
  let mut seed = 7U
  let next = (n : Int32) => {
    seed = seed * 1664525U + 1013904223U
    ((seed >> 8) % n.reinterpret_as_uint()).reinterpret_as_int()
  }
  let mut hidden = 0
  let mut drawn = 0
  for _ in 0..<4000 {
    let scale = [1.0, 1.25, 2.0][next(3)]
    // A small box at a corner of up to three clips around one place.
    let (w, h) = (1 + next(14), 1 + next(14))
    let (x, y) = (next(60), next(60))
    let own = [0, 0, 4, 9][next(4)].to_double()
    let quad : NbQuad = {
      ..stroke_box(
        x.to_double(),
        y.to_double(),
        w.to_double(),
        h.to_double(),
        @nb.Color::transparent(),
      ),
      r_tl: Float::from_double(own),
      r_br: Float::from_double(own),
    }
    let clip : PixelClip = { x0: 5L, y0: 5L, x1: 55L, y1: 55L, }
    let boxes : Array[Array[Double]] = [
      [
        x.to_double(),
        y.to_double(),
        w.to_double(),
        h.to_double(),
        own,
        0.0,
        own,
        0.0,
      ],
    ]
    let rclips : Array[Float] = []
    for _ in 0..<next(4) {
      let side = () => (20 + next(40)).to_double() + 0.25 * next(4).to_double()
      let place = () => next(24).to_double() + 0.25 * next(4).to_double()
      let corner = () => next(31).to_double()
      let box = [
        place(),
        place(),
        side(),
        side(),
        corner(),
        corner(),
        corner(),
        corner(),
      ]
      boxes.push(box)
      for v in box {
        rclips.push(Float::from_double(v / scale))
      }
      rclips.push(0)
    }
    let mut most = 0.0
    for py in y.max(5)..<(y + h).min(55) {
      for px in x.max(5)..<(x + w).min(55) {
        let at = (px.to_double() + 0.5, py.to_double() + 0.5)
        let cover = boxes
          .iter()
          .fold(init=1.0, (c, b) => c.min(shader_cover(at.0, at.1, b)))
        most = max_d(most, cover)
      }
    }
    let answer = clip.shows_through(quad, rclips, scale)
    // A pixel under a fiftieth covered may count either way.
    if most == 0.0 {
      hidden += 1
      if answer {
        // Within the margin of 0.01 px: grown by that much, it does show.
        let near = boxes.map(b => {
          [
            b[0] - 0.02,
            b[1] - 0.02,
            b[2] + 0.04,
            b[3] + 0.04,
            b[4] + 0.02,
            b[5] + 0.02,
            b[6] + 0.02,
            b[7] + 0.02,
          ]
        })
        let mut close = false
        for py in y.max(5)..<(y + h).min(55) {
          for px in x.max(5)..<(x + w).min(55) {
            let at = (px.to_double() + 0.5, py.to_double() + 0.5)
            if near.iter().all(b => shader_cover(at.0, at.1, b) > 0.0) {
              close = true
            }
          }
        }
        assert_true(close)
      }
    } else {
      drawn += 1
      assert_true(answer)
    }
  }
  assert_true(hidden > 800 && drawn > 800)
}

///|
test "a watch has the answer of the last accepted frame, and draws the last encoded one" {
  let scene = Scene::new()
  let layout = LayoutStyle::default().with_w(Pt(40)).with_h(Pt(40))
  let node = scene.create_box(1UL, layout)
  scene.set_root_node(node) |> ignore
  scene.layout(40, 40, DeterministicMetricsShaper::new())
  let watch = scene.watch_drawn(node, SurfaceFit::Tile.caps())
  assert_true(scene.needs_ext_encode())
  let encode = (caps : UInt32, w : Float) => {
    scene.evaluate_springs_and_xforms(0UL) |> ignore
    scene.encode_ext(w, w, 1, @nb.Color::rgb(0, 0, 0), caps) |> ignore
    scene.draws(watch)
  }
  let accept = (caps : UInt32) => {
    let drawn = encode(caps, 40)
    scene.on_submit_result_presented(Accepted, 40, 40)
    assert_eq(watch.shown(), drawn)
    drawn
  }
  assert_true(encode(host_cap_all, 40))
  assert_false(watch.shown())
  scene.on_submit_result_presented(NeedFull, 40, 40)
  assert_false(watch.shown())
  assert_true(accept(host_cap_all))
  // Encoded and not accepted: what the window shows stays.
  assert_false(encode(31U, 40))
  assert_true(watch.shown())
  assert_false(accept(host_cap_all & host_cap_surface_tile.lnot()))
  assert_true(accept(host_cap_all))
  // Its own corner is all of it that a window of two points shows.
  let paint = (radius : Float, opacity : Float) => {
    scene.set_paint(
      node,
      Some({
        ..PaintStyle::default(),
        radius: @nb.Corners::all(radius),
        opacity,
      }),
    )
    |> ignore
  }
  paint(20, 1)
  assert_false(encode(host_cap_all, 2))
  assert_true(encode(host_cap_all, 8))
  // Less than one step of what a host blends by.
  paint(0, 0.000001)
  assert_false(accept(host_cap_all))
  paint(0, 0.01)
  assert_true(accept(host_cap_all))
  // The later watch of a node counts, and ending the earlier leaves it.
  let later = scene.watch_drawn(node, 4U)
  scene.unwatch_drawn(watch)
  assert_false(watch.shown())
  encode(host_cap_all, 40) |> ignore
  scene.on_submit_result_presented(Accepted, 40, 40)
  assert_true(later.shown() && !watch.shown())
  scene.unwatch_drawn(later)
  assert_false(scene.needs_ext_encode())
}
