///|
fn RichEditor::flat(self : RichEditor) -> String {
  lines_of(self.doc).join(" ")
}

///|
test "an edit of a host with a range is for that, and not for what is selected now" {
  let table = "|aa|bb|cc|\n|---|---|---|\n|dd|ee|ff|"
  let cases : Array[(String, Int32, String, String)] = [
    // Before and behind the cells that it was shown.
    (table, 0, "Zaa bb cc dd ee ff", "0,0|1"),
    (table, 1, "aa bbZ cc dd ee ff", "0,1|3"),
    ("![a](b)\n\n\{table}", 0, "Z \u{FFFC} aa bb cc dd ee ff", "#0|1"),
    ("![a](b)\n\n\{table}", 1, "\u{FFFC} Z aa bb cc dd ee ff", "#1|1"),
  ]
  for case in cases {
    let (markdown, at, text, spot) = case
    let editor = rich(markdown)
    let first = editor.doc.block(0).unwrap()
    if first.body is Table(_) {
      editor.select(editor.in_table(0, 0, 1), editor.in_table(0, 1, 1))
      |> ignore
    } else {
      editor.pick((0, 0), (0, 1))
    }
    let host = LateHost(editor)
    editor.select(editor.in_table(1, 1, 1), editor.in_table(1, 2, 1)) |> ignore
    host.put(at, 0, "Z")
    assert_eq(editor.flat(), text)
    assert_eq(editor.spot(), spot)
  }
  // For all that it was shown it is as typing, which is for what is selected.
  let editor = rich(table)
  editor.select(editor.in_table(0, 0, 1), editor.in_table(0, 1, 1)) |> ignore
  let host = LateHost(editor)
  editor.select(editor.in_table(1, 1, 1), editor.in_table(1, 2, 1)) |> ignore
  host.put(0, 1, "Z")
  assert_eq(editor.flat(), "aa bb cc dd Z ")
}

///|
test "cells that are selected have the buttons, wherever the selection starts in them" {
  // Between the end of one text and the start of the next there is no glyph.
  for start in [0, 3, 4] {
    let page = bubble_page(grid_text(2, 2))
    let editor = page.editor
    page.click((0, start))
    while editor.spot() != "[0,0 0,1]" {
      page.keys([@engine.sel_move_right_and_modify_selection])
    }
    assert_true(page.has_buttons())
    page.host_key(0U, page.driver.primary_mod(), chars="k")
    assert_true(page.has_field())
    page.type_text("a.com")
    assert_eq(editor.flat(), "r0c0 r0c1 r1c0 r1c1")
    page.host_key(@engine.vk_return, 0U, chars="\r", selectors=[
      @engine.sel_insert_newline,
    ])
    assert_true(editor.markdown().contains("[r0c0](https://a.com)"))
    assert_true(editor.markdown().contains("[r0c1](https://a.com)"))
    assert_false(editor.markdown().contains("[r1"))
  }
}

///|
test "an edit of many cells goes through the views that a host names, and no others" {
  let (rows, columns) = (129, 12)
  // Behind all that is selected, and for all of it, with what is selected now.
  for case in [(0, false), (1, false), (0, true)] {
    let (at, formats) = case
    let editor = rich(grid_text(rows, columns))
    let grow = (row, column) => {
      editor.select(editor.in_table(0, 0, 4), editor.in_table(row, column, 0))
      |> ignore
    }
    // The host asks for the text, and so it has a session.
    editor.driver.confirmed_edit() |> ignore
    for column in 1..<columns {
      grow(0, column)
    }
    for row in 1..<(rows - 2) {
      grow(row, columns - 1)
    }
    let host = LateHost(editor)
    grow(rows - 2, columns - 1)
    let { log, views, .. } = editor.host
    assert_eq((views.length(), log.work.val), (max_host_views, 0))
    let cells = (rows - 1) * columns
    assert_true(editor.run(if formats { Toggle(Bold) } else { Delete }))
    let work = log.work.val
    assert_true(work >= cells && work <= 2 * cells, msg="\{work}")
    host.put(at, 0, "Z")
    assert_true(log.work.val <= 6 * cells, msg="\{log.work.val}")
    let first = if formats { "Zr0c0" } else { "Z" }
    assert_eq(
      (
        editor.doc.text(editor.in_table(0, 0, 0).text).unwrap().text(),
        editor.spot(),
      ),
      (first, "0,0|1"),
    )
  }
}

///|
test "a text that an assistive technology was told before the last one has its places" {
  let editor = rich("abc\n\ndef")
  editor.pick((0, 1), (0, 1))
  let was = editor.host.read()
  editor.pick((1, 1), (1, 1))
  assert_true(editor.host.read().number != was.number)
  editor.peer((0, 0), peer => peer.insert("XY", at_ms=0UL))
  assert_true(editor.host.replace("Z", was.number, 0UL) is Some(_))
  assert_eq(editor.flat(), "XYZ def")
}

