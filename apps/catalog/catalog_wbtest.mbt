///|
fn catalog_frame(app : Catalog, width : Float) -> Unit raise {
  let host = app.host()
  host.dispatch_pending() |> ignore
  let out = host.flush(
    @engine.DeterministicMetricsShaper::new(),
    viewport_w=width,
    viewport_h=900.0,
  )
  assert_true(
    out is (Frame(Staged(_), Some(Accepted)) | Frame(Unchanged, None)),
  )
  assert_eq(host.driver().scene().duplicate_key_count(), 0)
}

///|
test "the catalog binds its dark sidebar to the desktop window on first mount" {
  let app = Catalog::load(platform="test", dark=true)
  let backend = @signal_desktop.HeadlessWindows::new()
  let seen = Ref(false)
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=_ => (),
    window_port=(_, op, v, _) => {
      if op != 22 {
        return false
      }
      seen.val = v[0] == 1 &&
        v[1] == 2 &&
        v[2] == 1 &&
        v[3] == @widgets.Palette::dark().bg_surface.to_uint().to_double() &&
        v[6] == sidebar_pt.to_double() &&
        v[7] > 0
      true
    },
  )
  defer group.finish()
  group.turn(manager => app.open(manager))
  assert_true(seen.val)
}

///|
test "no two catalog pages share an id or a slug" {
  let ids : Map[UInt64, String] = Map([])
  let slugs : Map[String, UInt64] = Map([])
  for page in pages() {
    assert_true(
      !ids.contains(page.id) && !slugs.contains(page.slug),
      msg="page \{page.id}, \{page.slug}",
    )
    ids[page.id] = page.slug
    slugs[page.slug] = page.id
  }
}

///|
test "all catalog pages render with unique nonzero keys in both layouts and themes" {
  for slug in page_slugs() {
    for width in ([960.0, 340.0] : Array[Float]) {
      for dark in [false, true] {
        let app = Catalog::load(
          platform="test",
          width~,
          height=900.0,
          page=slug,
          dark~,
        )
        assert_eq(app.host().mount(), 0)
        catalog_frame(app, width)
        let scene = app.host().driver().scene()
        let nav = if width < breakpoint { key_picker } else { key_nav }
        assert_true(scene.find_unique_by_key(nav).is_present())
        let marker = match slug {
          "buttons" => 1001UL
          "labels" => 1101UL
          "disclosure" => 1200UL
          "feedback" => 1301UL
          "inputs" => 1501UL
          "pickers" => 5101UL
          "overlays" => 3100UL
          "navigation" => 4200UL
          "data" => 1401UL
          "color" => 30301UL
          "backgrounds" => 30601UL
          "effects" => 31101UL
          "system" => 31301UL
          "fonts" => 31401UL
          "charts" => 3021UL
          "web-page" => 31001UL
          "video" => 30901UL
          "media" => 304010UL
          "svg" => 307001UL
          "turns" => 31201UL
          "timeline" => 305001UL
          "nodes" => 308001UL
          "text-view" => 4010UL
          "rich-editor" => 4040UL
          "diff" => 4020UL
          "log" => 4030UL
          _ => fail("missing catalog page marker for \{slug}")
        }
        assert_true(scene.find_unique_by_key(marker).is_present(), msg=slug)
        if width == 340.0 {
          check_card_controls(app.host().driver(), slug)
        }
        app.host().close() |> ignore
      }
    }
  }
}

///|
/// Layout that measures itself has to come to rest at every width, or an idle window spins.
test "every catalog page settles at every width" {
  for slug in page_slugs() {
    let app = Catalog::load(
      platform="test",
      width=960.0,
      height=900.0,
      page=slug,
    )
    assert_eq(app.host().mount(), 0)
    let driver = app.host().driver()
    let settle = (width : Float) => {
      let mut frames = 0
      while frames == 0 || driver.needs_frame() {
        assert_true(frames < 10, msg="\{slug} spins at \{width}")
        catalog_frame(app, width)
        frames = frames + 1
      }
    }
    for step in 0..<130 {
      settle(960.0 - Float::from_int(step) * 5.0)
    }
    for step in 0..<130 {
      settle(315.0 + Float::from_int(step) * 5.0)
    }
    app.host().close() |> ignore
  }
}

