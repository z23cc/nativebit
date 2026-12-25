///|
/// Details with the summary "sum" and the blocks "in" and "ner", between "ab" and "cd".
let details_text = "ab\n\n<details><summary>sum</summary>\n\nin\n\nner\n\n</details>\n\ncd"

///|
/// The rows that have nodes, each with its arrow and its room above.
fn RichPage::seen(self : RichPage) -> String raise {
  let { editor, .. } = self
  let view = editor.view.unwrap()
  let out = []
  for item in (view.rows.items(_ => ()).shown)() {
    let (i, _) = item
    guard view.rows.read(
        editor.layer.row_of_text(i),
        editor.layer.row_of_text(i) + 1,
      )
      is [row] else {
      fail("row \{i} is not there")
    }
    let text = match row.body {
      Whole(body) => body.inlines().map_or("*", text => text.plain_text())
      Row({ at, .. }) => "row \{at}"
    }
    let signs = row.levels.map(level => {
      match level.marker {
        Some(Turn(id)) => if editor.layer.is_closed(id) { "▸" } else { "▾" }
        _ => if level.bar is NoBar { " " } else { ">" }
      }
    })
    out.push("\{signs.join("")}\{text}")
  }
  out.join(" ")
}

///|
/// Presses the arrow before text `i`.
fn RichPage::arrow(self : RichPage, i : Int32) -> Unit raise {
  let (x, y) = self.point((i, 0))
  self.driver.push_pointer(x - 13.0, y, Down)
  self.driver.push_pointer(x - 13.0, y, Up)
  self.frame()
}

///|
test "the arrow closes details and opens them, and the document stays as it is" {
  let page = RichPage(details_text)
  let editor = page.editor
  let was = editor.doc.document()
  assert_eq(page.seen(), "ab ▾sum  in  ner cd")
  let open = page.point((4, 0)).1
  page.click((0, 1))
  page.arrow(1)
  assert_eq(page.seen(), "ab ▸sum cd")
  // The caret stays, and what comes behind moves up.
  assert_eq(editor.draw(), "a|b⏎sum⏎in⏎ner⏎cd")
  let closed = page.point((2, 0)).1
  assert_true(closed < open - 40.0)
  assert_true(closed > page.point((1, 0)).1 + 20.0)
  assert_true(editor.doc.document() == was && !editor.can_undo())
  // Text comes where it should with rows missing between.
  page.click((2, 1))
  page.type_text("x")
  assert_eq(editor.draw(), "ab⏎sum⏎in⏎ner⏎cx|d")
  page.arrow(1)
  assert_eq(page.seen(), "ab ▾sum  in  ner cxd")
}

///|
test "what is selected always shows, and closed details are one step" {
  let page = RichPage(details_text)
  let editor = page.editor
  // Closed around the caret, which goes to the summary.
  page.click((3, 1))
  let primary = page.driver.primary_mod()
  let turn = () => {
    let tier = page.driver.push_key(
      @signal.KeyInput::key(@engine.vk_return, mods=primary),
    )
    page.frame()
    tier
  }
  assert_eq(turn(), L3)
  assert_eq(page.seen(), "ab ▸sum cd")
  assert_eq(editor.draw(), "ab⏎sum|⏎in⏎ner⏎cd")
  // Arrows and lines go past what does not show, and a drag takes all of it.
  page.keys([@engine.sel_move_right])
  assert_eq(editor.draw(), "ab⏎sum⏎in⏎ner⏎|cd")
  page.keys([@engine.sel_move_up])
  assert_eq(editor.draw(), "ab⏎|sum⏎in⏎ner⏎cd")
  page.keys([
    @engine.sel_move_down_and_modify_selection, @engine.sel_move_right_and_modify_selection,
  ])
  assert_eq(editor.draw(), "ab⏎‹sum⏎in⏎ner⏎c›d")
  assert_eq(page.seen(), "ab ▸sum cd")
  // What the app selects opens them, and so does Enter, which goes into them.
  let inner : @richdoc.Pos = {
    text: editor.doc.block(3).unwrap().id,
    offset: 1,
  }
  assert_true(editor.select(inner, inner))
  page.frame()
  assert_eq(page.seen(), "ab ▾sum  in  ner cd")
  page.click((1, 3))
  assert_eq(turn(), L3)
  page.keys([@engine.sel_insert_newline])
  assert_eq(page.seen(), "ab ▾sum    in  ner cd")
  assert_eq(editor.draw(), "ab⏎sum⏎|⏎in⏎ner⏎cd")
  // Outside of details the key is not taken.
  page.click((0, 0))
  assert_eq(turn(), Unhandled)
}

