///|
// Elm: Runtime search, sort and copy keep the full selected line across same-name files
test "Runtime search, sort and copy keep the full selected line across same-name files" {
  let full_line = "needle omega: " + "段 🚀 ".repeat(110) + "TAIL  "
  let copies : Array[(String, (@signal.ClipboardResult) -> Unit)] = []
  let replay = rig(
    initial=with_files(initial_state(), [
      ("same.log", "ignore\r\n" + full_line + "\r\n"),
      ("same.log", "needle alpha\nignore"),
    ]),
    copy=(text, done) => copies.push((text, done)),
  )
  replay.search("needle")
  let _ = replay.node(StaticText, "2 matches")
  let selected = replay.s().grid.selected_key
  assert_true(selected is Some(_))
  replay.click(replay.node(Button, "Text"))
  let _ = replay.node(Button, "Text, sorted ascending")
  let _ = replay.node(Row, "same.log · 1 · needle alpha")
  assert_eq(replay.s().cursor, 1)
  assert_eq(replay.s().grid.selected_key, selected)
  replay.click(replay.node(Button, "Text, sorted ascending"))
  let _ = replay.node(Button, "Text, sorted descending")
  assert_eq(replay.s().cursor, 0)
  assert_eq(replay.s().grid.selected_key, selected)
  let first = replay
    .nodes()
    .filter(node => node.role == Row && node.row_index == 0)
  assert_eq(first.length(), 1)
  assert_true(
    first[0].label.has_prefix("Selected · same.log · 2 · needle omega: "),
  )
  assert_false(first[0].label.contains("TAIL"))
  replay.click(first[0], button=Secondary)
  replay.click(replay.node(MenuItem, "Copy line"))
  assert_eq(copies.length(), 1)
  assert_true(
    copies[0].0 == full_line,
    msg="clipboard lost part of the original line",
  )
  (copies[0].1)(Done)
  replay.tick(settle=true)
  let _ = replay.node(StaticText, "Copied")

  replay.search("not present")
  let _ = replay.node(StaticText, "0 matches")
  let _ = replay.node(StaticText, "No matches")
  assert_false(replay.nodes().any(node => node.role == Row))
  let copy = replay.node(Button, "Copy line")
  assert_false(copy.enabled)
  replay.click(copy)
  assert_eq(copies.length(), 1)
  replay.click(replay.node(Button, "Clear"))
  let _ = replay.node(StaticText, "3 lines")
  assert_eq(replay.node(TextField, "Search files").value, "")
}

///|
// Elm: Runtime opens the context menu from blank space in the second row
test "Runtime opens the context menu from blank space in the second row" {
  let replay = rig(
    initial=with_files(initial_state(), [("sample.log", "alpha\nbeta")]),
  )
  assert_eq(replay.s().grid.selected_key, Some(1UL))
  let row = replay.visible_row(1)
  let text = replay.node(StaticText, "beta")
  let line = replay.node(StaticText, "2")
  let center_x = row.rect.x + row.rect.w / 2.0
  assert_true(center_x > text.rect.x + text.rect.w)
  assert_true(center_x > line.rect.x + line.rect.w)
  replay.click(row, button=Secondary)
  let _ = replay.node(MenuItem, "Copy line")
  assert_eq(replay.s().grid.selected_key, Some(2UL))
}

///|
// Elm: a release after import must not act on a replacement document
test "a release after import must not act on a replacement document" {
  for copy in [false, true] {
    let copies : Array[String] = []
    let h = rig(
      initial=with_files(initial_state(), [("a.log", "alpha\nbeta")]),
      copy=(text, done) => {
        copies.push(text)
        done(Done)
      },
    )
    h.send(begin_import(1, 1))
    h.tick(settle=true)
    let node = if copy {
      h.node(Button, "Copy line")
    } else {
      h.nodes().filter(n => n.role == Row && n.row_index == 1)[0]
    }
    let x = node.rect.x + node.rect.w / 2.0
    let y = node.rect.y + node.rect.h / 2.0
    h.hold(x, y)
    h.tick(settle=true)
    h.send(import_file(1, "b.log", "new\nreplacement"))
    h.tick(settle=true)
    assert_eq(h.s().docs[0].name, "b.log")
    assert_eq(h.s().grid.selected_key, Some(1UL))
    h.release_stale(x, y)
    h.tick(settle=true)
    assert_eq(copies, [])
    assert_eq(h.s().grid.selected_key, Some(1UL))
    if copy {
      h.click(h.node(Button, "Copy line"))
      assert_eq(copies, ["new"])
    } else {
      h.click(h.visible_row(1))
      assert_eq(h.s().grid.selected_key, Some(2UL))
    }
  }
}

