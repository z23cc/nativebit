///|
test "a viewer whose list ran empty says so and shows no picture, whatever the cache holds" {
  let m = media_fx(4)
  m.f.driver.image_cache().put("", widget_png)
  m.size = (900.0, 640.0)
  m.show(3)
  let items = m.items.peek()
  m.items.set([])
  m.frames()
  let ax = m.ax()
  assert_eq(ax.filter(r => r.role == 23U).map(r => r.label), ["No pictures"])
  assert_eq(ax.filter(r => r.role == 22U).map(r => r.label), ["No pictures"])
  assert_false(m.f.scene().is_valid(m.part(0x4D565043UL)))
  assert_false(m.f.driver.pictures_pending())
  assert_false(m.f.driver.ext_needs_frame())
  m.items.set(items)
  m.frames()
  assert_true(m.ax().any(r => r.role == 22U && r.label == "4 of 4"))
  assert_true(m.f.scene().node_surface(m.part(0x4D565043UL)) is Some(_))
}

///|
test "another picture at the same index starts fitted, and refused navigation keeps the zoom" {
  let wide = (key : String, w : Int32) => {
    @widgets.MediaItem::new(Data(key, picture_header(w, 400)), alt=key)
  }
  let m = media_fx(0)
  let refuse = m.f.scope.signal(true)
  let calls = Ref(0)
  m.items.set([wide("a", 800), wide("b", 800)])
  m.f.ui.media_viewer(
    m.f.scope,
    80UL,
    () => true,
    () => m.items.get(),
    () => m.index.get(),
    i => {
      calls.val += 1
      if !refuse.peek() {
        m.index.set(i)
      }
    },
    _ => (),
  )
  |> ignore
  m.frames()
  let zoom = () => {
    let id = m.f.scene().find_unique_by_key(part_key_of(80UL, 0x4D565043UL))
    m.f.scene().window_rect(id).unwrap().w
  }
  let fitted = zoom()
  assert_true(fitted < 480.0)
  m.f.driver.push_key(@signal.KeyInput::chord(0U, '1')) |> ignore
  m.frames()
  assert_eq(zoom(), 800.0)
  m.key(@engine.vk_right)
  assert_eq((calls.val, zoom()), (1, 800.0))
  m.items.set([wide("new", 1600), m.items.peek()[1]])
  m.frames()
  assert_eq(zoom(), fitted)
}

///|
test "thumbnails come from the cache of the viewer" {
  let m = media_fx(0)
  let cache = @signal.ImageCache::new()
  let full = @signal.ImageSource::Data("a", widget_png)
  cache.put("t", widget_png)
  let items = [
    @widgets.MediaItem::new(full, alt="A", thumb=Key("t")),
    @widgets.MediaItem::new(full, alt="B", thumb=Key("t")),
  ]
  m.f.ui.media_viewer(
    m.f.scope,
    80UL,
    () => true,
    () => items,
    () => 0,
    _ => (),
    _ => (),
    cache~,
  )
  |> ignore
  m.size = (900.0, 640.0)
  m.frames()
  let scene = m.f.scene()
  let child = (id : @engine.StableId) => scene.children_ids(id)[0]
  let thumb = scene.find_unique_by_key(part_key_of(80UL, 0x4D565448UL))
  assert_true(scene.node_surface(child(child(child(thumb)))) is Some(_))
  assert_eq(m.f.driver.image_cache().length(), 0)
}

///|
test "a long caption takes three lines and leaves the picture room in a small window" {
  let words = Array::make(20, "This is the caption. ").join("")
  let m = media_fx(2, make=i => {
    @widgets.MediaItem::new(
      Data("img\{i}", widget_png),
      alt="Test",
      caption=words,
    )
  })
  m.size = (340.0, 320.0)
  m.show(0)
  let scene = m.f.scene()
  let rect = (salt : UInt64) => scene.window_rect(m.part(salt)).unwrap()
  assert_true(rect(0x4D565354UL).h >= 100.0)
  let next = rect(0x4D564E58UL)
  let panel = rect(0x4D564E4CUL)
  assert_true(next.y + next.h <= panel.y + panel.h)
  let caption = scene.children_ids(m.part(0x4D564350UL))[0]
  assert_eq(scene.shaped_paragraph(caption).unwrap().lines.length(), 3)
  assert_true(scene.is_text_truncated(caption))
}

///|
test "a neighbour that never answers leaves the window settled" {
  let m = media_fx(2, make=i => {
    if i == 0 {
      @widgets.MediaItem::new(Data("ready", widget_png), alt="Ready")
    } else {
      @widgets.MediaItem::new(Load("never", _ => ()), alt="Pending")
    }
  })
  m.show(0)
  assert_false(m.f.driver.pictures_pending())
  assert_false(m.f.driver.ext_needs_frame())
  m.key(@engine.vk_right)
  assert_true(m.f.driver.pictures_pending())
}

///|
test "without a budget only the picture in view is held, and none after closing" {
  let m = media_fx(0)
  let cache = @signal.ImageCache::new(budget_bytes=0L)
  let index = m.f.scope.signal(0)
  let open = m.f.scope.signal(true)
  let items = Array::makei(40, i => {
    @widgets.MediaItem::new(Data("m\{i}", widget_png), alt="A")
  })
  m.f.ui.media_viewer(
    m.f.scope,
    80UL,
    () => open.get(),
    () => items,
    () => index.get(),
    i => index.set(i),
    _ => open.set(false),
    cache~,
  )
  |> ignore
  let mut one = 0L
  for i in 0..<40 {
    index.set(i)
    m.frames()
    assert_false(m.f.driver.ext_needs_frame())
    if i == 1 {
      one = cache.used_bytes()
    }
    if i > 1 && i < 39 {
      assert_eq(cache.used_bytes(), one)
    }
  }
  assert_true(cache.length() <= 3)
  open.set(false)
  m.frames()
  assert_eq(cache.length(), 0)
  assert_false(m.f.driver.ext_needs_frame())
}

///|
test "Escape closes the upper of two viewers only, and focus goes back to the lower one" {
  let m = media_fx(2)
  let upper = m.f.scope.signal(false)
  m.f.ui.media_viewer(
    m.f.scope,
    80UL,
    () => upper.get(),
    () => m.items.get(),
    () => 0,
    _ => (),
    _ => upper.set(false),
  )
  |> ignore
  m.show(0)
  let start = m.f.focused()
  upper.set(true)
  m.frames()
  m.key(@engine.vk_right)
  assert_eq(m.index.peek(), 0)
  assert_eq(
    m.f.focused(),
    m.f.scene().find_unique_by_key(part_key_of(80UL, 0x4D564E4CUL)),
  )
  m.key(@engine.vk_escape)
  assert_eq((upper.peek(), m.open.peek()), (false, true))
  assert_eq(m.f.focused(), start)
}
