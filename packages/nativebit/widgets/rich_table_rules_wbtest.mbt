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
