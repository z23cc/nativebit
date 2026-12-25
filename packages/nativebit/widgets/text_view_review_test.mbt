///|
test "a press follows only the same link through an edit" {
  let link = "[Read **this** now](https://one)"
  let calls = []
  for bounded in [false, true] {
    for
      (before, text, after) in [
        (link, "Read this now", "[Evil **this** now](https://two)"),
        (link, "Read this now", "Read this now"),
        (link + " old", "Read this now old", link + " new"),
        (link + " " + link, "Read this now Read this now", link),
      ] {
      let opened = []
      let r = reader(Markdown(before), bounded, on_link=l => opened.push(l.url))
      let (x, y) = r.point(text, 1)
      r.f.driver.push_pointer(x, y, Down)
      r.source.set(Markdown(after))
      r.frame()
      r.f.driver.push_pointer(x, y, Up)
      calls.push(opened)
    }
  }
  assert_eq(calls, [[], [], ["https://one"], [], [], [], ["https://one"], []])
}

///|
fn Reader::link_stops(self : Reader) -> Array[String] raise {
  let links = self.ax().filter(a => a.role == 25U)
  let stops = []
  for _ in 0..<8 {
    self.f.press(@engine.vk_tab) |> ignore
    self.frame()
    let id = self.f.focused()
    let packed = (id.gen.to_uint64() << 32) | id.idx.to_uint64()
    if links.any(a => a.packed == packed) && !stops.contains(packed) {
      stops.push(packed)
    }
  }
  stops.map(k => links.iter().find_first(a => a.packed == k).unwrap().label)
}

///|
test "a styled link is one AX link and one Tab stop, adjacent links are distinct" {
  let got = []
  let expected = []
  for bounded in [false, true] {
    for
      (md, names) in [
        ("[Read **this** now](https://one)", ["Read this now"]),
        ("[a](/x)[b](/x)", ["a", "b"]),
      ] {
      let r = reader(Markdown(md), bounded, on_link=_ => ())
      got.push(
        (r.ax().filter(a => a.role == 25U).map(a => a.label), r.link_stops()),
      )
      expected.push((names, names))
    }
  }
  assert_eq(got, expected)
}

///|
test "prepending a paragraph keeps the original selection" {
  let copies = []
  for bounded in [false, true] {
    let r = reader(Markdown("alpha\n\nbeta"), bounded)
    let region = r.view.region.unwrap()
    region.select_all()
    r.frame()
    r.source.set(Markdown("PRIVATE\n\nalpha\n\nbeta"))
    r.frame()
    copies.push(region.selected_text())
  }
  assert_eq(copies, ["alpha\nbeta", "alpha\nbeta"])
}

///|
test "a replaced or ambiguous endpoint clears selection even at offset zero" {
  let kept = []
  for bounded in [false, true] {
    for
      (before, after, offset) in [
        ("alpha\n\nbeta", "PRIVATE\n\nbeta", 0),
        ("alpha\n\nbeta", "PRIVATE\n\nbeta", 2),
        ("x\n\nx\n\nend", "x\n\nx\n\nx\n\nend", 0),
      ] {
      let r = reader(Markdown(before), bounded)
      let region = r.view.region.unwrap()
      region.select_all()
      let (a, b) = region.selection().unwrap()
      let end = if before.has_prefix("x") { { ..a, offset: 1, } } else { b }
      assert_true(region.select({ ..a, offset, }, end))
      r.source.set(Markdown(after))
      r.frame()
      kept.push(region.selection().map(_ => region.selected_text()))
    }
  }
  assert_eq(kept, [None, None, None, None, None, None])
}

///|
test "growth beyond the selected prefix keeps it" {
  for bounded in [false, true] {
    for growing in [false, true] {
      let source = (s : String) => {
        if growing {
          @widgets.TextSource::Growing(s)
        } else {
          Markdown(s)
        }
      }
      let r = reader(source("hello"), bounded)
      let region = r.view.region.unwrap()
      region.select_all()
      r.source.set(source("hello world"))
      r.frame()
      check_selection(region, 0, 5, "hello")
    }
  }
}