///|
// Elm: Runtime ignores a held Copy line release after search replaces the results
test "Runtime ignores a held Copy line release after search replaces the results" {
  let copies : Array[String] = []
  let replay = rig(initial=initial_state(), copy=(text, done) => {
    copies.push(text)
    done(Done)
  })
  let before = replay.s()
  replay.search("Cache expired", settle=false)
  let _ = replay.finish_search(before)
  let committed = replay.s()
  assert_eq(committed.rows, [stride + 1])

  replay.search("Build completed", settle=false)
  assert_true(replay.s().search is Some(_))
  let { x, y, w, h, } = replay.node(Button, "Copy line").rect
  let px = x + w / 2.0
  let py = y + h / 2.0
  replay.hold(px, py)
  replay.tick()
  assert_true(replay.s().search is Some(_))

  let _ = replay.finish_search(committed)
  assert_eq(replay.s().rows, [stride + 2])
  let copy = replay.node(Button, "Copy line")
  let { x, y, w, h, } = copy.rect
  assert_true(px >= x && px < x + w && py >= y && py < y + h)
  replay.release_stale(px, py)
  replay.tick(settle=true)
  assert_eq(copies, [])

  replay.click(copy)
  assert_eq(copies, ["INFO    Build completed"])
}

///|
// Elm: Runtime shows synchronous Copy denied during search and after results commit
test "Runtime shows synchronous Copy denied during search and after results commit" {
  let copies : Array[String] = []
  let replay = rig(initial=initial_state(), copy=(text, done) => {
    copies.push(text)
    done(Denied)
  })
  let before = replay.s()
  replay.search("Snapshot saved", settle=false)
  replay.click(replay.node(Button, "Copy line"), settle=false)
  assert_true(replay.s().search is Some(_))
  let _ = replay.node(StaticText, "Copy denied")

  let _ = replay.finish_search(before)
  replay.tick(settle=true)
  assert_eq(replay.s().query, "Snapshot saved")
  let _ = replay.node(StaticText, "Copy denied")
  assert_eq(copies, ["INFO    Connected to the local workspace"])
}

///|
// Elm: Runtime accepts a late Copy denial after search completes or Escape cancels
test "Runtime accepts a late Copy denial after search completes or Escape cancels" {
  for escape in [false, true] {
    let copies : Array[(String, (@signal.ClipboardResult) -> Unit)] = []
    let replay = rig(initial=initial_state(), copy=(text, done) => {
      copies.push((text, done))
    })
    let before = replay.s()
    replay.search("Snapshot saved", settle=false)
    replay.click(replay.node(Button, "Copy line"), settle=false)
    assert_true(replay.s().search is Some(_))
    let _ = replay.node(StaticText, "Copying…")
    assert_eq(copies.length(), 1)
    assert_eq(copies[0].0, "INFO    Connected to the local workspace")

    if escape {
      replay.key(@engine.vk_escape)
      assert_committed_view(replay.s(), before)
    } else {
      let _ = replay.finish_search(before)
      replay.tick(settle=true)
      assert_eq(replay.s().query, "Snapshot saved")
    }
    assert_true(replay.s().search is None)
    let _ = replay.node(StaticText, "Copying…")

    (copies[0].1)(Denied)
    replay.tick(settle=true)
    let _ = replay.node(StaticText, "Copy denied")
    assert_eq(copies.length(), 1)
  }
}
