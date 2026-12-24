///|
pub(all) enum PdfOpenError {
  Password
  Damaged
  TooLarge
  Unavailable
}

///|
/// One-based page and offsets within it in points. Zero zoom fits the width.
#derive(Eq)
pub(all) struct PdfPosition {
  page : Int32
  x : Double
  y : Double
  zoom : Double
}

///|
pub(all) enum PdfTarget {
  Page(Int32)
  Url(String)
}

///|
pub(all) struct PdfLayer {
  boxes : Array[PositionedBox]
  links : Array[(@nb.Rect, PdfTarget)]
}

///|
/// Callbacks run on the UI thread. Dispose the request scope to cancel.
/// Pixel buffers are tightly packed BGRA and page numbers start at one.
pub struct PdfBook {
  priv pages : Array[@nb.Rect]
  priv width : Float
  priv height : Float
  priv draw : (
    @signal.Scope,
    Int32,
    Int32,
    Int32,
    (Result[@engine.PixelBuffer, String]) -> Unit,
  ) -> Unit
  priv layer : ((@signal.Scope, Int32, (PdfLayer) -> Unit) -> Unit)?
  text : Bool
  printable : Bool
  // Title, one-based page, zero-based nesting level.
  outline : Array[(String, Int32, Int32)]
}

///|
pub fn PdfBook::count(self : PdfBook) -> Int32 {
  self.pages.length()
}

///|
pub fn PdfBook::new(
  sizes : Array[(Float, Float)],
  draw : (
    @signal.Scope,
    Int32,
    Int32,
    Int32,
    (Result[@engine.PixelBuffer, String]) -> Unit,
  ) -> Unit,
  layer? : (@signal.Scope, Int32, (PdfLayer) -> Unit) -> Unit,
  text~ : Bool = false,
  printable~ : Bool = false,
  outline~ : Array[(String, Int32, Int32)] = [],
) -> Result[PdfBook, PdfOpenError] {
  guard sizes.length() is (1..<=10000) && outline.length() <= 10000 else {
    return Err(TooLarge)
  }
  let mut width : Float = 0
  for (w, h) in sizes {
    guard w >= 1 && w <= 14400 && h >= 1 && h <= 14400 else {
      return Err(TooLarge)
    }
    width = width.max(w)
  }
  let mut height : Float = 0
  let pages = []
  for (w, h) in sizes {
    pages.push(@nb.Rect::new((width - w) * 0.5, height, w, h))
    height += h + 12
    if height > 16000000 {
      return Err(TooLarge)
    }
  }
  let outline = outline.filter(pair => {
    pair.0.length() is (1..<=512) &&
    pair.1 >= 1 &&
    pair.1 <= pages.length() &&
    pair.2 is (0..<=32)
  })
  Ok({
    pages,
    width,
    height: height - 12,
    draw,
    layer,
    text: text && layer is Some(_),
    printable,
    outline,
  })
}

///|
pub(all) struct PdfPort {
  open : (@signal.Scope, Bytes, String, (Result[PdfBook, PdfOpenError]) -> Unit) -> Unit
}

///|
/// Give each document its own scope. Cancel it on close or replacement.
/// The password callback may reply asynchronously. None cancels.
pub fn PdfPort::load(
  self : PdfPort,
  sc : @signal.Scope,
  bytes : Bytes,
  done : (Result[PdfBook, PdfOpenError]) -> Unit,
  password? : ((String?) -> Unit) -> Unit,
) -> Unit {
  guard bytes.length() is (1..<=67108864) else { return done(Err(TooLarge)) }
  fn attempt(secret : String, tries : Int32) -> Unit {
    guard !sc.is_disposed() else { return }
    (self.open)(sc, bytes, secret, result => {
      guard !sc.is_disposed() else { return }
      if result is Err(Password) && password is Some(ask) && tries < 3 {
        ask(reply => {
          if !sc.is_disposed() {
            if reply is Some(value) {
              attempt(value, tries + 1)
            } else {
              done(Err(Password))
            }
          }
        })
      } else {
        done(result)
      }
    })
  }
  attempt("", 0)
}