///|
test "an offscreen edit invalidates a reactive selection before the next frame" {
  let tail = "\n\n" + "more\n\n".repeat(200)
  let r = reader(Markdown("first" + tail), true, h=100.0)
  let region = r.view.region.unwrap()
  let id = r.text_id("first")
  let (x, y) = r.point("first", 0)
  r.drag((x, y), (x + 60.0, y))
  r.view.scroll.unwrap().set_offset(0.0, 3000.0)
  r.frame()
  assert_false(r.f.scene().is_valid(id))
  let shown = Ref(false)
  r.f.scope.effect(() => shown.val = region.has_selection())
  r.f.scope.graph().flush() |> ignore
  assert_true(shown.val)
  r.source.set(Markdown("wrong" + tail))
  r.f.scope.graph().flush() |> ignore
  let immediate = shown.val
  r.source.set(Markdown("first" + tail))
  r.f.scope.graph().flush() |> ignore
  assert_eq((immediate, shown.val, region.selected_text()), (false, false, ""))
}

///|
test "removing a drag anchor ends capture and restoring text cannot resume the drag" {
  let states = []
  for bounded in [false, true] {
    let r = reader(Markdown("first\n\nlast"), bounded)
    let region = r.view.region.unwrap()
    let d = r.f.driver
    let (x, y) = r.point("first", 0)
    d.push_pointer(x, y, Down)
    d.push_pointer(x + 60.0, y, Move)
    assert_eq(region.selected_text(), "first")
    r.source.set(Markdown("last"))
    r.frame()
    let active = d.dragging()
    r.source.set(Markdown("first\n\nlast"))
    r.frame()
    d.push_pointer(x + 24.0, y, Move)
    d.push_pointer(x + 24.0, y, Up)
    states.push((active, region.selected_text()))
  }
  assert_eq(states, [(false, ""), (false, "")])
}

///|
test "selection opt out excludes the whole view from a parent copy" {
  let results = []
  for bounded in [false, true] {
    let (f, _) = picture_fx()
    let area = f.ui.selectable(f.scope, f.root, 10UL)
    f.selection_line(area.node, "before") |> ignore
    f.ui.text_view(
      f.scope,
      area.node,
      11UL,
      () => Markdown("- excluded\n- private"),
      selectable=false,
      height?=if bounded { Some(() => 120.0) } else { None },
    )
    |> ignore
    f.selection_line(area.node, "after") |> ignore
    f.picture_frames()
    let copies = f.capture_copies()
    area.region.select_all()
    area.region.copy()
    results.push(copies)
  }
  assert_eq(results, [["before\nafter"], ["before\nafter"]])
}

///|
test "a disabled linked image cannot be opened or tabbed to until reenabled" {
  let got = []
  for bounded in [false, true] {
    let calls = []
    let r = reader(
      Markdown("[![photo](pic)](/go)"),
      bounded,
      image=_ => Some(Data("pic", widget_png)),
      on_link=l => calls.push(l.url),
    )
    let scene = r.f.scene()
    let id = r.view.node.id()
    let flags = scene.control_flags_of(id)
    for mask in [flags, flags | @engine.ctrl_disabled, flags] {
      scene.set_control_flags(id, mask) |> ignore
      r.frame()
      // A virtual row can have the same label as the link it contains.
      let link = r
        .ax()
        .iter()
        .find_first(a => a.role == 25U && a.label == "photo")
        .unwrap()
      let picture = r
        .nodes()
        .iter()
        .find_first(n => {
          ((n.gen.to_uint64() << 32) | n.idx.to_uint64()) == link.packed
        })
        .unwrap()
      let rect = scene.window_rect(picture).unwrap()
      assert_eq((rect.w, rect.h), (40.0, 20.0))
      let (x, y) = center(rect)
      r.f.click_at(x, y)
      r.frame()
      let stops = r.link_stops()
      got.push((stops, calls.length()))
    }
  }
  let cycle = [(["photo"], 1), ([], 1), (["photo"], 2)]
  assert_eq(got, cycle + cycle)
}

///|
test "resolved task images and unlabelled picture links have accessible names" {
  let names = []
  for bounded in [false, true] {
    for
      (md, role) in [
        ("- [ ] ![photo](pic) Todo", 11U),
        ("[![](pic)](/go)", 25U),
      ] {
      let r = reader(
        Markdown(md),
        bounded,
        image=_ => Some(Data("pic", widget_png)),
        on_link=_ => (),
      )
      names.push(r.ax().filter(a => a.role == role).map(a => a.label))
    }
  }
  assert_eq(names, [["photo Todo"], ["/go"], ["photo Todo"], ["/go"]])
}

