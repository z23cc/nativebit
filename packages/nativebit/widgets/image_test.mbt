///|
let widget_png = b"\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR\x00\x00\x00\x28\x00\x00\x00\x14"

///|
fn picture_fx(w~ : Float = 480.0) -> (Fx, @engine.MockPixelPort) {
  let f = fx(w~)
  let pixels = @engine.MockPixelPort::new()
  f.driver.set_surface_host(
    Some(@signal.SurfaceHost::new(pixels, images=@engine.MockImagePort::new())),
  )
  (f, pixels)
}

///|
fn Fx::picture_frames(self : Fx) -> Unit raise {
  let shaper = @engine.DeterministicMetricsShaper::new()
  for _ in 0..<4 {
    let result = self.driver.frame_ext(
      shaper,
      viewport_w=480.0,
      viewport_h=640.0,
    )
    assert_true(result is (Staged(Accepted) | Unchanged))
  }
  assert_false(self.driver.ext_needs_frame())
}

///|
fn Fx::picture_label(self : Fx, node : @signal.NodeHandle) -> String raise {
  // Fx.ax() would submit a base-only frame with an extension installed.
  let records = ax_view(self.driver.encode_ax_packet_v7(1U).unwrap())
  let id = node.id()
  let packed = (id.gen.to_uint64() << 32) | id.idx.to_uint64()
  for record in records {
    if record.packed == packed {
      // NBAX v7 image.
      assert_eq(record.role, 33U)
      return record.label
    }
  }
  fail("missing picture label")
}

///|
test "image fits centre the visible surface inside the rounded, labelled frame" {
  let cases : Array[(@widgets.ImageFit, Float, Float, Float, Float)] = [
    (Contain, 0.0, 15.0, 100.0, 50.0),
    (Cover, -30.0, 0.0, 160.0, 80.0),
    (Fill, 0.0, 0.0, 100.0, 80.0),
    (Natural, 30.0, 30.0, 40.0, 20.0),
  ]
  for (fit, x, y, w, h) in cases {
    let (f, _) = picture_fx()
    let node = f.ui.image(
      f.scope,
      f.root,
      () => Data("photo", widget_png),
      fit~,
      key=12UL,
      radius=6.0,
      alt="Portrait",
      layout=@engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(80.0)),
    )
    f.picture_frames()
    let scene = f.scene()
    let frame = scene.abs_rect(node.id()).unwrap()
    let children = scene.children_ids(node.id())
    assert_eq(children.length(), 1)
    assert_true(scene.node_surface(children[0]) is Some(_))
    let rect = scene.abs_rect(children[0]).unwrap()
    assert_eq(
      (rect.x - frame.x, rect.y - frame.y, rect.w, rect.h),
      (x, y, w, h),
    )
    assert_true(
      has(scene.control_flags_of(node.id()), @engine.ctrl_clip_rounded),
    )
    assert_eq(
      scene.resolved_paint(node.id()).unwrap().radius,
      @nb.Corners::all(6.0),
    )
    assert_eq(f.picture_label(node), "Portrait")
  }
}

///|
test "image auto sides use intrinsic dimensions and ratio in both directions" {
  let auto = @engine.LayoutStyle::default()
  for
    (layout, expected) in [
      (auto, (40.0F, 20.0F)),
      (auto.with_w(Pt(90.0)), (90.0F, 45.0F)),
      (auto.with_h(Pt(35.0)), (70.0F, 35.0F)),
    ] {
    let (f, _) = picture_fx()
    let node = f.ui.image(
      f.scope,
      f.root,
      () => Data("photo", widget_png),
      alt="",
      layout~,
    )
    f.picture_frames()
    let rect = f.scene().abs_rect(node.id()).unwrap()
    assert_eq((rect.w, rect.h), expected)
  }
}

