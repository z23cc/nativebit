///|
test "scan selects across boxes with word and line clicks, searches and reads the same lines" {
  let (f, pixels) = picture_fx()
  let page = @widgets.PositionedPage::new([
    @widgets.PositionedBox::new("wood", @nb.Rect::new(10, 10, 40, 20)),
    @widgets.PositionedBox::new(
      "land",
      @nb.Rect::new(50, 10, 40, 20),
      before="",
    ),
    @widgets.PositionedBox::new("map", @nb.Rect::new(100, 10, 30, 20)),
    @widgets.PositionedBox::new(
      "north",
      @nb.Rect::new(10, 40, 50, 20),
      before="\n",
    ),
    @widgets.PositionedBox::new(
      "east",
      @nb.Rect::new(240, 10, 40, 20),
      before="\n",
    ),
    @widgets.PositionedBox::new(
      "south",
      @nb.Rect::new(240, 80, 50, 20),
      before="\n",
    ),
  ])
  let revealed = []
  let v = f.ui.positioned_text(f.scope, f.root, 10UL, page, on_reveal=r => {
    revealed.push(r)
  })
  f.picture_frames()
  let region = v.region
  let copies = []
  f.driver.set_clipboard_writer(
    Some((s, done) => {
      copies.push(s)
      done(Done)
    }),
  )
  for i in 1..<=3 {
    let now_ns = i.to_uint64() * 50000000UL
    f.driver.push_pointer(72, 15, Down, now_ns~)
    f.driver.push_pointer(72, 15, Up, now_ns~)
    f.picture_frames()
    if i == 2 {
      assert_eq(region.selected_text(), "woodland")
    }
    if i == 3 {
      assert_eq(region.selected_text(), "woodland map")
    }
  }
  f.drag((10, 15), (175, 85))
  f.picture_frames()
  assert_eq(region.selected_text(), "woodland map\nnorth")
  let finder = v.finder
  finder.find("dlan")
  assert_true(finder.step())
  f.picture_frames()
  let surface = f.scene().node_surface(v.node.id()).unwrap().surface
  let alpha = (x, y) => pixels.pixel(surface, x, y).unwrap().3
  assert_true(alpha(12, 45) > 0)
  assert_true(alpha(50, 15) > alpha(12, 45))
  assert_eq(alpha(200, 20), 0)
  assert_eq(revealed, [@nb.Rect::new(10, 10, 120, 20)])
  assert_eq(region.selected_text(), "woodland map\nnorth")
  region.clear()
  region.take_focus()
  f.picture_frames()
  f.press(@engine.vk_right, mods=@engine.mod_shift) |> ignore
  f.picture_frames()
  assert_eq(region.selected_text(), "w")
  f.driver.push_key(@signal.KeyInput::chord(f.driver.primary_mod(), 'a'))
  |> ignore
  f.picture_frames()
  let all = region.selected_text()
  assert_eq(all, "woodland map\nnorth\neast\nsouth")
  assert_eq(finder.plain_text(), all)
  f.driver.push_key(@signal.KeyInput::chord(f.driver.primary_mod(), 'c'))
  |> ignore
  assert_eq(copies, [all])
  assert_eq(
    ax_view(f.driver.encode_ax_packet_v7(1U).unwrap())
    .map(n => n.label)
    .join(""),
    all,
  )
}

///|
test "scan rotates, scales, supports RTL and exact stops and skips invalid boxes without renumbering" {
  let (f, pixels) = picture_fx()
  let box = (text, x) => {
    @widgets.PositionedBox::new(text, @nb.Rect::new(x, 10, 40, 20))
  }
  let page = @widgets.PositionedPage::new([
    box("", 0),
    box("nan", 0.0 / 0.0),
    box("inf", 1.0 / 0.0),
    box("neg", -1),
    box("אבגד", 10),
    @widgets.PositionedBox::new(
      "west",
      @nb.Rect::new(80, 10, 40, 15),
      angle=1.5707963,
      before="\n",
      stops=[0, 25, 30, 33, 40],
    ),
    @widgets.PositionedBox::new(
      "éast",
      @nb.Rect::new(10, 60, 40, 15),
      before="\n",
      stops=[0, 31, 40],
    ),
  ])
  let v = f.ui.positioned_text(f.scope, f.root, 11UL, page)
  let tr = {
    ..@engine.TransformStyle::default(),
    scale_x: 2,
    scale_y: 2,
    pivot_x: 0,
    pivot_y: 0,
  }
  f.driver.surface_ext().bind_transform(v.node, () => tr)
  f.picture_frames()
  assert_eq(v.finder.plain_text(), "אבגד\nwest\néast")
  assert_eq((v.region.text_items().key)(0), 5UL)
  let nn = f.scene().accepted_node(v.node.id()).unwrap()
  assert_eq(nn.local_point(98, 25), (49, 12.5))
  let before = pixels.upload_count()
  f.drag((98, 25), (60, 25))
  f.picture_frames()
  assert_eq(v.region.selected_text(), "אב")
  assert_true(pixels.upload_count() > before)
  f.drag((146, 20), (146, 60))
  f.picture_frames()
  assert_eq(v.region.selected_text(), "w")
  f.drag((20, 135), (40, 135))
  f.picture_frames()
  assert_eq(v.region.selected_text(), "é")
}

///|
test "ten thousand boxes keep a bounded AX tree in transcript order" {
  let f = fx(w=600, h=600)
  let boxes = Array::makei(10000, i => {
    let x = Float::from_int(i % 100) * 5
    let y = Float::from_int(i / 100) * 5
    @widgets.PositionedBox::new(
      if i == 5050 {
        "z"
      } else {
        "a"
      },
      @nb.Rect::new(x, y, 5, 5),
      before=if i % 100 == 0 { "\n" } else { "" },
    )
  })
  let page = @widgets.PositionedPage::new(boxes)
  let view = f.ui.positioned_text(f.scope, f.root, 20UL, page)
  f.frame()
  f.frame()
  f.drag((250, 252), (255, 252))
  f.frame()
  assert_eq(view.region.selected_text(), "z")
  view.finder.find("aza")
  assert_eq(view.finder.matches().length(), 1)
  view.region.select_all()
  let all = view.region.selected_text()
  assert_eq(all.length(), 10099)
  let ax = f.ax().filter(n => n.label != "")
  assert_true(ax.length() <= 64 && ax.length() > 1)
  assert_eq(ax.map(n => n.label).join("") == all, true)
}