///|
test "a task name follows all its paragraphs as they grow" {
  let names = []
  for bounded in [false, true] {
    let r = reader(Growing("- [ ] first"), bounded)
    for second in ["sec", "second"] {
      r.source.set(Growing("- [ ] first\n\n  " + second))
      r.frame()
      names.push(
        r
        .ax()
        .filter(a => a.role == 11U)
        .map(a => a.label.replace_all(old="\n", new=" ")),
      )
    }
  }
  assert_eq(names, [
    ["first sec"],
    ["first second"],
    ["first sec"],
    ["first second"],
  ])
}

///|
test "the resolver runs once per picture while the paragraph grows" {
  let got = []
  for bounded in [false, true] {
    let asks = []
    let r = reader(Growing("![photo](pic)"), bounded, image=img => {
      asks.push(img.url)
      Some(Data("pic", widget_png))
    })
    for tail in [" a", " and", " and ![next](two)", " and ![next](two) more"] {
      r.source.set(Growing("![photo](pic)" + tail))
      r.frame()
    }
    got.push(asks)
  }
  assert_eq(got, [["pic", "two"], ["pic", "two"]])
}

///|
test "Shift Down and Up stay in the table column, even beside a wrapped header" {
  let actual = []
  let expected = []
  for bounded in [false, true] {
    for b in ["B", "a longer column heading"] {
      let r = reader(Markdown("A|" + b + "\n-|-\nC|D"), bounded, w=230.0)
      if b != "B" {
        let scene = r.f.scene()
        assert_true(
          scene.abs_rect(r.text_id(b)).unwrap().h >
          scene.abs_rect(r.text_id("A")).unwrap().h,
        )
      }
      for start in ["A", b] {
        if start != "A" && b != "B" {
          continue
        }
        let (x, y) = r.point(start, 0)
        r.f.click_at(x, y)
        let region = r.view.region.unwrap()
        let before = region.selection()
        r.f.press(@engine.vk_down, mods=@engine.mod_shift) |> ignore
        let text = region.selected_text()
        r.f.press(@engine.vk_up, mods=@engine.mod_shift) |> ignore
        actual.push((text, region.selection() == before))
        expected.push(
          (if start == "A" { "A\t" + b + "\n" } else { "B\nC\t" }, true),
        )
      }
    }
  }
  assert_eq(actual, expected)
}

///|
fn wheel_page(mode : String) -> (Fx, @widgets.ScrollArea) raise {
  let f = layered_fx()
  if mode != "plain" {
    f.driver.set_surface_host(
      Some(@signal.SurfaceHost::new(@engine.MockPixelPort::new())),
    )
  }
  if mode == "handler" {
    assert_true(f.driver.on_wheel(f.root, _ => false))
  }
  let page = f.ui.scroll_area(
    f.scope,
    f.root,
    100UL,
    height=600.0,
    vertical=false,
  )
  (f, page)
}

///|
fn Fx::publish_wheel_page(self : Fx) -> Unit raise {
  let shaper = @engine.DeterministicMetricsShaper::new()
  if self.driver.surface_host() is Some(_) {
    self.text_frames(shaper)
  } else {
    for _ in 0..<3 {
      self.frame_with(shaper)
    }
  }
}

///|
test "a wheel hook elsewhere respects a popup and its own scroller" {
  let results = []
  let expected = []
  for modal in [false, true] {
    for sideways in [false, true] {
      for scrolls in [false, true] {
        let (f, page) = wheel_page("handler")
        let pane = f.ui.surface(
          f.scope,
          page.viewport,
          layout=zoom_box_layout(420.0, 1000.0),
        )
        if sideways {
          f.ui.surface(f.scope, pane, layout=zoom_box_layout(800.0, 800.0))
          |> ignore
        }
        let panels = []
        assert_true(
          f.driver.show_layer(
            f.scope,
            () => true,
            @signal.LayerSpec::new(20UL, modal~),
            (sc, mount) => {
              let panel = f.ui.surface(
                sc,
                mount,
                layout=zoom_box_layout(160.0, 120.0),
              )
              panels.push(panel)
              if scrolls {
                f.ui.surface(sc, panel, layout=zoom_box_layout(160.0, 300.0))
                |> ignore
              }
            },
          ),
        )
        f.publish_wheel_page()
        let panel = panels[0].id()
        let (x, y) = center(f.scene().window_rect(panel).unwrap())
        let moved = f.driver.push_scroll(x, y, 0.0, 24.0, phase=Began)
        results.push(
          (
            modal,
            sideways,
            scrolls,
            moved,
            f.scene().scroll_offset(page.viewport.id()).unwrap().1,
            f.scene().scroll_offset(panel).unwrap().1,
          ),
        )
        expected.push(
          (
            modal,
            sideways,
            scrolls,
            scrolls,
            0.0F,
            if scrolls {
              24.0F
            } else {
              0.0F
            },
          ),
        )
      }
    }
  }
  assert_eq(results, expected)
}

