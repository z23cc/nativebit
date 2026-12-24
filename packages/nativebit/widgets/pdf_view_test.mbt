///|
test "PDF bounds, malformed data, password retry and cancelled password prompts" {
  let cases : Array[Array[(Float, Float)]] = [
    [],
    [(1, 0)],
    [(1, 14401)],
    [(0.0 / 0.0, 10)],
    [(1.0 / 0.0, 10)],
    Array::make(10001, (30, 30)),
  ]
  for sizes in cases {
    assert_true(
      @widgets.PdfBook::new(sizes, (_, _, _, _, _) => ()) is Err(TooLarge),
    )
  }
  let sc = @signal.Scope::root(@signal.Graph::new())
  let attempts = []
  let port = @widgets.PdfPort::{
    open: (_, _, secret, done) => {
      attempts.push(secret.length())
      done(if secret == "" { Err(Password) } else { Err(Damaged) })
    },
  }
  let mut calls = 0
  port.load(sc, b"pdf", result => if result is Err(Damaged) { calls += 1 }, password=retry => {
    retry(Some("123"))
  })
  assert_eq(attempts, [0, 3])
  assert_eq(calls, 1)
  port.load(sc, b"pdf", _ => calls += 1, password=retry => {
    sc.dispose()
    retry(Some("123"))
  })
  assert_eq(attempts, [0, 3, 0])
  assert_eq(calls, 1)
}

///|
test "PDF viewport is controlled, cancels stale renders and restores a replacement document" {
  let (f, _) = picture_fx()
  let seen = []
  let dead = []
  let replies = []
  let draw = (
    s : @signal.Scope,
    n : Int32,
    w : Int32,
    h : Int32,
    done : (Result[@engine.PixelBuffer, String]) -> Unit,
  ) => {
    seen.push(n)
    s.on_cleanup(() => dead.push(n))
    replies.push(() => done(Ok(@engine.PixelBuffer::new(w, h).unwrap())))
  }
  let make = n => {
    @widgets.PdfBook::new(Array::make(n, (480, 360)), draw).unwrap()
  }
  let doc = f.scope.signal(make(20))
  let pos = f.scope.signal(@widgets.PdfPosition::{
    page: 2,
    x: 0,
    y: 12,
    zoom: 1.5,
  })
  f.ui.pdf_viewer(f.scope, f.root, 10UL, () => doc.get(), pos, height=210)
  |> ignore
  f.picture_frames()
  assert_eq(pos.get().page, 2)
  assert_eq(seen, [2, 3])
  pos.set({ ..pos.get(), y: 23, })
  f.picture_frames()
  assert_eq(seen, [2, 3])
  pos.set({ ..pos.get(), page: 8, })
  f.picture_frames()
  assert_eq(dead.length(), 2)
  replies[0]()
  f.picture_frames()
  assert_eq(pos.get().page, 8)
  doc.set(make(12))
  f.picture_frames()
  assert_eq(pos.get().page, 8)
  assert_eq(pos.get().zoom, 1.5)
  let viewport = f.scene().find_unique_by_key(part_key_of(10UL, 10UL))
  assert_true(f.driver.focus_id(viewport))
  f.press(@engine.vk_home) |> ignore
  f.picture_frames()
  assert_eq(pos.get().page, 1)
  f.press(@engine.vk_end) |> ignore
  f.picture_frames()
  assert_eq(pos.get().page, 12)
  let labels = ax_view(f.driver.encode_ax_packet_v7(1U).unwrap()).map(r => {
    r.label
  })
  for label in ["Find", "Outline", "Prepare page for printing"] {
    assert_false(labels.contains(label))
  }
}

///|
test "PDF links, find focus and printing only after confirmation" {
  let (f, _) = picture_fx()
  let draws = []
  let doc = @widgets.PdfBook::new(
    [(240, 200), (240, 200), (240, 200)],
    (_, n, w, h, done) => {
      draws.push(n)
      done(Ok(@engine.PixelBuffer::new(w, h).unwrap()))
    },
    text=true,
    printable=true,
    outline=[("One", 1, 0)],
    layer=(_, _, done) => {
      let r = @nb.Rect::new(20, 20, 100, 20)
      done({
        boxes: [@widgets.PositionedBox::new("Forest", r)],
        links: [
          (r, Page(3)),
          (r, Url("file:///tmp/test")),
          (r, Url("https://example.org")),
        ],
      })
    },
  ).unwrap()
  let pos = f.scope.signal(@widgets.PdfPosition::{
    page: 1,
    x: 0,
    y: 0,
    zoom: 1,
  })
  let links = []
  let printed = []
  f.ui.pdf_viewer(
    f.scope,
    f.root,
    10UL,
    () => doc,
    pos,
    height=180,
    open_url=url => links.push(url),
    print=pdf => printed.push(pdf.count()),
  )
  |> ignore
  f.picture_frames()
  let labels = ax_view(f.driver.encode_ax_packet_v7(1U).unwrap()).map(r => {
    r.label
  })
  assert_true(labels.contains("Page 3"))
  assert_true(labels.contains("https://example.org"))
  assert_false(labels.contains("file:///tmp/test"))
  assert_true(links.is_empty())
  let focus = n => {
    f.driver.focus_id(f.scene().find_unique_by_key(part_key_of(10UL, n)))
  }
  assert_true(focus(10UL))
  f.driver.push_key(@signal.KeyInput::chord(f.driver.primary_mod(), 'f'))
  |> ignore
  f.picture_frames()
  assert_true(f.on(part_key_of(10UL, 7UL)))
  f.driver.push_key(@signal.KeyInput::text("Forest")) |> ignore
  f.press(@engine.vk_return) |> ignore
  f.picture_frames()
  assert_true(focus(6UL))
  f.press(@engine.vk_return) |> ignore
  f.picture_frames()
  assert_eq(printed.length(), 0)
  f.press(@engine.vk_return) |> ignore
  f.picture_frames()
  assert_eq(printed, [1])
}