///|
test "F10 reaches the menu bar with no focus and from a menu, for as long as its page is up" {
  let app = Catalog::load(
    platform="test",
    width=960.0,
    height=900.0,
    page="overlays",
  )
  assert_eq(app.host().mount(), 0)
  let driver = app.host().driver()
  let scene = driver.scene()
  let file = @widgets.part_key(@widgets.part_key(3100UL, 0x4D424152UL), 3101UL)
  let on = (key : UInt64) => {
    scene.focused_id().is_present() &&
    scene.focused_id() == scene.find_by_key(key)
  }
  let press = (key : UInt32) => {
    let tier = driver.push_key(@signal.KeyInput::key(key))
    for _ in 0..<3 {
      catalog_frame(app, 960.0)
    }
    !(tier is Unhandled)
  }
  catalog_frame(app, 960.0)
  assert_true(press(@engine.vk_f10))
  assert_true(on(file))
  assert_true(press(@engine.vk_escape))
  assert_true(driver.focus_id(scene.find_unique_by_key(3110UL)))
  assert_true(press(@engine.vk_down))
  assert_true(scene.find_by_key(3111UL).is_present())
  assert_true(press(@engine.vk_f10))
  assert_true(on(file))
  assert_false(scene.find_by_key(3111UL).is_present())
  assert_true(press(@engine.vk_f10))
  assert_true(on(3110UL))
  // On the next page the chord is nobody's.
  assert_true(driver.focus_id(scene.find_unique_by_key(201UL)))
  assert_true(press(@engine.vk_down))
  assert_false(scene.find_by_key(3100UL).is_present())
  assert_false(press(@engine.vk_f10))
  app.host().close() |> ignore
}

///|
test "the emoji table of the SDK fills the picker and answers a search" {
  let app = Catalog::load(platform="test", page="pickers", open="emoji")
  assert_eq(app.host().mount(), 0)
  catalog_frame(app, 960.0)
  let driver = app.host().driver()
  let scene = driver.scene()
  let anchor = scene.abs_rect(scene.find_unique_by_key(5101UL)).unwrap()
  let picker = scene.abs_rect(scene.find_unique_by_key(5103UL)).unwrap()
  // Below the button, or above it where the page leaves no room below.
  assert_true(
    picker.x >= anchor.x &&
    (picker.y > anchor.y + anchor.h || picker.y + picker.h < anchor.y),
  )
  for c in "rocket" {
    driver.push_key(@signal.KeyInput::chord(0U, c)) |> ignore
  }
  driver.push_key(@signal.KeyInput::key(@engine.vk_return)) |> ignore
  catalog_frame(app, 960.0)
  // The application closed the popover, and shows the last one picked beside the button.
  assert_false(scene.find_by_key(5103UL).is_present())
  let shown = scene.find_unique_by_key(5105UL)
  assert_eq(scene.text_of(shown).unwrap().0, "🚀")
  app.host().close() |> ignore
}

///|
fn check_card_controls(
  driver : @signal.SceneDriver,
  slug : String,
) -> Unit raise {
  let scene = driver.scene()
  let frame = scene.find_unique_by_key(key_frame)
  let page = scene.children_ids(frame)[1]
  let mut checked = 0
  // Walk the live tree so controls clipped out of the viewport are still checked.
  fn visit(parent : @engine.StableId, right : Float) -> Unit raise {
    for id in scene.children_ids(parent) {
      // A row folds what does not fit into its menu and keeps it mounted.
      if driver.is_hidden(id) {
        continue
      }
      let flags = scene.control_flags_of(id)
      // Page overlays are laid out in PDF points and zoomed into the card.
      let rect = scene.window_rect(id).unwrap()
      if (flags & (@engine.ctrl_focusable | @engine.ctrl_disabled)) != 0U {
        assert_true(
          rect.x + rect.w <= right,
          msg="\{slug} control ends at \{rect.x + rect.w}, card ends at \{right}",
        )
        checked = checked + 1
      }
      // On a phone, a horizontal scroller's viewport fits the card and its
      // content beyond that viewport is reachable by horizontal scrolling.
      let max_sx = scene.scroll_limits(id).0
      let inner = if scene.overflow_of(id) is Some(Clip) && max_sx > 0.0 {
        assert_true(
          rect.x + rect.w <= right,
          msg="\{slug} scroller ends at \{rect.x + rect.w}, card ends at \{right}",
        )
        rect.x + rect.w + Float::from_double(max_sx) + 1.0
      } else {
        right
      }
      visit(id, inner)
    }
  }
  for card in scene.children_ids(page) {
    let rect = scene.window_rect(card).unwrap()
    visit(card, rect.x + rect.w)
  }
  assert_true(checked > 0, msg=slug)
}