///|
test "wheel over a scrollbar scrolls its own viewport and leaves the surrounding page still" {
  let got = []
  for mode in ["plain", "ext", "handler"] {
    let (f, page) = wheel_page(mode)
    let box = f.ui.surface(f.scope, page.viewport, layout={
      ..zoom_box_layout(240.0, 100.0),
      direction: Column,
    })
    let viewport = f.ui.surface(
      f.scope,
      box,
      layout=zoom_box_layout(240.0, 100.0),
    )
    f.ui.surface(f.scope, viewport, layout=zoom_box_layout(240.0, 500.0))
    |> ignore
    let scroll = f.driver.watch_scroll(viewport)
    let track = f.ui.scrollbar(f.scope, box, scroll, auto_hide=() => false)
    f.ui.surface(f.scope, page.viewport, layout=zoom_box_layout(300.0, 1000.0))
    |> ignore
    f.publish_wheel_page()
    let (x, y) = center(f.scene().abs_rect(track.id()).unwrap())
    assert_eq(f.scene().hit_test_accepted(x, y), track.id())
    let moved = f.driver.push_scroll(x, y, 0.0, 24.0, phase=Began)
    got.push(
      (
        moved,
        f.scene().scroll_offset(viewport.id()).unwrap().1,
        f.scene().scroll_offset(page.viewport.id()).unwrap().1,
      ),
    )
  }
  assert_eq(got, [(true, 24.0, 0.0), (true, 24.0, 0.0), (true, 24.0, 0.0)])
}

///|
fn wheel_code(
  mode : String,
) -> (Fx, @engine.StableId, @engine.StableId, Float, Float) raise {
  let (f, page) = wheel_page(mode)
  let line = "wide".repeat(50)
  let view = f.ui.text_view(f.scope, page.viewport, 12UL, () => {
    Markdown("```\n" + line + "\n```")
  })
  f.ui.surface(f.scope, page.viewport, layout=zoom_box_layout(300.0, 1000.0))
  |> ignore
  f.publish_wheel_page()
  let scene = f.scene()
  let ids = [view.node.id()]
  for i = 0; i < ids.length(); i = i + 1 {
    let id = ids[i]
    if scene.scroll_limits(id).0 > 0.0 {
      let (x, y) = center(scene.abs_rect(id).unwrap())
      return (f, page.viewport.id(), id, x, y)
    }
    ids.append(scene.children_ids(id))
  }
  fail("missing sideways code scroller")
}

///|
test "the surrounding page takes a vertical wheel over sideways code" {
  for mode in ["plain", "ext", "handler"] {
    let (f, page, code, x, y) = wheel_code(mode)
    assert_true(f.driver.push_scroll(x, y, 0.0, 24.0, phase=Began), msg=mode)
    assert_eq(f.scene().scroll_offset(page), Some((0.0, 24.0)))
    assert_eq(f.scene().scroll_offset(code), Some((0.0, 0.0)))
  }
}

///|
test "a wheel handler keeps a turning gesture with the initial horizontal scroller" {
  let (f, page, code, x, y) = wheel_code("handler")
  assert_true(f.driver.push_scroll(x, y, 20.0, 0.0, phase=Began))
  f.driver.push_scroll(x, y, 0.0, 24.0, phase=Changed) |> ignore
  f.driver.push_scroll(x, y, 0.0, 0.0, phase=Ended) |> ignore
  assert_eq(
    (f.scene().scroll_offset(page), f.scene().scroll_offset(code)),
    (Some((0.0, 0.0)), Some((20.0, 0.0))),
  )
}

