///|
/// One page of controls. Two of them, one turned and one not, get the same input at the same places of
/// the page, and all that comes of it has to be the same.
priv struct TurnedPage {
  f : Fx
  shaper : @engine.DeterministicMetricsShaper
  page : @signal.NodeHandle
  view : @widgets.ZoomPan
  field : @signal.TextBuffer
  code : @signal.TextBuffer
  region : @signal.TextRegion
  /// Field, list, code, slider and knob.
  controls : Array[@signal.NodeHandle]
  level : @signal.Signal[Double]
  drags : Array[@signal.DragEvent]
  wheels : Array[@signal.WheelEvent]
  mut now : UInt64
}

///|
fn turning_fx() -> Fx {
  let f = layered_fx()
  f.driver.set_surface_host(
    Some(
      @signal.SurfaceHost::new(
        @engine.MockPixelPort::new(),
        caps=@engine.host_cap_all | @engine.host_cap_turn,
      ),
    ),
  )
  f
}

///|
fn turned_page(rotate : Float, skew : Float) -> TurnedPage raise {
  let f = turning_fx()
  let column = (w, h) => { ..zoom_box_layout(w, h), direction: Column, }
  let page = f.ui.surface(f.scope, f.root, layout={
    ..column(300.0, 260.0),
    margin_l: 90.0,
    margin_t: 190.0,
  })
  f.driver
  .surface_ext()
  .bind_transform(page, () => {
    ..@engine.TransformStyle::default(),
    rotate,
    skew,
  })
  let view = @widgets.ZoomPan::new(f.scope, fitted=false)
  let field = @signal.TextBuffer::new(
    f.scope,
    initial="one two three four five six seven eight",
  )
  let code = @signal.TextBuffer::new(
    f.scope,
    initial=Array::makei(9, i => "line \{i} of code").join("\n"),
    multiline=true,
  )
  let level = f.scope.signal(0.5)
  let drags = []
  let wheels = []
  let regions = []
  let controls = []
  f.ui.zoom_pan(
    f.scope,
    page,
    10UL,
    () => "Page",
    view,
    (sc, body) => {
      let body = f.ui.surface(sc, body, layout=column(400.0, 340.0))
      let input = f.driver.mount_text_field(
        sc,
        body,
        11UL,
        field,
        layout=zoom_box_layout(150.0, 28.0),
      )
      let list = f.ui.surface(sc, body, key=12UL, layout=column(220.0, 90.0))
      let area = f.ui.selectable(sc, list, 13UL)
      regions.push(area.region)
      for i in 0..<9 {
        let row = f.ui.row(sc, area.node, gap=20.0)
        for word in ["left", "right"] {
          let cell = f.ui.surface(sc, row, layout=zoom_box_layout(90.0, 18.0))
          f.selection_line(cell, "\{word} cell \{i}") |> ignore
        }
      }
      let editor = f.driver.mount_code_field(
        sc,
        body,
        14UL,
        code,
        layout=zoom_box_layout(220.0, 60.0),
      )
      let slider = f.ui.slider(sc, body, 15UL, "Level", () => level.get(), v => {
        level.set(v)
      })
      let knob = f.ui.surface(sc, body, layout=zoom_box_layout(60.0, 24.0))
      f.driver.on_drag(knob, e => drags.push(e)) |> ignore
      f.driver.on_wheel(knob, e => {
        wheels.push(e)
        true
      })
      |> ignore
      controls.append([input.unwrap(), list, editor.unwrap().0, slider, knob])
    },
    size=() => (400.0, 340.0),
    layout=zoom_box_layout(300.0, 260.0),
  )
  |> ignore
  let p : TurnedPage = {
    f,
    shaper: @engine.DeterministicMetricsShaper::new(),
    page,
    view,
    field,
    code,
    region: regions[0],
    controls,
    level,
    drags,
    wheels,
    now: 0UL,
  }
  p.frame()
  view.zoom_to(1.25, center=(0.0, 0.0))
  p.frame()
  p
}

///|
fn TurnedPage::frame(self : TurnedPage) -> Unit raise {
  for _ in 0..<2 {
    self.now += 16_000_000UL
    self.f.driver.set_frame_time_ns(self.now)
    let out = self.f.driver.frame_ext(
      self.shaper,
      viewport_w=480.0,
      viewport_h=640.0,
    )
    assert_true(out is (Staged(_) | Unchanged))
  }
}

///|
/// Where the window shows a place of the page.
fn TurnedPage::at(self : TurnedPage, x : Float, y : Float) -> (Float, Float) {
  let node = self.f.scene().accepted_node(self.page.id()).unwrap()
  node.map.map_point(x, y)
}