///|
test "a view from before the log is as one that was never there" {
  let editor = rich("abc\n\ndef\n\n\{grid_text(300, 64)}")
  let written = () => {
    let lines = editor.draw().split("⏎").collect()
    "\{lines[0]} \{lines[1]}"
  }
  // A peer takes the table away and back until the log is full.
  let fill = () => {
    let peer = @richdoc.Editor::new(editor.document(), site=9U)
    let table = editor.id(2)
    let start = editor.host.log.start
    peer.select({ text: table, offset: 0, }, { text: table, offset: 1, })
    let mut sent = peer.run(Delete, at_ms=0UL)
    for i in 0..<8 {
      assert_true(editor.apply_remote(sent.unwrap().edits))
      sent = if i % 2 == 0 { peer.undo() } else { peer.redo() }
    }
    let { log, .. } = editor.host
    assert_true(log.start > start && log.weight <= max_host_log)
  }
  editor.pick((0, 1), (0, 1))
  let was = editor.host.read()
  let host = LateHost(editor)
  editor.pick((1, 1), (1, 1))
  let told = editor.host.read()
  fill()
  host.put(0, 1, "Z")
  assert_true(editor.host.replace("Z", was.number, 0UL) is None)
  assert_eq(written(), "abc d|ef")
  assert_true(editor.host.read().number == told.number)
  // What the host has now is known, whatever comes in between.
  editor.host([SetMarkedText(-1, 0, 1, 0, "n", [])])
  fill()
  assert_eq(written(), "abc d[n|]ef")
  editor.host([InsertText(1, 1, "你")])
  assert_eq(written(), "abc d你|ef")
}

///|
/// The boxes that are selected, and the spot that the buttons go by.
fn RichPage::boxes(self : RichPage) -> (Array[Int32], @nb.Rect?) {
  let { layer, view, .. } = self.editor
  let view = view.unwrap()
  let out = []
  for i in 0..<layer.text_at(self.editor.doc.count()) {
    if view.rows.share(i) is Whole(_) {
      out.push(i)
    }
  }
  (out, self.driver.scene().window_rect(self.part(0x52425350UL)))
}

///|
test "a rectangle is the same whichever corner it starts from, with its ends out of sight" {
  let mut first = None
  for corner in 0..<4 {
    let page = bubble_page(grid_text(4, 10))
    let editor = page.editor
    page.click((10, 0))
    let (row, column) = (1 + corner / 2, corner % 2 * 9)
    editor.select(
      editor.in_table(row, column, 0),
      editor.in_table(3 - row, 9 - column, 0),
    )
    |> ignore
    page.frame()
    let old = page.lefts(4)[0].1
    page.driver.push_scroll(290.0, 185.0, old - 180.0, 0.0) |> ignore
    page.frame()
    // The first and the last column are beside the page.
    assert_true(page.lefts(0)[0].1 < -100.0 && page.lefts(9)[0].1 > 600.0)
    let now = page.boxes()
    assert_eq(now.0, Array::makei(20, i => 10 + i))
    assert_eq(now, first.unwrap_or(now))
    first = Some(now)
    // The text of the picked cells is drawn as picked in the same ones.
    for row in 0..<4 {
      let id = editor.doc.block(0).unwrap().id
      assert_eq(
        editor.view.unwrap().rows.picked(id, row),
        if row is (1..<3) {
          Some((0, 9))
        } else {
          None
        },
      )
    }
    assert_true(page.has_buttons())
    page.host_key(0U, page.driver.primary_mod(), chars="k")
    assert_true(page.has_field())
  }
}

///|
test "a drag that leaves the table and comes back goes on from where it began" {
  for text in 1..<5 {
    let page = RichPage("before\n\n\{grid_text(2, 2)}\n\nafter")
    let editor = page.editor
    let (row, column) = ((text - 1) / 2, (text - 1) % 2)
    page.pointer((text, 2), Down)
    for outside in [0, 5] {
      page.pointer((outside, 1), Move)
      assert_true(editor.spot().has_prefix("#"))
      page.pointer((text, 3), Move)
      assert_eq(editor.spot(), "\{row},\{column}:2-3")
      page.pointer((text, 1), Move)
      assert_eq(editor.spot(), "\{row},\{column}:2-1")
    }
    // What a peer writes at the same time moves the place with its characters.
    page.pointer((5, 1), Move)
    let at = editor.in_table(row, column, 0)
    let peer = @richdoc.Editor::new(editor.doc.document(), site=9U)
    peer.select(at, at)
    assert_true(editor.apply_remote(peer.insert("X", at_ms=0UL).unwrap().edits))
    page.frame()
    page.pointer((text, 5), Move)
    page.pointer((text, 5), Up)
    assert_eq(editor.spot(), "\{row},\{column}:3-5")
  }
}

///|
fn RichEditor::widths(self : RichEditor) -> Array[Int32?] {
  let i = self.doc.index_of(self.in_table(0, 0, 0).text).unwrap()
  guard self.doc.block(i).unwrap().body is Table(table) else { return [] }
  table.columns.iter().map(column => column.width).collect()
}