///|
test "an undo opens what it changed, and what a peer writes leaves them closed" {
  let page = RichPage(details_text)
  let editor = page.editor
  page.click((2, 2))
  page.type_text("x")
  page.arrow(1)
  assert_eq(page.seen(), "ab ▸sum cd")
  page.by_peer(peer => {
    let at : @richdoc.Pos = { text: peer.block(3).unwrap().id, offset: 0, }
    peer.select(at, at)
    peer.run(Enter, at_ms=0UL)
  })
  assert_eq(page.seen(), "ab ▸sum cd")
  assert_eq(editor.draw(), "ab⏎sum|⏎inx⏎⏎ner⏎cd")
  assert_true(editor.undo())
  page.frame()
  assert_eq(page.seen(), "ab ▾sum  in    ner cd")
  assert_eq(editor.draw(), "ab⏎sum⏎in|⏎⏎ner⏎cd")
}

///|
test "an undo in closed details far away brings the caret into sight" {
  let cells = Array::makei(8, k => "<td>cell \{k}</td>").join("")
  let lines = Array::makei(40, i => "line \{i}\n\n").join("")
  let page = RichPage(
    "<details><summary>sum</summary>\n\n\{lines}<table><tr>\{cells}</tr></table>\n\n</details>\n\n" +
    "after\n\n".repeat(60),
    height=200.0,
  )
  let { editor, driver, .. } = page
  page.click((0, 1))
  guard editor.doc.block(0).unwrap().levels[0] is Fold(id) else {
    fail("no details")
  }
  for column in [7, 0] {
    let at = editor.in_table(0, column, 2)
    assert_true(editor.select(at, at))
    page.type_text("x")
    editor.turn(id)
    page.host_key(@engine.vk_end, driver.primary_mod())
    assert_eq(editor.spot(), "#101|5")
    assert_true(editor.layer.is_closed(id))
    // As the key does.
    assert_true(editor.undo())
    editor.reveal()
    page.frame()
    assert_eq(editor.spot(), "0,\{column}|2")
    let caret = editor.view.unwrap().caret().unwrap()
    let { x, y, .. } = driver
      .scene()
      .text_caret_rect(page.shaper, caret.text, caret.edit.focus)
      .unwrap()
    assert_true(
      x >= 16.0 && x <= 464.0 && y >= 40.0 && y <= 240.0,
      msg="column \{column}: \{x}, \{y}",
    )
  }
}

///|
test "details in details, and at the end of the document" {
  let page = RichPage(
    "<details><summary>a</summary>\n\n<details><summary>b</summary>\n\nc\n\n</details>\n\nd\n\n</details>",
  )
  let bottom = () => {
    page.editor.view.unwrap().rows.read(
      page.editor.layer.row_at(page.editor.doc.count()) - 1,
      99,
    )[0].bottom
  }
  let room = bottom()
  assert_true(room > 0.0)
  assert_eq(page.seen(), "▾a  ▾b   c  d")
  page.arrow(1)
  assert_eq(page.seen(), "▾a  ▸b  d")
  page.arrow(0)
  assert_eq(page.seen(), "▸a")
  // The room below the document is below what shows of it.
  assert_eq(bottom(), room)
  // The inner ones are as they were.
  page.arrow(0)
  assert_eq(page.seen(), "▾a  ▸b  d")
}

///|
test "a document that is read starts with closed details, which open" {
  let page = RichPage(details_text, read_only=true)
  assert_eq(page.seen(), "ab ▸sum cd")
  page.arrow(1)
  assert_eq(page.seen(), "ab ▾sum  in  ner cd")
  // By the key, too.
  page.click((1, 1))
  let primary = page.driver.primary_mod()
  page.host_key(@engine.vk_return, primary)
  assert_eq(page.seen(), "ab ▸sum cd")
  page.host_key(@engine.vk_return, primary)
  assert_eq(page.seen(), "ab ▾sum  in  ner cd")
  // It is a rule for the start: they stay as they are when the lock changes.
  page.locked.set(false)
  page.frame()
  assert_eq(page.seen(), "ab ▾sum  in  ner cd")
  let page = RichPage(details_text)
  page.locked.set(true)
  page.frame()
  assert_eq(page.seen(), "ab ▾sum  in  ner cd")
}

