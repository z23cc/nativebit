///|
test "reader find spans rich runs, cells and code without changing selection" {
  let r = reader(
    Markdown(
      "🌿 **Te**st Test testing\n\nA|B\n-| -\nTest|y\n\n```mbt\nTEST\n```",
    ),
    false,
  )
  let region = r.view.region.unwrap()
  region.select_all()
  let copy = region.selected_text()
  let f = r.view.finder
  assert_eq(f.plain_text(), copy)
  f.find("test", ignore_case=true, whole_word=true)
  assert_eq(f.matches().length(), 4)
  assert_eq(f.matches()[0].start, 3)
  assert_true(f.step(backward=true))
  assert_eq(f.current(), Some(3))
  assert_true(f.step())
  assert_eq(f.current(), Some(0))
  r.frame()
  assert_eq(region.selected_text(), copy)
  f.find("[", regex=true)
  assert_eq(f.find_error(), "Invalid regex")
  assert_false(f.step())
  f.find("x".repeat(129), regex=true)
  assert_eq(f.find_error(), "Search limit")
  let long = reader(
    Markdown("one\n\n".repeat(50) + "x".repeat(65500) + "\n\none"),
    true,
  )
  long.view.finder.find("ONE", ignore_case=true)
  assert_eq(long.view.finder.matches().length(), 51)
  long.view.finder.find("one", regex=true)
  assert_eq(long.view.finder.find_error(), "Search limit")
  assert_eq(long.view.finder.matches(), [])
  f.find("T.st", regex=true, whole_word=true)
  assert_eq(f.matches().length(), 3)
  assert_eq(f.find_error(), "")
}

///|
test "a snapshot keeps the growing prefix and drops changed hits permanently" {
  let r = reader(Growing("red\n\nred"), true, selectable=false)
  let f = r.view.finder
  f.find("red")
  let old = f.matches()
  assert_eq(old.length(), 2)
  assert_true(f.reveal(old[1]))
  r.source.set(Growing("red\n\nred wine\n\nred"))
  r.frame()
  assert_eq(f.matches(), old)
  r.source.set(Markdown("red\n\nnew red wine\n\nred"))
  r.frame()
  assert_eq(f.matches(), [old[0]])
  assert_false(f.reveal(old[1]))
  assert_eq(f.current(), None)
}

///|
test "virtual find reaches an unmounted paragraph" {
  let r = reader(Markdown("filler\n\n".repeat(300) + "end"), true, h=120)
  let f = r.view.finder
  f.find("end")
  assert_true(f.step())
  r.frame()
  assert_true(r.view.scroll.unwrap().offset().1 > 0)
  r.text_id("end") |> ignore
}

///|
test "log find retains the unfiltered wrapped lines and invalidates overwrite and eviction" {
  let f = fx(w=180)
  let b = @terminal.LogBuffer::new(line_limit=3)
  let wrap = f.scope.signal(true)
  b.append_text("first\n" + "x".repeat(50) + "\nlast")
  let v = f.ui.log_view(f.scope, f.root, 2UL, b, viewport_h=60, soft_wrap=() => {
    wrap.get()
  })
  f.frame()
  f.frame()
  let finder = v.finder
  let n = v.pane.list.total_rows()
  finder.find("first|last|x{40}", regex=true)
  let old = finder.matches()
  assert_eq(old.length(), 3)
  assert_true(finder.step())
  f.frame()
  assert_eq(n, v.pane.list.total_rows())
  assert_true(n > 3)
  wrap.set(false)
  f.frame()
  assert_eq(finder.matches(), old)
  b.append_text("\rLOST")
  f.frame()
  assert_eq(finder.matches(), [old[0], old[1]])
  b.append_text("\nmore")
  f.frame()
  assert_eq(finder.matches(), [old[1]])
  assert_false(finder.reveal(old[0]))
}

///|
test "readers can anchor a toolbar after dragging and clear its bounds" {
  let r = reader(Markdown("selected words"), false)
  let region = r.view.region.unwrap()
  let changes = []
  r.f.scope.effect(() => changes.push(region.dragging()))
  let (x, y) = r.point("selected words", 0)
  let (u, v) = r.point("selected words", 8)
  r.f.driver.push_pointer(x, y, Down)
  r.f.driver.push_pointer(u, v, Move)
  assert_true(region.dragging())
  r.f.driver.push_pointer(u, v, Up)
  assert_false(region.dragging())
  assert_true(changes.contains(true))
  assert_eq(changes.last(), Some(false))
  assert_true(region.bounds() is Some(box) && box.w > 0 && box.h > 0)
  region.clear()
  assert_eq(region.bounds(), None)
}