///|
test "custom placeholders receive loading and failure, then leave when the image arrives" {
  let (f, _) = picture_fx()
  let answers : Array[(Result[Bytes, String]) -> Unit] = []
  let seen : Array[@signal.ImageStatus] = []
  let node = f.ui.image(
    f.scope,
    f.root,
    () => Load("photo", done => answers.push(done)),
    alt="Portrait",
    layout=@engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(80.0)),
    placeholder=(scope, status) => {
      seen.push(status)
      f.ui.new_box(scope, 42UL)
    },
  )
  f.picture_frames()
  assert_eq(seen, [Loading(None)])
  answers[0](Err("offline"))
  f.picture_frames()
  assert_eq(seen, [Loading(None), Failed(NotLoaded("offline"))])
  f.driver.image_cache().reload("photo")
  f.picture_frames()
  assert_eq(seen, [Loading(None), Failed(NotLoaded("offline")), Loading(None)])
  answers[1](Ok(widget_png))
  f.picture_frames()
  let children = f.scene().children_ids(node.id())
  assert_eq(children.length(), 1)
  assert_true(f.scene().node_surface(children[0]) is Some(_))
  assert_eq(seen.length(), 3)
}

///|
test "an image without a size has its final one in the first settled frame" {
  let (f, _) = picture_fx()
  let node = f.ui.image(
    f.scope,
    f.root,
    () => Data("photo", widget_png),
    alt="",
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  for _ in 0..<8 {
    guard f.driver.frame_ext(shaper, viewport_w=480.0, viewport_h=640.0)
      is Staged(Accepted) &&
      f.driver.ext_needs_frame() else {
      break
    }
  }
  assert_false(f.driver.ext_needs_frame())
  let scene = f.scene()
  let size = fn(id : @engine.StableId) {
    let r = scene.abs_rect(id).unwrap()
    (r.w, r.h)
  }
  assert_eq(size(node.id()), (40.0, 20.0))
  assert_eq(size(scene.children_ids(node.id())[0]), (40.0, 20.0))
}

///|
test "an image without a size makes room for the picture before it is decoded" {
  let f = fx()
  let images = @engine.MockImagePort::new()
  images.hold()
  f.driver.set_surface_host(
    Some(@signal.SurfaceHost::new(@engine.MockPixelPort::new(), images~)),
  )
  let node = f.ui.image(
    f.scope,
    f.root,
    () => Data("photo", widget_png),
    alt="",
    layout=@engine.LayoutStyle::default().with_w(Pt(90.0)),
  )
  let size = fn() {
    let r = f.scene().abs_rect(node.id()).unwrap()
    (r.w, r.h)
  }
  f.picture_frames()
  assert_eq(size(), (90.0, 45.0))
  assert_eq(images.open_count(), 1)
  images.finish()
  f.picture_frames()
  assert_eq(size(), (90.0, 45.0))
  assert_eq(f.scene().children_ids(node.id()).length(), 1)
}

///|
test "a failure placeholder is rebuilt when the error changes" {
  let (f, _) = picture_fx()
  let key = f.scope.signal("a")
  let seen : Array[@signal.ImageStatus] = []
  f.ui.image(
    f.scope,
    f.root,
    () => Key(key.get()),
    alt="Portrait",
    layout=@engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(80.0)),
    placeholder=(scope, status) => {
      seen.push(status)
      f.ui.new_box(scope, 42UL)
    },
  )
  |> ignore
  f.picture_frames()
  let count = seen.length()
  key.set("b")
  f.picture_frames()
  assert_eq(seen.length(), count + 1)
  assert_true(seen[count - 1] != seen[count])
}

///|
/// A looping 40 by 20 GIF of two 30 ms frames.
let widget_gif : Bytes = {
  let frame = b"\x21\xf9\x04\x00\x03\x00\x00\x00\x2c\x00\x00\x00\x00\x28\x00\x14\x00\x00\x02\x01\x00\x00"
  b"GIF89a\x28\x00\x14\x00\x00\x00\x00\x21\xff\x0bNETSCAPE2.0\x03\x01\x00\x00\x00" +
  frame +
  frame +
  b"\x3b"
}