///|
test "compact page picker returns closed after switching to the sidebar and back" {
  let app = Catalog::load(platform="test", width=340.0, height=900.0)
  assert_eq(app.host().mount(), 0)
  let driver = app.host().driver()
  let scene = driver.scene()
  let panel = @widgets.part_key(key_picker, 0x50414E4CUL)
  catalog_frame(app, 340.0)
  for key in [@engine.vk_tab, @engine.vk_down] {
    driver.push_key(@signal.KeyInput::key(key)) |> ignore
    catalog_frame(app, 340.0)
  }
  assert_true(scene.find_unique_by_key(panel).is_present())
  catalog_frame(app, 960.0)
  assert_true(scene.find_unique_by_key(key_nav).is_present())
  assert_false(scene.find_by_key(key_picker).is_present())
  catalog_frame(app, 340.0)
  assert_true(scene.find_unique_by_key(key_picker).is_present())
  assert_false(scene.find_by_key(panel).is_present())
  app.host().close() |> ignore
}

///|
test "keyboard switches from buttons to labels through the sidebar and the compact picker" {
  for width in ([960.0, 340.0] : Array[Float]) {
    let app = Catalog::load(
      platform="test",
      width~,
      height=900.0,
      page="buttons",
    )
    assert_eq(app.host().mount(), 0)
    catalog_frame(app, width)
    let driver = app.host().driver()
    let scene = driver.scene()
    assert_true(scene.find_unique_by_key(1001UL).is_present())
    let keys = if width < breakpoint {
      [@engine.vk_tab, @engine.vk_down, @engine.vk_down, @engine.vk_return]
    } else {
      [@engine.vk_tab, @engine.vk_down]
    }
    for key in keys {
      assert_false(driver.push_key(@signal.KeyInput::key(key)) is Unhandled)
      catalog_frame(app, width)
    }
    assert_false(scene.find_by_key(1001UL).is_present())
    assert_true(scene.find_unique_by_key(1101UL).is_present())
    app.host().close() |> ignore
  }
}

///|
test "timeline fills the auto sized card at desktop and phone widths" {
  for w in ([1100, 960, 390] : Array[Float]) {
    let app = Catalog::load(
      platform="test",
      width=w,
      height=760,
      page="timeline",
    )
    assert_eq(app.host().mount(), 0)
    for _ in 0..<4 {
      catalog_frame(app, w)
    }
    let scene = app.host().driver().scene()
    let rect = scene.abs_rect(scene.find_unique_by_key(305001UL)).unwrap()
    assert_true(
      rect.w > w - (if w >= 640 { 300 } else { 100 }),
      msg="width \{w} gives \{rect.w}",
    )
    app.host().close() |> ignore
  }
}

///|
test "page 309 opens with a visible video viewport in either layout" {
  for width in ([340.0, 960.0] : Array[Float]) {
    let app = Catalog::load(platform="test", page="309", width~)
    assert_eq(app.host().mount(), 0)
    catalog_frame(app, width)
    let scene = app.host().driver().scene()
    let rect = scene.abs_rect(scene.find_unique_by_key(30901UL)).unwrap()
    assert_true(rect.w > 100.0 && rect.h > 100.0, msg=rect.w.to_string())
    app.host().close() |> ignore
  }
}

///|
test "the name on the node page follows a scroll and a zoom under a pointer that rests" {
  let app = Catalog::load(
    platform="test",
    width=960.0,
    height=900.0,
    page="nodes",
  )
  let driver = app.host().driver()
  driver.set_surface_host(
    Some(@signal.SurfaceHost::new(@engine.MockPixelPort::new())),
  )
  assert_eq(app.host().mount(), 0)
  let scene = driver.scene()
  let mut now = 0UL
  let settle = () => {
    for _ in 0..<6 {
      now = now + 16_000_000UL
      driver.set_frame_time_ns(now)
      let out = driver.frame_ext(
        @engine.DeterministicMetricsShaper::new(),
        viewport_w=960.0,
        viewport_h=900.0,
      )
      assert_true(out is (Staged(_) | Unchanged))
    }
  }
  let shows = (text : String) => {
    let stack = [scene.root_id()]
    while stack.pop() is Some(id) {
      if scene.text_of(id) is Some((t, _)) && t == text {
        return true
      }
      stack.append(scene.children_ids(id))
    }
    false
  }
  settle()
  let graph = scene.find_unique_by_key(308001UL)
  let at = scene.accepted_node(graph).unwrap().window_rect()
  let (x, y) = (at.x + 65.0F, at.y + 105.0F)
  let nothing = "8 nodes, 8 connections"
  // Above the first node, then over it, then left of it.
  driver.push_pointer(x, y, Move)
  settle()
  assert_true(shows(nothing))
  driver.push_scroll(x, y, 0.0, 100.0) |> ignore
  settle()
  assert_false(shows(nothing))
  assert_true(driver.focus_id(graph))
  for _ in 0..<3 {
    driver.push_key(@signal.KeyInput::chord(0U, '-')) |> ignore
  }
  settle()
  assert_true(shows(nothing))
  app.host().close() |> ignore
}