///|
fn PdfBook::index(self : PdfBook, y : Float) -> Int32 {
  last_before(self.count(), i => self.pages[i].y <= y).max(0)
}

///|
priv struct PdfCache {
  rows : Array[(Int32, @engine.PixelBuffer)]
  mut bytes : Int32
}

///|
fn PdfCache::remember(
  self : PdfCache,
  page : Int32,
  b : @engine.PixelBuffer,
) -> Unit {
  self.bytes += b.pixels.length()
  self.rows.push((page, b))
  while self.bytes > 33554432 {
    let (_, old) = self.rows.remove(0)
    self.bytes -= old.pixels.length()
  }
}

///|
fn PdfBook::raster(
  self : PdfBook,
  sc : @signal.Scope,
  i : Int32,
  scale : Double,
  done : (Result[@engine.PixelBuffer, String]) -> Unit,
) -> Unit {
  let r = self.pages[i]
  let k = scale
    .min(4096.0 / r.w.to_double())
    .min(4096.0 / r.h.to_double())
    .min((4194304.0 / r.w.to_double() / r.h.to_double()).sqrt())
  let w = (r.w.to_double() * k).to_int().max(1)
  let h = (r.h.to_double() * k).to_int().max(1)
  (self.draw)(sc, i + 1, w, h, result => {
    guard !sc.is_disposed() else { return }
    match result {
      Ok(b) if b.width_px == w &&
        b.height_px == h &&
        b.pixels.length() == 4 * w * h => done(result)
      _ => done(Err("PDF ×"))
    }
  })
}

///|
fn PdfBook::prepare(
  self : PdfBook,
  sc : @signal.Scope,
  i : Int32,
  done : (@pdf.PreparedPdf?) -> Unit,
) -> Unit {
  guard self.printable else { return done(None) }
  let r = self.pages[i]
  self.raster(sc, i, 2, result => {
    guard result is Ok(b) else { return done(None) }
    let doc = @pdf.PdfDocument::new((_, _, _, _) => [])
    try {
      let page = doc.page(r.w, r.h)
      page.image(@nb.Rect::new(0, 0, r.w, r.h), b)
      done(Some(doc.finish()))
    } catch {
      _ => done(None)
    }
  })
}

///|
priv struct PdfPane {
  ui : Ui
  book : PdfBook
  key : UInt64
  zoom : ZoomPan
  position : @signal.Signal[PdfPosition]
  cache : PdfCache
  query : @signal.TextBuffer
  hit : @signal.Signal[(String, Int32, Int32)]
  status : @signal.Signal[String]
  open_url : ((String) -> Unit)?
}

///|
fn PdfPane::jump(self : PdfPane, i : Int32, y~ : Float = 0) -> Unit {
  let p = self.position.peek()
  self.position.set({ ..p, page: i + 1, y: y.to_double(), x: 0, })
}

///|
fn PdfPane::sync(self : PdfPane, sc : @signal.Scope) -> Unit {
  let v = self.zoom
  let mut sent : PdfPosition? = None
  sc.effect(() => {
    let (w, h) = v.view.get()
    let p = self.position.get()
    guard w > 0 && h > 0 && v.content.get().h > 0 else { return }
    if sent != Some(p) {
      let r = self.book.pages[p.page.clamp(min=1, max=self.book.count()) - 1]
      let scale = (if p.zoom > 0 && p.zoom.is_finite() {
        p.zoom
      } else {
        w / self.book.width.to_double()
      }).clamp(min=v.min, max=v.max)
      let x = if p.x.is_finite() { p.x } else { 0 }
      let y = if p.y.is_finite() {
        p.y.clamp(min=0, max=r.h.to_double() + 12)
      } else {
        0
      }
      v.place(scale, -x * scale, -(r.y.to_double() + y) * scale) |> ignore
    }
    let r = v.visible_rect()
    let i = self.book.index(r.y + 0.01)
    let next : PdfPosition = {
      page: i + 1,
      x: r.x.to_double(),
      y: (r.y - self.book.pages[i].y).to_double(),
      zoom: v.scale(),
    }
    sent = Some(next)
    self.position.set_if_changed(next) |> ignore
  })
}