///|
fn expect_hit(
  f : Fx,
  view : @widgets.TextView,
  shaper : @engine.DeterministicMetricsShaper,
) -> Unit raise {
  let hit = view.finder.matches()[view.finder.current().unwrap()]
  let page = view.region.unwrap().text_items()
  let i = (page.index)(hit.key).unwrap()
  guard (page.shown)().iter().find_first(pair => pair.0 == i) is Some((_, id)) else {
    fail("unmounted")
  }
  let box = f.scene().settled_node(id, 480, 640).unwrap()
  guard box.visible_rect() is Some(clip) else { fail("no clip") }
  let ranges = f.scene().text_range_rects(shaper, id, hit.start, hit.end)
  assert_true(!ranges.is_empty())
  for rect in ranges {
    let r = box.map.map_rect(rect)
    assert_true(
      r.x >= clip.x - 0.01 &&
      r.x + r.w <= clip.x + clip.w + 0.01 &&
      r.y >= clip.y - 0.01 &&
      r.y + r.h <= clip.y + clip.h + 0.01,
      msg="hit \{r.x},\{r.y} size \{r.w},\{r.h} in \{clip.w},\{clip.h}",
    )
  }
}

///|
test "reveal brings line 150 of an unmounted 200 line block into view" {
  let r = reader(
    Markdown(
      "pad\n\n".repeat(60) +
      "```\n" +
      "x\n".repeat(149) +
      "target\n" +
      "x\n".repeat(50) +
      "```",
    ),
    true,
    h=300,
  )
  r.view.finder.find("target")
  assert_true(r.view.finder.step())
  r.frame()
  expect_hit(r.f, r.view, r.shaper)
}

///|
test "reveal brings a word deep inside a wrapped paragraph into view" {
  let r = reader(
    Markdown("word ".repeat(630) + "target " + "word ".repeat(120)),
    true,
    h=300,
  )
  r.view.finder.find("target")
  assert_true(r.view.finder.step())
  r.frame()
  expect_hit(r.f, r.view, r.shaper)
}

///|
test "reveal scrolls sideways inside a code block" {
  let r = reader(
    Markdown("```\n" + "x".repeat(299) + "target" + "y".repeat(100) + "\n```"),
    true,
    h=300,
  )
  r.view.finder.find("target")
  assert_true(r.view.finder.step())
  r.frame()
  expect_hit(r.f, r.view, r.shaper)
}

///|
test "reveal reaches a scroll area outside a reader without a height" {
  let f = layered_fx(w=480)
  let area = f.ui.scroll_area(f.scope, f.root, 7UL, height=240)
  let view = f.ui.text_view(f.scope, area.viewport, 8UL, () => {
    Markdown("pad\n\n".repeat(24) + "target")
  })
  let shaper = @engine.DeterministicMetricsShaper::new()
  f.frame_with(shaper)
  view.finder.find("target")
  assert_true(view.finder.step())
  f.frame_with(shaper)
  expect_hit(f, view, shaper)
}

///|
test "a pending find cannot pull back a second reveal, a new search or a manual scroll" {
  for action in 0..<3 {
    let r = reader(
      Markdown(
        "target\n\n" +
        "pad\n\n".repeat(120) +
        "```\n" +
        "x\n".repeat(149) +
        "target\n" +
        "x\n".repeat(50) +
        "```",
      ),
      true,
      h=300,
    )
    let finder = r.view.finder
    let scroll = r.view.scroll.unwrap()
    finder.find("target")
    let old = finder.matches()[1]
    assert_true(finder.step(backward=true))
    match action {
      0 => assert_true(finder.step())
      1 => finder.find("pad")
      _ => scroll.set_offset(0, 100)
    }
    r.frame()
    match action {
      0 => expect_hit(r.f, r.view, r.shaper)
      1 => {
        assert_eq(finder.current(), None)
        let page = r.view.region.unwrap().text_items()
        for (i, id) in (page.shown)() {
          guard (page.key)(i) == old.key else { continue }
          let box = r.f.scene().settled_node(id, 480, 640).unwrap()
          if box.visible_rect() is Some(clip) {
            let rect = r.f
              .scene()
              .text_range_rects(r.shaper, id, old.start, old.end)[0]
            assert_true(clip.intersect(box.map.map_rect(rect)) is None)
          }
        }
      }
      _ => assert_eq(scroll.offset().1, 100.0)
    }
  }
}

///|
test "find failures use dedicated translations in the editor and reader" {
  let (f, e) = editor_fx("test")
  let calls = []
  let ui = f.ui.with_words((key, s) => {
    match key {
      InvalidRegex => {
        calls.push("bad")
        "bad"
      }
      SearchLimit => {
        calls.push("limit")
        "limit"
      }
      _ => s
    }
  })
  ui.code_editor(f.scope, f.root, 81UL, e, width=480, height=240) |> ignore
  let reader = ui.text_view(f.scope, f.root, 82UL, () => Markdown("test"))
  e.find_options(regex=true)
  for (pattern, label) in [("[", "bad"), ("x".repeat(129), "limit")] {
    calls.clear()
    e.set_query(pattern) |> ignore
    f.frame()
    assert_true(calls.contains(label))
    reader.finder.find(pattern, regex=true)
    assert_eq(reader.finder.find_error(), label)
  }
}