///|
test "an edit replaces only its lines" {
  let at = fn(first : Int32, last : Int32) -> @widgets.DiffRange {
    { path: "f", side: After, first, last, }
  }
  assert_eq(put_lines("a\nb\nc\n", at(2, 2), "x\ny"), "a\nx\ny\nc\n")
  assert_eq(put_lines("a\nb\nc\n", at(1, 2), ""), "c\n")
  assert_eq(put_lines("a\nb", at(2, 2), "c"), "a\nc")
}

///|
test "page 313 exercises simulated operations without a native adapter" {
  let app = Catalog::load(platform="test", page="313", height=900.0)
  defer app.host().close() |> ignore
  assert_eq(app.host().mount(), 0)
  let driver = app.host().driver()
  let scene = driver.scene()
  catalog_frame(app, 960.0)
  for
    (key, expected) in [
      (31301UL, "URL · https://example.org"),
      (31302UL, "Open · /demo/assets/notes.txt"),
      (31303UL, "Reveal · /demo/assets/notes.txt"),
      (31304UL, "Trash · /demo/assets/notes.txt"),
      (31395UL, "Version 1.1.0 available"),
      (31395UL, "Version 1.1.0 ready"),
      (31397UL, "No pending update"),
      (31396UL, "Controller 1 · 16"),
      (31364UL, "Sensor · 24.5 °C"),
      (31365UL, "Report 1 · 64"),
      (31305UL, "Permission granted"),
      (31306UL, "Notice sent"),
      (31307UL, "Badge 3 · Progress 50%"),
      (31309UL, "DE · Mon · 24h · 125%"),
      (31308UL, "TW · Sun · 12h · 100%"),
      (31311UL, "0 / 12 s · Sound on"),
      (31312UL, "0 / 12 s · Muted"),
      (@widgets.part_key(31341UL, 7UL), "#e04d58"),
    ] {
    assert_true(driver.focus_id(scene.find_unique_by_key(key)))
    driver.push_key(
      @signal.KeyInput::key(
        if key == 31312UL {
          @engine.vk_space
        } else {
          @engine.vk_return
        },
      ),
    )
    |> ignore
    catalog_frame(app, 960.0)
    let stack = [scene.root_id()]
    let mut seen = false
    while stack.pop() is Some(id) {
      if scene.text_of(id) is Some((text, _)) && text == expected {
        seen = true
      }
      stack.append(scene.children_ids(id))
    }
    assert_true(seen, msg=expected)
  }
}

///|
test "the web report picture fills its card on desktop and stays inside on phones" {
  for width in ([390.0, 960.0] : Array[Float]) {
    let app = Catalog::load(platform="test", page="310", width~)
    assert_eq(app.host().mount(), 0)
    catalog_frame(app, width)
    let scene = app.host().driver().scene()
    let rect = scene.abs_rect(scene.find_unique_by_key(31001UL)).unwrap()
    assert_true(
      rect.w > width * 0.65 && rect.x + rect.w <= width - 30,
      msg=rect.w.to_string(),
    )
    app.host().close() |> ignore
  }
}

///|
test "the live web report has a placement even when the card measures its own width" {
  for width in ([390.0, 960.0] : Array[Float]) {
    let app = Catalog::load(platform="test", page="310", width~)
    let host = app.host()
    let ext = @signal.WorkbenchExt::new(
      host.driver(),
      host_caps=@engine.host_cap_all,
    )
    let views = ext.install_host_views(session=1UL, window=1UL).unwrap()
    app.set_web_pages(views, _ => {
      capabilities: @signal.WebCapabilities::desktop(),
      origin: "",
      factory: {
        create: _ => Ready(true),
        suspend: (_, _) => (),
        enter: (_, _) => (),
        destroy: _ => (),
        give_up: _ => (),
      },
      mount: (_, _) => true,
      command: _ => true,
      close: () => (),
    })
    assert_eq(host.mount(), 0)
    host.dispatch_pending() |> ignore
    host.flush_ext(
      @engine.DeterministicMetricsShaper::new(),
      viewport_w=width,
      viewport_h=900,
    )
    |> ignore
    let placements = views.accepted().unwrap().placements
    assert_eq(placements.length(), 1)
    let rect = placements[0].box.bounds
    assert_true(rect.w > width * 0.65 && rect.x + rect.w <= width - 30)
    host.close() |> ignore
  }
}