///|
test "each way to close details shows the caret that moves to the summary" {
  for way in 0..<3 {
    let page = RichPage(
      "<details>\n\n\{grid_text(2, 8)}\n\nbody\n\n</details>\n\ntail",
    )
    let { editor, driver, .. } = page
    page.click((16, 1))
    let (x, y) = page.point((0, 0))
    ignore(driver.push_scroll(x + 5.0, y, 360.0, 0.0))
    page.frame()
    assert_true(page.lefts(0)[0].1 < -200.0)
    match way {
      0 => page.host_key(@engine.vk_return, driver.primary_mod())
      1 => {
        driver.push_pointer(x - 25.0, y, Down)
        driver.push_pointer(x - 25.0, y, Up)
      }
      _ => {
        assert_true(driver.encode_ax_publish_packet_v7(1U) is Some(_))
        driver.ax_published()
        let arrow = driver
          .scene()
          .hit_test_accepted(x - 25.0, y, require_action=true)
        let packed = (arrow.gen.to_uint64() << 32) | arrow.idx.to_uint64()
        assert_true(driver.push_ax_action_packed(1, packed))
      }
    }
    page.frame()
    page.frame()
    guard editor.doc.block(0).unwrap().levels[0] is Fold(id) else {
      fail("no details")
    }
    assert_true(editor.layer.is_closed(id), msg="way \{way}")
    assert_eq(editor.spot(), "0,0|4")
    let x = page.caret_x()
    assert_true(x >= 16.0 && x <= 464.0, msg="way \{way}: \{x}")
  }
  // A caret elsewhere stays, and so does what is in sight.
  let page = RichPage(details_text + "\n\nmore".repeat(60), height=200.0)
  page.editor.pick((64, 1), (64, 1))
  page.frame()
  page.arrow(1)
  page.frame()
  assert_eq(page.editor.spot(), "#64|1")
  assert_true(page.seen().has_prefix("ab ▸sum cd more"))
}

///|
test "details that nothing brings back are forgotten" {
  let page = RichPage(
    "alpha\n\nbeta\n\n<details><summary>s</summary>in</details>\n\n| c |\n|---|",
  )
  let { editor, .. } = page
  let layer = editor.layer
  let make = () => {
    editor.pick((0, 0), (1, 4))
    assert_true(editor.run(ToggleDetails))
    editor.turn(editor.details_here().unwrap())
  }
  let mut most = 0
  for _ in 0..<50 {
    make()
    most = most.max(layer.turned.length())
    assert_true(editor.undo())
  }
  assert_true(most <= 2, msg="\{most}")
  // Another step, and the last ones cannot come back. Text in a cell does not pay for finding out.
  guard editor.doc.block(4) is Some({ body: Table(table), .. }) else {
    fail("no table")
  }
  let cell : @richdoc.Pos = { text: table.cell(0, 0), offset: 1, }
  editor.doc.select(cell, cell)
  editor.change(doc => doc.insert("x", at_ms=0UL)) |> ignore
  assert_eq(layer.turned.length(), most)
  // After the next change of blocks nothing is looked for any more.
  editor.pick((0, 0), (0, 0))
  assert_true(editor.run(Enter))
  assert_true(!layer.may_hide())
  // With others that stay closed.
  guard editor.doc.block(3).unwrap().levels[0] is Fold(id) else {
    fail("no details")
  }
  editor.turn(id)
  for _ in 0..<50 {
    make()
    assert_true(editor.undo())
  }
  assert_true(layer.turned.length() <= 3 && layer.is_closed(id))
  // Those that an undo brings back are as they were.
  let page = RichPage("a\n\n\{details_text}")
  page.arrow(2)
  page.editor.pick((0, 0), (5, 1))
  page.type_text("x")
  assert_eq(page.seen(), "xd")
  assert_true(page.editor.run(Enter))
  assert_true(page.editor.undo() && page.editor.undo())
  page.frame()
  assert_eq(page.seen(), "a ab ▸sum cd")
}

///|
test "text behind details that are pasted into it shows when they close" {
  let source = rich("<details><summary>Title</summary>Body</details>")
  source.pick((0, 0), (1, 4))
  let slice = source.doc.copy()
  for by_html in [false, true] {
    let page = RichPage("abcd")
    let { editor, .. } = page
    page.click((0, 2))
    if by_html {
      let html = @richdoc.write_html(slice)
      editor.paste({ text: "Title\nBody", html, }, false)
    } else {
      assert_true(editor.run(Paste(slice)))
    }
    page.frame()
    assert_eq(page.seen(), "ab ▾Title  Body cd")
    page.arrow(1)
    assert_eq(page.seen(), "ab ▸Title cd")
  }
}

///|
test "a screen reader has a button that says whether details are open" {
  let page = RichPage("\{details_text}\n\n<details>\n\n---\n\n</details>")
  let { driver, .. } = page
  let buttons = () => {
    page.told().filter(node => node.0 == 27).map(node => node.3)
  }
  // Without words in the summary it says what it is.
  assert_eq(buttons(), ["sum", "Details"])
  assert_true(driver.encode_ax_publish_packet_v7(1U) is Some(_))
  driver.ax_published()
  let (x, y) = page.point((1, 0))
  let hit = () => {
    driver.scene().hit_test_accepted(x - 13.0, y, require_action=true)
  }
  let arrow = hit()
  let packed = (arrow.gen.to_uint64() << 32) | arrow.idx.to_uint64()
  assert_true(driver.push_ax_action_packed(1, packed))
  page.frame()
  assert_eq(page.seen(), "ab ▸sum cd ▾*")
  // It is the same node after that, or the reader would lose its place.
  assert_true(hit() == arrow)
}
