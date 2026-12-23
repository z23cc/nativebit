///|
/// The mock decoder only needs the PNG header.
fn picture_header(w : Int32, h : Int32) -> Bytes {
  Bytes::makei(widget_png.length(), i => {
    match i {
      18 => (w >> 8).to_byte()
      19 => w.to_byte()
      22 => (h >> 8).to_byte()
      23 => h.to_byte()
      _ => widget_png[i]
    }
  })
}

///|
test "an avatar group keeps its names and size through portrait, square and missing pictures" {
  let (f, _) = picture_fx()
  let portrait = @signal.ImageSource::Data("portrait", picture_header(16, 32))
  let square = @signal.ImageSource::Data("square", picture_header(32, 32))
  let photo : @signal.Signal[@signal.ImageSource?] = f.scope.signal(None)
  let group = f.ui.avatar_group(
    f.scope,
    f.root,
    "Team",
    () => ["Ada Lovelace"],
    images=() => [photo.get()],
  )
  f.picture_frames()
  let scene = f.scene()
  let disc = scene.children_ids(group.id())[0]
  let box = scene.abs_rect(disc).unwrap()
  for src in [Some(portrait), Some(square), None, Some(portrait)] {
    photo.set(src)
    f.picture_frames()
    assert_eq(scene.abs_rect(disc), Some(box))
    let children = scene.children_ids(disc)
    let letters = scene.text_of(children[0]).unwrap().0
    match src {
      Some(source) => {
        assert_eq(letters, "")
        assert_true(scene.node_surface(children[1]) is Some(_))
        let r = scene.abs_rect(children[1]).unwrap()
        assert_eq(r.w, 32.0)
        assert_eq(r.h, if source is Data("portrait", _) { 64.0 } else { 32.0 })
        assert_eq((r.x, r.y + r.h * 0.5), (box.x, box.y + 16.0))
      }
      None => {
        assert_eq(letters, "AL")
        assert_eq(children.length(), 1)
      }
    }
    let ax = ax_view(f.driver.encode_ax_packet_v6(1U).unwrap())
    assert_eq(ax.filter(r => r.label == "Ada Lovelace").length(), 1)
    assert_false(
      ax.any(r => r.role == 33U || r.label == "AL" || r.value == "AL"),
    )
  }
}

///|
test "nearby avatar sizes share one small decode of a large photo" {
  let f = fx()
  let images = @engine.MockImagePort::new()
  let pixels = @engine.MockPixelPort::new(scale=1.0)
  f.driver.set_surface_host(Some(@signal.SurfaceHost::new(pixels, images~)))
  let image = @signal.ImageSource::Data("large", picture_header(2048, 2048))
  let discs = [32.0F, 33.0F].map(size => {
    f.ui.avatar(f.scope, f.root, () => "Ada", size_pt=size, image=() => image)
  })
  f.picture_frames()
  assert_eq(images.decode_count(), 1)
  for disc in discs {
    let picture = f.scene().children_ids(disc.id())[1]
    let surface = f.scene().node_surface(picture).unwrap().surface
    assert_true(pixels.pixel(surface, 31, 31) is Some(_))
    assert_true(pixels.pixel(surface, 128, 0) is None)
  }
}

///|
test "a scrolling list of 200 avatars asks only for pictures in sight" {
  let (f, _) = picture_fx()
  let list = f.ui.surface(f.scope, f.root, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(40.0)).with_h(Pt(96.0)),
    direction: Column,
    overflow: Clip,
  })
  let asked : Array[Int32] = []
  for i in 0..<200 {
    f.ui.avatar(f.scope, list, () => "Person \{i}", image=() => {
      Load("avatar\{i}", done => {
        asked.push(i)
        done(Ok(widget_png))
      })
    })
    |> ignore
  }
  f.picture_frames()
  asked.sort()
  assert_eq(asked, [0, 1, 2])
  asked.clear()
  f.scene().set_scroll_offset(list.id(), 0.0, 197.0 * 32.0)
  f.picture_frames()
  asked.sort()
  assert_eq(asked, [197, 198, 199])
}

///|
test "an unmounted avatar ignores a late load even after its key is reused" {
  let (f, pixels) = picture_fx()
  let replies : Array[(Result[Bytes, String]) -> Unit] = []
  let child = f.scope.child()
  f.ui.avatar(child, f.root, () => "Old Name", key=20UL, image=() => {
    Load("old", done => replies.push(done))
  })
  |> ignore
  f.picture_frames()
  assert_eq(replies.length(), 1)
  child.dispose()
  let next = f.ui.avatar(f.scope, f.root, () => "New Name", key=20UL)
  f.picture_frames()
  replies[0](Ok(widget_png))
  f.picture_frames()
  assert_eq(pixels.create_count(), 0)
  assert_eq(f.zoom_ax(next).label, "New Name")
  let letters = f.scene().children_ids(next.id())[0]
  assert_eq(f.scene().text_of(letters).unwrap().0, "NN")
}