///|
fn TurnedPage::words(self : TurnedPage) -> Array[String] {
  let ends = match self.region.selection() {
    Some((a, b)) => "\{a.key}:\{a.offset} \{b.key}:\{b.offset}"
    None => "none"
  }
  let of = (b : @signal.TextBuffer) => {
    let (from, to) = b.state().selection_range()
    "\{b.text()} \{from} \{to}"
  }
  [
    of(self.field),
    of(self.code),
    ends,
    self.region.selected_text(),
    "\{self.drags.length()} \{self.wheels.length()}",
  ]
}

///|
fn TurnedPage::numbers(self : TurnedPage) -> Array[Double] {
  let (_, down) = self.f.scene().scroll_offset(self.controls[1].id()).unwrap()
  let (x, y) = self.view.offset()
  let out = [down.to_double(), self.view.scale(), x, y, self.level.peek()]
  if self.drags.last() is Some(e) {
    for v in [e.x, e.y, e.start_x, e.start_y, e.rect.x, e.rect.y] {
      out.push(v.to_double())
    }
  }
  if self.wheels.last() is Some(e) {
    for v in [e.x, e.y, e.dx, e.dy] {
      out.push(v.to_double())
    }
  }
  out
}

///|
/// Compares the two pages: what the input did, what is drawn, and the caret, which is given to the
/// input method as the upright box around it.
fn check_pages(
  flat : TurnedPage,
  turned : TurnedPage,
  step : String,
) -> Unit raise {
  assert_eq(turned.words(), flat.words(), msg=step)
  assert_eq(turned.f.driver.cursor(), flat.f.driver.cursor(), msg=step)
  assert_eq(turned.f.focused(), flat.f.focused(), msg=step)
  let hovered = (p : TurnedPage) => p.f.scene().hovered_id()
  assert_eq(hovered(turned), hovered(flat), msg=step)
  assert_eq(turned.f.driver.dragging(), flat.f.driver.dragging(), msg=step)
  let numbers = turned.numbers()
  for i, want in flat.numbers() {
    assert_true((numbers[i] - want).abs() < 0.01, msg="\{step}, number \{i}")
  }
  let quads = (p : TurnedPage) => {
    @engine.decode_packet(p.f.driver.staged_packet().unwrap()).quads
  }
  let drawn = quads(turned)
  assert_eq(drawn.length(), quads(flat).length(), msg=step)
  for i, q in quads(flat) {
    let d = drawn[i]
    // A pointer that comes back a hair beside its place can round an edge the other way.
    for v in [d.x - q.x, d.y - q.y, d.w - q.w, d.h - q.h] {
      assert_true(v.abs() <= 1.0, msg="\{step}, quad \{i}")
    }
    assert_eq({ ..d, x: q.x, y: q.y, w: q.w, h: q.h, }, q, msg=step)
  }
  match (flat.f.driver.ime_caret_rect(), turned.f.driver.ime_caret_rect()) {
    (Some((at, r)), Some((turned_at, t))) => {
      assert_eq(turned_at, at)
      let map = turned.f.scene().accepted_node(turned.page.id()).unwrap().map
      let r = map.map_rect(r)
      for d in [t.x - r.x, t.y - r.y, t.w - r.w, t.h - r.h] {
        assert_true(d.abs() < 0.01, msg="\{step}, caret")
      }
    }
    (None, None) => ()
    _ => fail("\{step}: one caret")
  }
}

///|
/// Twice sixty random steps, on an upright page and on one turned by `rotate` and `skew`.
fn check_turned_page(rotate : Float, skew : Float) -> Unit raise {
  let did : Map[String, Int32] = Map([])
  // Fixed seeds for reproducible sequences.
  for seed in [8U, 10U] {
    turned_steps(rotate, skew, seed, did)
  }
  for
    what in [
      "scroll", "zoom", "pan", "level", "lines", "edit", "code", "caret", "drag",
      "wheel",
    ] {
    assert_true(did.contains(what), msg="no \{what}")
  }
}