///|
test "an animation rests while only the empty part of its box is in sight" {
  let (f, pixels) = picture_fx()
  let scene = f.scene()
  let pt = fn(w : Float, h : Float) {
    @engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h))
  }
  let clip = f.ui.new_box(f.scope, 50UL, layout={
    ..pt(40.0, 30.0),
    direction: Column,
    overflow: Clip,
  })
  assert_true(f.root.append(clip))
  // The picture is at 40 to 60 points of 100.
  let node = f.ui.image(f.scope, clip, () => Data("gif", widget_gif), alt="", layout={
    ..pt(40.0, 100.0),
    flex_shrink: 0.0,
  })
  let at = fn(ms : UInt64, y : Float) raise {
    scene.set_scroll_offset(clip.id(), 0.0, y)
    f.driver.set_frame_time_ns(ms * 1_000_000UL)
    f.picture_frames()
  }
  at(1000UL, 35.0)
  let picture = scene.children_ids(node.id())[0]
  assert_true(scene.node_surface(picture) is Some(_))
  assert_eq(f.driver.picture_wait_ms(-1), 30)
  let uploads = pixels.upload_count()
  at(1010UL, 65.0)
  assert_eq(f.driver.picture_wait_ms(-1), -1)
  f.driver.set_frame_time_ns(5_000_000_000UL)
  assert_eq(f.driver.picture_wait_ms(-1), -1)
  assert_false(f.driver.ext_needs_frame())
  assert_eq(pixels.upload_count(), uploads)
  at(5010UL, 35.0)
  assert_eq(pixels.upload_count(), uploads + 1)
  assert_eq(f.driver.picture_wait_ms(-1), 30)
}

///|
test "Ui.effect paints its box where the window has no effects" {
  let (f, _) = picture_fx()
  let node = f.ui.effect(
    f.scope,
    f.root,
    @effect.Effect::new(p => @effect.V4::rgb(p.uv().x, 0.0, 0.0)),
    paint=_ => {
      ..@engine.PaintStyle::default(),
      bg: @nb.Color::rgb(10, 20, 30),
    },
    alt="Water",
    layout=@engine.LayoutStyle::default().with_w(Pt(12.0)).with_h(Pt(8.0)),
  )
  f.picture_frames()
  assert_true(f.scene().node_surface(node.id()) is None)
  assert_eq(
    f.scene().resolved_paint(node.id()).unwrap().bg,
    @nb.Color::rgb(10, 20, 30),
  )
  assert_eq(f.picture_label(node), "Water")
}

///|
test "Ui.canvas attaches the drawing to a labelled node of the requested size" {
  let (f, pixels) = picture_fx()
  let node = f.ui.canvas(
    f.scope,
    f.root,
    size => {
      let buf = size.buffer()
      buf.set(11, 7, @nb.Color::rgb(10, 20, 30))
      buf
    },
    alt="Waveform",
    key=13UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(12.0)).with_h(Pt(8.0)),
  )
  f.picture_frames()
  let spec = f.scene().node_surface(node.id()).unwrap()
  assert_eq(
    pixels.pixel(spec.surface, 11, 7),
    Some((b'\x1e', b'\x14', b'\x0a', b'\xff')),
  )
  assert_true(pixels.pixel(spec.surface, 12, 7) is None)
  assert_eq(f.picture_label(node), "Waveform")
}

///|
test "a web image on desktop uses the ordinary source and its aspect ratio" {
  let (f, _) = picture_fx()
  let seen = Ref("")
  let frame = f.ui.web_image(
    f.scope,
    f.root,
    Address(url => {
      seen.val = url
      Data("shore", widget_png)
    }),
    "https://example.com/shore",
    alt="Shoreline",
    layout=@engine.LayoutStyle::default().with_w(Pt(124)),
  )
  f.picture_frames()
  assert_eq(seen.val, "https://example.com/shore")
  assert_eq(f.picture_label(frame), "Shoreline")
  assert_eq(f.scene().abs_rect(frame.id()).unwrap().h, 62.0)
}