///|
fn PdfPane::paper(
  self : PdfPane,
  sc : @signal.Scope,
  i : Int32,
  thumb : Bool,
) -> @signal.NodeHandle {
  let r = self.book.pages[i]
  let ui = self.ui
  let base = @engine.LayoutStyle::default()
  let layout = if thumb {
    base.with_w(Pt(52 * r.w / r.w.max(r.h))).with_h(Pt(52 * r.h / r.w.max(r.h)))
  } else {
    base
    .with_absolute(left=Pt(r.x), top=Pt(r.y))
    .with_w(Pt(r.w))
    .with_h(Pt(r.h))
  }
  let paper = ui.new_box(sc, 0UL, layout={
    ..layout,
    overflow: Clip,
    align_items: Center,
    justify_content: Center,
  })
  paper.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(255, 255, 255), })
  })
  let id = if thumb { -i - 1 } else { i }
  let cached = self.cache.rows
    .rev_iter()
    .find_first(p => p.0 == id)
    .map(p => p.1)
  let pixels = sc.signal(cached)
  let number = sc.signal((i + 1).to_string())
  ui.text(sc, paper, () => number.get(), size=14, color=_ => {
    @nb.Color::rgb(52, 63, 80)
  })
  |> ignore
  let canvas = ui.add_box(
    sc,
    paper,
    0UL,
    layout=base.with_absolute(left=Pt(0), right=Pt(0), top=Pt(0), bottom=Pt(0)),
  )
  ui.driver.bind_canvas(
    canvas,
    _ => {
      pixels.get().unwrap_or_else(() => @engine.PixelBuffer::new(1, 1).unwrap())
    },
    own_size=true,
  )
  // Panning must not restart a pending raster at the same scale.
  let zoom = sc.memo(() => if thumb { 1.0 } else { self.zoom.scale() })
  let mut task : @signal.Scope? = None
  sc.effect(() => {
    let initial = task is None
    if task is Some(old) {
      old.dispose()
    }
    let job = sc.child()
    task = Some(job)
    let scale = if thumb {
      104.0 / r.w.to_double().max(r.h.to_double())
    } else {
      zoom.get() * 2
    }
    if pixels.peek() is Some(b) &&
      b.width_px == (r.w.to_double() * scale).to_int() &&
      b.height_px == (r.h.to_double() * scale).to_int() {
      return
    }
    let draw = () => {
      self.book.raster(job, i, scale, result => {
        match result {
          Ok(b) => {
            self.cache.remember(id, b)
            number.set((i + 1).to_string())
            pixels.set(Some(b))
          }
          Err(e) => number.set(e)
        }
      })
    }
    if initial {
      draw()
    } else {
      ui.driver.timer(job, draw).start(80)
    }
  })
  ui.driver.set_ax_role(paper, Some(Group)) |> ignore
  ui.bind_ax_label(sc, paper, () => {
    let page = ui.word(Page(i + 1), "Page \{i+1}")
    if number.get() == "PDF ×" {
      page + " · " + ui.word(LoadFailed, "Load failed")
    } else {
      page
    }
  })
  if !thumb && self.book.layer is Some(load) {
    let data : @signal.Signal[PdfLayer?] = sc.signal(None)
    load(sc, i + 1, value => if !sc.is_disposed() { data.set(Some(value)) })
    @signal.show_in(sc, paper, () => data.get() is Some(_), s => {
      let overlay = ui.new_box(
        s,
        0UL,
        layout=base.with_absolute(
          left=Pt(0),
          right=Pt(0),
          top=Pt(0),
          bottom=Pt(0),
        ),
      )
      let layer = data.peek().unwrap()
      if self.book.text {
        let t = ui.positioned_text(
          s,
          overlay,
          ui.next_key(),
          PositionedPage::new(layer.boxes),
        )
        s.effect(() => {
          let (q, page, index) = self.hit.get()
          t.finder.find(q, ignore_case=true)
          if i == page && t.finder.hits.peek().get(index) is Some(m) {
            t.finder.reveal(m) |> ignore
          }
        })
      }
      for (rect, target) in layer.links {
        let (label, open) = match target {
          Page(n) if n > 0 && n <= self.book.count() =>
            (ui.word(Page(n), "Page \{n}"), () => self.jump(n - 1))
          Url(url) if self.open_url is Some(f) &&
            url.length() <= 4096 &&
            (url.has_prefix("https://") || url.has_prefix("http://")) &&
            url.iter().all(c => c.to_int() > 32) => (url, () => f(url))
          _ => continue
        }
        let a = rect.sanitize()
        guard a.w > 0 && a.h > 0 else { continue }
        let node = ui.add_box(
          s,
          overlay,
          0UL,
          layout=base
            .with_absolute(left=Pt(a.x), top=Pt(a.y))
            .with_w(Pt(a.w))
            .with_h(Pt(a.h)),
        )
        node.bind_control_flags(() => control_flags(true, 0U))
        ui.bind_focus_ring(node)
        ui.driver.set_ax_role(node, Some(Link)) |> ignore
        ui.bind_ax_label(s, node, () => label)
        ui.driver.on_action(node, open, keys=() => [(return_chord(), open)])
        |> ignore
      }
      overlay
    })
  }
  paper
}