///|
/// Counts in `did` what the steps did.
fn turned_steps(
  rotate : Float,
  skew : Float,
  seed : UInt32,
  did : Map[String, Int32],
) -> Unit raise {
  let flat = turned_page(0.0, 0.0)
  let turned = turned_page(rotate, skew)
  let mut seed = seed
  let draw = (limit : Int32) => {
    seed = seed * 1664525U + 1013904223U
    (seed >> 16).reinterpret_as_int() % limit
  }
  let both = (
    act : (TurnedPage, (Float, Float)) -> Unit raise,
    x : Float,
    y : Float,
  ) => {
    act(flat, flat.at(x, y))
    act(turned, turned.at(x, y))
  }
  // Uneven places, so that nothing panned by them comes to lie on half a pixel.
  let within = (r : @nb.Rect) => {
    let part = (size : Float) => {
      size * Float::from_double((draw(9000) + 500).to_double() / 10007.0)
    }
    (r.x + part(r.w), r.y + part(r.h))
  }
  let page = @nb.Rect::new(90.0, 190.0, 300.0, 260.0)
  let place = () => {
    let id = flat.controls[draw(5)].id()
    let node = flat.f.scene().accepted_node(id).unwrap()
    within(node.visible_rect().unwrap_or(page))
  }
  let count = (what : String, happened : Bool) => {
    if happened {
      did[what] = did.get_or_default(what, 0) + 1
    }
  }
  let mut before = flat.numbers()
  let check = (step : String) => {
    check_pages(flat, turned, "\{rotate} \{step}")
    let now = flat.numbers()
    for i, what in ["scroll", "zoom", "pan"] {
      count(what, now[i] != before[i])
    }
    count("level", now[4] != before[4])
    before = now
    count("lines", flat.region.selected_text().contains("\n"))
    count("edit", flat.field.selected_text() != "")
    count("code", flat.code.selected_text() != "")
    count("caret", flat.f.driver.ime_caret_rect() is Some(_))
  }
  check("first")
  for i in 0..<60 {
    let shift = if draw(3) == 0 { @engine.mod_shift } else { 0U }
    match draw(8) {
      0 | 1 | 2 | 3 => {
        let path = [place()]
        for _ in 0..<draw(3) {
          path.push(within(page))
        }
        for n, to in path {
          both(
            (p, at) => {
              let now_ns = p.now + 1_000_000UL
              let phase : @engine.PointerPhase = if n == 0 {
                Down
              } else {
                Move
              }
              p.f.driver.push_pointer(at.0, at.1, phase, now_ns~, mods=shift)
              // Held there, what is past an edge scrolls.
              for _ in 0..<2 {
                p.frame()
              }
            },
            to.0,
            to.1,
          )
          check("\{i} held")
        }
        let to = path[path.length() - 1]
        both((p, at) => p.f.driver.push_pointer(at.0, at.1, Up), to.0, to.1)
      }
      4 | 5 => {
        let (x, y) = place()
        let dy = Float::from_int(draw(60) - 25)
        let mods = if draw(5) == 0 { flat.f.driver.primary_mod() } else { 0U }
        both(
          (p, at) => {
            p.f.driver.push_pointer(at.0, at.1, Move)
            p.f.driver.push_scroll(at.0, at.1, 0.0, dy, mods~) |> ignore
          },
          x,
          y,
        )
      }
      6 =>
        both(
          (p, _) => p.f.driver.push_key(@signal.KeyInput::text("x")) |> ignore,
          0.0,
          0.0,
        )
      _ => {
        let keys = [
          @engine.vk_left, @engine.vk_right, @engine.vk_up, @engine.vk_down,
        ]
        let vk = keys[draw(4)]
        both(
          (p, _) => {
            for _ in 0..<3 {
              p.f.press(vk, mods=@engine.mod_shift) |> ignore
            }
          },
          0.0,
          0.0,
        )
      }
    }
    both((p, _) => p.frame(), 0.0, 0.0)
    check("\{i}")
  }
  count("drag", flat.drags.length() > 10)
  count("wheel", flat.wheels.length() > 2)
}

///|
test "a page turned by 30 degrees takes presses, drags, keys and wheels as an upright one" {
  check_turned_page(30.0, 0.0)
}

///|
test "a page turned by a quarter takes the same" {
  check_turned_page(90.0, 0.0)
}

///|
test "a page turned the other way and skewed takes the same" {
  check_turned_page(-65.0, 20.0)
}

///|
test "assistive technology gets the upright box around a turned button, and a popover stands at it" {
  let f = turning_fx()
  let turn = f.scope.signal((0.0 : Float))
  let open = f.scope.signal(false)
  let button = f.ui.button(
    f.scope,
    f.root,
    12UL,
    () => "More",
    () => open.set(true),
    layout=l => {
      ..l.with_w(Pt(100.0)).with_h(Pt(30.0)),
      margin_l: 100.0,
      margin_t: 150.0,
    },
  )
  f.driver
  .surface_ext()
  .bind_transform(button, () => {
    ..@engine.TransformStyle::default(),
    rotate: turn.get(),
  })
  f.ui.popover(
    f.scope,
    13UL,
    button,
    () => open.get(),
    (_, _) => (),
    _ => open.set(false),
    width=() => 120.0,
    autofocus=false,
  )
  |> ignore
  f.picture_frames()
  assert_eq(f.picture_bounds("More"), @nb.Rect::new(100.0, 150.0, 100.0, 30.0))
  turn.set(90.0)
  f.picture_frames()
  assert_eq(f.picture_bounds("More"), @nb.Rect::new(135.0, 115.0, 30.0, 100.0))
  // Upright it was not here.
  f.drag((150.0, 205.0), (150.0, 205.0))
  f.picture_frames()
  assert_true(open.peek())
  let panel = f.key_rect(13UL)
  assert_eq((panel.x, panel.y), (135.0, 219.0))
}