///|
test "every row has the lines of its columns, and the release says how wide one is" {
  for rows, is_rtl in ({ 1: false, 5: true } : Map[Int32, Bool]) {
    let page = RichPage(grid_text(rows, 8), height=260.0)
    let { driver, editor, .. } = page
    if is_rtl {
      driver.bind_direction(page.field.scope(), () => Rtl)
      page.frame()
    }
    let out : Float = if is_rtl { -1.0 } else { 1.0 }
    driver.push_scroll(100.0, 60.0, out * 90.0, 0.0) |> ignore
    page.frame()
    let caret = editor.spot()
    for row in 0..<rows {
      let rect = driver.scene().abs_rect(page.node(row * 8 + 1)).unwrap()
      let x = if is_rtl { rect.x - 12.5 } else { rect.x + rect.w + 11.5 }
      let push = (dx : Float, phase : @engine.PointerPhase) => {
        driver.push_pointer(
          x + out * dx,
          rect.y + 5.0,
          phase,
          now_ns=page.now_ns,
        )
        page.frame()
      }
      let drag = (moved : Float, released : Float) => {
        push(0.0, Down)
        push(moved, Move)
        push(released, Up)
        editor.widths()[1]
      }
      // The last move is not where the button goes up.
      assert_eq(drag(15.0, 35.0), Some(155))
      assert_true(editor.undo())
      page.frame()
      assert_eq(drag(15.0, 0.0), None)
      assert_false(editor.can_undo())
      assert_eq(editor.spot(), caret)
    }
  }
}

///|
/// Where the caret is on the page.
fn RichPage::caret_x(self : RichPage) -> Float {
  let caret = self.editor.view.unwrap().caret().unwrap()
  self.driver
  .scene()
  .text_caret_rect(self.shaper, caret.text, caret.edit.focus)
  .unwrap().x
}

///|
test "the caret comes into sight both ways, also in a row that was not there" {
  for
    rows, is_rtl in (
      { 4: false, 25: true, 26: false, 200: false } : Map[Int32, Bool]) {
    let page = RichPage(grid_text(rows, 8), height=200.0)
    let { driver, editor, .. } = page
    if is_rtl {
      driver.bind_direction(page.field.scope(), () => Rtl)
      page.frame()
    }
    page.click((0, 1))
    let look = () => {
      let x = page.caret_x()
      assert_true(
        x >= 16.0 && x <= 464.0,
        msg="\{rows} rows: the caret is at \{x}",
      )
      // All rows are where the one with the caret is.
      let at = []
      for id, box in editor.view.unwrap().rows.boxes {
        if editor.doc.cell(id) is Some((_, _, 0)) {
          at.push(driver.scene().abs_rect(box).unwrap().x)
        }
      }
      at.sort()
      assert_eq((rows, at[0]), (rows, at[at.length() - 1]))
    }
    for _ in 0..<2 {
      page.host_key(@engine.vk_end, driver.primary_mod())
      assert_eq(editor.spot(), "\{rows - 1},7|\{"r\{rows - 1}c7".length()}")
      look()
      page.host_key(@engine.vk_home, driver.primary_mod())
      assert_eq(editor.spot(), "0,0|0")
      look()
    }
  }
}

///|
test "a drag past the side scrolls the table in whichever row it is" {
  for start, row in ({ 0: 0, 1: 2, 4: 3 } : Map[Int32, Int32]) {
    let page = RichPage(grid_text(5, 10), height=300.0)
    let { driver, editor, .. } = page
    page.click((10 * start, 1))
    page.now_ns += 2000000000UL
    let (_, y) = page.point((10 * row, 1))
    let push = (x : Float, phase : @engine.PointerPhase) => {
      page.now_ns += 18000000UL
      driver.set_frame_time_ns(page.now_ns)
      driver.push_pointer(x, y, phase, now_ns=page.now_ns)
      page.frame()
    }
    page.pointer((10 * start, 1), Down)
    for _ in 0..<40 {
      push(560.0, Move)
    }
    assert_eq(editor.spot(), "[\{start},0 \{row},9]")
    // And back, in the row that was pressed too.
    for _ in 0..<40 {
      push(-80.0, Move)
    }
    push(-80.0, Up)
    assert_eq(page.lefts(0)[0].1, 30.0)
  }
}

///|
test "peer drops selected cells" {
  let e = rich(grid_text(300, 64))
  let peer = @richdoc.Editor::new(e.doc.document())
  let a = e.in_table(0, 0, 0)
  let b = e.in_table(298, 63, 0)
  e.select(a, b) |> ignore
  peer.select(a, b)
  let u = peer.run(Table(DeleteRows), at_ms=0UL).unwrap()
  let log = e.host.log
  log.work.val = 0
  assert_true(e.apply_remote(u.edits))
  assert_true(log.work.val <= 299 * 64 + 2)
}