///|
/// Walk text only, one request per turn even for a synchronous provider.
fn PdfPane::search(self : PdfPane, sc : @signal.Scope, q : String) -> Unit {
  guard self.book.layer is Some(load) && !q.is_empty() else {
    self.hit.set(("", -1, 0))
    self.status.set("")
    return
  }
  let (last, start, n) = self.hit.peek()
  let count = self.book.count()
  let first = if last == q && start >= 0 {
    start
  } else {
    self.position.peek().page.clamp(min=1, max=count) - 1
  }
  self.status.set("…")
  fn scan(step : Int32) -> Unit {
    let i = (first + step) % count
    let page = sc.child()
    load(page, i + 1, value => {
      guard !page.is_disposed() else { return }
      let data = PositionedPage::new(value.boxes)
      let finder = TextFinder::new(self.ui, page, () => data.items(), None)
      finder.find(q, ignore_case=true)
      let index = if step == 0 && start >= 0 && last == q { n + 1 } else { 0 }
      let hit = finder.hits.peek().get(index)
      page.dispose()
      if hit is Some(m) {
        let r = data.lines[data.index[m.key]].bounds
        let saved = self.position.peek()
        self.position.set({
          ..saved,
          page: i + 1,
          x: (self.book.pages[i].x + r.x - 20).to_double().max(0),
          y: (r.y - 20).to_double().max(0),
        })
        self.hit.set((q, i, index))
        self.status.set((i + 1).to_string())
      } else if step < count && (step + 1 < count || (last == q && start >= 0)) {
        self.ui.driver.timer(sc, () => scan(step + 1)).start(1)
      } else {
        self.hit.set((q, -1, 0))
        self.status.set("0")
      }
    })
  }
  scan(0)
}