///|
test "PDF page submission, page turns, thumbnail and outline switches" {
  let (f, _) = picture_fx()
  let requests = []
  let book = @widgets.PdfBook::new(
    Array::make(30, (480, 400)),
    (_, n, w, _, _) => requests.push((n, w)),
    outline=[("First", 1, 0), ("Last", 30, 1)],
  ).unwrap()
  let pos = f.scope.signal(@widgets.PdfPosition::{
    page: 1,
    x: 0,
    y: 0,
    zoom: 1,
  })
  f.ui.pdf_viewer(f.scope, f.root, 80UL, () => book, pos, height=250) |> ignore
  f.picture_frames()
  let enter = n => {
    f.driver.focus_id(f.scene().find_unique_by_key(part_key_of(80UL, n)))
    |> ignore
    f.press(@engine.vk_return) |> ignore
  }
  enter(4UL)
  f.picture_frames()
  assert_true(requests.any(x => x.1 == 104))
  enter(5UL)
  f.picture_frames()
  assert_true(
    ax_view(f.driver.encode_ax_packet_v7(1U).unwrap()).any(r => {
      r.label == "First"
    }),
  )
  enter(5UL)
  f.picture_frames()
  assert_true(
    f.driver.focus_id(f.scene().find_unique_by_key(part_key_of(80UL, 1UL))),
  )
  f.driver.push_key(@signal.KeyInput::text("12")) |> ignore
  f.press(@engine.vk_return) |> ignore
  f.picture_frames()
  assert_eq(pos.get().page, 12)
  assert_true(
    f.driver.focus_id(f.scene().find_unique_by_key(part_key_of(80UL, 10UL))),
  )
  f.press(@engine.vk_page_down) |> ignore
  f.picture_frames()
  assert_true(pos.get().y > 100)
  f.press(@engine.vk_page_up) |> ignore
  f.picture_frames()
  assert_true(pos.get().y < 1)
}

///|
test "PDF 30 zoom frames start only the initial and final rasters" {
  let (f, _) = picture_fx()
  let widths = []
  let book = @widgets.PdfBook::new([(300, 400)], (_, _, w, h, done) => {
    widths.push(w)
    done(Ok(@engine.PixelBuffer::new(w, h).unwrap()))
  }).unwrap()
  let pos = f.scope.signal(@widgets.PdfPosition::{
    page: 1,
    x: 0,
    y: 0,
    zoom: 1,
  })
  f.ui.pdf_viewer(f.scope, f.root, 91UL, () => book, pos, height=150) |> ignore
  f.driver.set_frame_time(100UL)
  f.picture_frames()
  for i in 1..<=30 {
    f.driver.set_frame_time(100UL + i.to_uint64() * 16UL)
    pos.set({ ..pos.peek(), zoom: 1.0 + i.to_double() / 30.0, })
    f.picture_frames()
  }
  f.driver.set_frame_time(800UL)
  f.picture_frames()
  assert_eq(widths, [600, 1200])
}

///|
test "PDF pages report failed rasters to assistive technology" {
  let (f, _) = picture_fx()
  let book = @widgets.PdfBook::new([(300, 400)], (_, _, _, _, done) => {
    done(Err("IO"))
  }).unwrap()
  let pos = f.scope.signal(@widgets.PdfPosition::{
    page: 1,
    x: 0,
    y: 0,
    zoom: 1,
  })
  f.ui.pdf_viewer(f.scope, f.root, 93UL, () => book, pos, height=150) |> ignore
  f.picture_frames()
  let labels = ax_view(f.driver.encode_ax_packet_v7(1U).unwrap()).map(r => {
    r.label
  })
  assert_true(labels.contains("Page 1 · Load failed"), msg=labels.join(","))
}