///|
test "a vertical wheel handed out of a zoom moves the page in window points" {
  let got = []
  for dispatch in [false, true] {
    let (f, page) = wheel_page("ext")
    let zoom = @widgets.ZoomPan::new(f.scope, fitted=false)
    let inner = []
    f.ui.zoom_pan(
      f.scope,
      page.viewport,
      11UL,
      () => "Zoom",
      zoom,
      (sc, body) => {
        let pane = f.ui.surface(sc, body, layout=zoom_box_layout(200.0, 50.0))
        inner.push(pane)
        f.ui.surface(sc, pane, layout=zoom_box_layout(400.0, 50.0)) |> ignore
      },
      size=() => (200.0, 50.0),
      layout=zoom_box_layout(200.0, 100.0),
    )
    |> ignore
    f.ui.surface(f.scope, page.viewport, layout=zoom_box_layout(300.0, 1000.0))
    |> ignore
    let shaper = @engine.DeterministicMetricsShaper::new()
    f.text_frames(shaper)
    zoom.zoom_to(2.0)
    f.text_frames(shaper)
    assert_eq(
      f.scene().accepted_node(inner[0].id()).unwrap().map.scale().1,
      2.0,
    )
    let moved = if dispatch {
      f.driver.push_scroll(80.0, 40.0, 0.0, 24.0, phase=Began)
    } else {
      f.scene().apply_scroll_ext(1UL, Began, None, true, 80.0, 40.0, 0.0, 24.0)
    }
    got.push((moved, f.scene().scroll_offset(page.viewport.id()).unwrap().1))
  }
  assert_eq(got, [(true, 24.0), (true, 24.0)])
}

///|
test "a wheel handler leaves the transparent margin of a popup open to the page" {
  let (f, page) = wheel_page("handler")
  let pane = f.ui.surface(
    f.scope,
    page.viewport,
    layout=zoom_box_layout(420.0, 1000.0),
  )
  f.ui.surface(f.scope, pane, layout=zoom_box_layout(800.0, 800.0)) |> ignore
  assert_true(
    f.driver.show_layer(f.scope, () => true, @signal.LayerSpec::new(20UL), (
      sc,
      mount,
    ) => {
      mount.write_layout({ ..zoom_box_layout(100.0, 100.0), margin_r: 40.0, })
      |> ignore
      f.ui.surface(sc, mount, layout=zoom_box_layout(100.0, 100.0)) |> ignore
    }),
  )
  f.publish_wheel_page()
  let wrapper = f.scene().find_unique_by_key(20UL)
  let r = f.scene().window_rect(wrapper).unwrap()
  let (x, y) = (r.x + r.w - 5.0, r.y + r.h / 2.0)
  assert_eq(f.scene().hit_test_accepted_ext(x, y), wrapper)
  assert_true(f.driver.push_scroll(x, y, 0.0, 24.0, phase=Began))
  assert_eq(f.scene().scroll_offset(page.viewport.id()), Some((0.0, 24.0)))
}

///|
test "a held link survives an edit before its first styled run" {
  for bounded in [false, true] {
    let link = "[Read **this** now](/go)"
    let calls = []
    let r = reader(Markdown("old " + link), bounded, on_link=l => {
      calls.push(l.url)
    })
    let (x, y) = r.point("old Read this now", 10)
    r.f.driver.push_pointer(x, y, Down)
    r.source.set(Markdown("newer " + link))
    r.frame()
    r.f.driver.push_pointer(x, y, Up)
    assert_eq(calls, ["/go"])
  }
}

///|
test "Shift Up from the first body cell bypasses the second line of a neighbouring header" {
  for bounded in [false, true] {
    let header = "a longer column heading"
    let r = reader(Markdown("A|" + header + "\n-|-\nC|D"), bounded, w=230.0)
    let scene = r.f.scene()
    assert_true(
      scene.abs_rect(r.text_id(header)).unwrap().h >
      scene.abs_rect(r.text_id("A")).unwrap().h,
    )
    let (x, y) = r.point("C", 0)
    r.f.click_at(x, y)
    r.f.press(@engine.vk_up, mods=@engine.mod_shift) |> ignore
    check_selection(r.view.region.unwrap(), 0, 0, "A\t" + header + "\n")
  }
}