///|
fn PdfPane::toolbar(
  self : PdfPane,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  print : ((@pdf.PreparedPdf) -> Unit)?,
) -> Unit {
  let ui = self.ui
  let b = self.book
  let v = self.zoom
  let k = (n : UInt64) => part_key(self.key, n)
  let count = b.count()
  let nav = ui.row(sc, parent, gap=5)
  let page = @signal.TextBuffer::new(sc)
  page.select_all_on_focus()
  let pos = () => self.position.get().page
  let field = ui.text_input(
    sc,
    nav,
    k(1),
    page,
    width=58,
    label="Page",
    show_label=false,
    on_submit=s => {
      let index = @string.parse_int(s) catch { _ => self.position.peek().page }
      let n = index.clamp(min=1, max=count)
      page.set_text(n.to_string()) |> ignore
      self.jump(n - 1)
    },
  )
  let current = sc.memo(pos)
  sc.effect(() => {
    let i = current.get()
    page.set_text(i.to_string()) |> ignore
    ui.driver.set_ax_label(
      field,
      ui.word(PagePosition(i, count), "Page \{i} of \{count}"),
    )
    |> ignore
  })
  ui.text(sc, nav, () => "/ \{count}", size=14, color=p => p.text_primary, layout={
    ..@engine.LayoutStyle::default(),
    align_self: Center,
  })
  |> ignore
  let toggle = sc.signal(0)
  let tool = (id : UInt64, icon : String, name : () -> String, go : () -> Unit) => {
    ui.glyph_button(sc, nav, k(id), () => icon, name, go, lit=() => {
      toggle.get() == id.to_int()
    })
    |> ignore
  }
  let flip = (id : Int32) => toggle.update(i => if i == id { 0 } else { id })
  tool(2, "−", () => ui.word(ZoomOut, "Zoom out"), () => v.zoom_by(0.8))
  tool(3, "+", () => ui.word(ZoomIn, "Zoom in"), () => v.zoom_by(1.25))
  tool(4, "▦", () => ui.word(PdfPages, "Pages"), () => flip(4))
  if !b.outline.is_empty() {
    tool(5, "☰", () => ui.word(PdfOutline, "Outline"), () => flip(5))
  }
  if b.printable && print is Some(send) {
    let ready : @signal.Signal[@pdf.PreparedPdf?] = sc.signal(None)
    let busy = sc.signal(false)
    let mut job : @signal.Scope? = None
    sc.effect(() => {
      current.get() |> ignore
      if job is Some(old) {
        old.dispose()
      }
      ready.set(None)
      busy.set(false)
    })
    ui.glyph_button(
      sc,
      nav,
      k(6),
      () => if ready.get() is Some(_) { "✓" } else { "⎙" },
      () => {
        if ready.get() is Some(_) {
          ui.word(PdfPrint, "Print page")
        } else {
          ui.word(PdfPrepare, "Prepare page for printing")
        }
      },
      () => {
        if ready.peek() is Some(pdf) {
          send(pdf)
          ready.set(None)
          return
        }
        busy.set(true)
        let work = sc.child()
        job = Some(work)
        b.prepare(work, pos() - 1, result => {
          ready.set(result)
          busy.set(false)
        })
      },
      enabled=() => !busy.get(),
    )
    |> ignore
  }
  for mode in [4, 5] {
    @signal.show_in(sc, parent, () => toggle.get() == mode, s => {
      let thumbs = mode == 4
      let host = ui.new_box(s, 0UL, layout={
        ..@engine.LayoutStyle::default(),
        direction: Column,
      })
      let active = s.signal(if thumbs { pos() - 1 } else { 0 })
      ui.lazy_list(
        s,
        host,
        k(9),
        () => if thumbs { count } else { b.outline.length() },
        item_pt=if thumbs { 88 } else { 30 },
        vertical=!thumbs,
        viewport_h=if thumbs { 64 } else { 120 },
        active~,
        selected=s.signal(-1),
        (t, row, i, _) => {
          let label = if thumbs {
            ui.word(Page(i + 1), "Page \{i+1}")
          } else {
            b.outline[i].0
          }
          ui.driver.set_ax_label(row, label) |> ignore
          let line = ui.add_box(t, row, 0UL, layout={
            ..@engine.LayoutStyle::default(),
            direction: Row,
            gap: 4,
            pad_l: if thumbs {
              0
            } else {
              12 * Float::from_int(b.outline[i].2)
            },
          })
          if thumbs {
            line.append(self.paper(t, i, true)) |> ignore
          }
          ui.text(
            t,
            line,
            () => if thumbs { (i + 1).to_string() } else { label },
            size=13,
            color=p => p.text_primary,
          )
          |> ignore
        },
        on_activate=i => self.jump(if thumbs { i } else { b.outline[i].1 - 1 }),
        label=if thumbs {
          ui.word(PdfPages, "Pages")
        } else {
          ui.word(PdfOutline, "Outline")
        },
      )
      |> ignore
      host
    })
  }
  let mut focus = () => ()
  if b.text {
    let row = ui.row(sc, parent, gap=5)
    let mut job : @signal.Scope? = None
    let next = () => {
      if job is Some(old) {
        old.dispose()
      }
      let work = sc.child()
      job = Some(work)
      self.search(work, self.query.text())
    }
    let input = ui.text_input(
      sc,
      row,
      k(7),
      self.query,
      width=164,
      label=ui.word(Find, "Find"),
      show_label=false,
      on_submit=_ => next(),
    )
    ui.placeholder(sc, input, () => ui.word(Find, "Find")) |> ignore
    focus = () => {
      ui.driver.focus_id(input.id()) |> ignore
      self.query.select_all() |> ignore
    }
    ui.glyph_button(
      sc,
      row,
      k(8),
      () => "↓",
      () => ui.word(Find, "Find"),
      next,
    )
    |> ignore
    ui.text(sc, row, () => self.status.get(), size=13, color=p => p.text_muted)
    |> ignore
    sc.effect(() => {
      self.query.display() |> ignore
      if job is Some(old) {
        old.dispose()
      }
      self.status.set("")
      self.hit.set(("", -1, 0))
    })
  }
  ui.driver.on_keys(parent, () => {
    let keys : Array[(UInt32, () -> Unit)] = []
    if b.text {
      keys.push((@engine.chord_char(ui.driver.primary_mod(), 'f'), focus))
    }
    if ui.driver.ime_model() is None {
      let turn = (d : Double) => {
        v.pan_by(0, d * v.view.peek().1 * 0.9) |> ignore
      }
      keys.push((@engine.chord_key(0U, @engine.vk_home), () => self.jump(0)))
      keys.push(
        (
          @engine.chord_key(0U, @engine.vk_end),
          () => self.jump(count - 1, y=b.pages[count - 1].h),
        ),
      )
      keys.push((@engine.chord_key(0U, @engine.vk_page_up), () => turn(1)))
      keys.push((@engine.chord_key(0U, @engine.vk_page_down), () => turn(-1)))
    }
    keys
  })
  |> ignore
}

///|
/// Supply a signal owned by the application. It follows the top edge in
/// document points and can be saved, restored or changed while reading.
/// A change of book cancels mounted requests but keeps this position.
pub fn Ui::pdf_viewer(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  book : () -> PdfBook,
  position : @signal.Signal[PdfPosition],
  height~ : Float = 480,
  open_url? : (String) -> Unit,
  print? : (@pdf.PreparedPdf) -> Unit,
) -> @signal.NodeHandle {
  let column = {
    ..@engine.LayoutStyle::default(),
    direction: Column,
    gap: 6.0,
  }
  let outer = self.add_box(sc, parent, key, layout=column)
  let mut serial = 0UL
  let mut current : PdfBook? = None
  @signal.for_each_in(
    sc,
    outer,
    () => {
      current = Some(book())
      serial += 1UL
      [serial]
    },
    (s, _) => {
      let b = current.unwrap()
      let root = self.new_box(s, 0UL, layout=column)
      let zoom = ZoomPan::new(s, fitted=false)
      let pane : PdfPane = {
        ui: self,
        key,
        book: b,
        position,
        zoom,
        cache: { rows: [], bytes: 0, },
        query: @signal.TextBuffer::new(s),
        hit: s.signal(("", -1, 0)),
        status: s.signal(""),
        open_url,
      }
      pane.toolbar(s, root, print)
      let viewport = self.zoom_pan(
        s,
        root,
        part_key(key, 10),
        () => "PDF",
        zoom,
        (owner, content) => {
          pane.sync(owner)
          @signal.for_each_in(
            owner,
            content,
            () => {
              let r = zoom.visible_rect()
              guard r.h > 0 else { return [] }
              let first = b.index(r.y)
              let last = (b.index(r.y + r.h) + 1).min(b.count() - 1)
              Array::makei(last - first + 1, j => (first + j + 1).to_uint64())
            },
            (t, id) => pane.paper(t, id.to_int() - 1, false),
          )
        },
        navigation_keys=false,
        size=() => (b.width, b.height),
        layout={ ..column.with_h(Pt(height)), flex_shrink: 0.0, },
      )
      viewport.bind_paint(() => {
        Some({ ..@engine.PaintStyle::default(), bg: self.palette.get().border, })
      })
      root
    },
  )
  outer
}
