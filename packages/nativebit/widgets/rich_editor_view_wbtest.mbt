///|
/// An editor on a page of 480 by 640, below 40 points of something else.
priv struct RichPage {
  editor : RichEditor
  driver : @signal.SceneDriver
  field : @signal.NodeHandle
  /// The page that the editor is on.
  around : @signal.NodeHandle
  shaper : @engine.DeterministicMetricsShaper
  mut now_ns : UInt64
  /// Whether the editor can only be read.
  locked : @signal.Signal[Bool]
}

///|
fn RichPage::RichPage(
  markdown : String,
  height~ : Float = 400.0,
  max_height? : () -> Float,
  image? : (@richdoc.Picture) -> @signal.ImageSource?,
  keys? : Array[(UInt32, RichAction)],
  on_link? : (@richdoc.Link) -> Unit,
  layers~ : Bool = true,
  spell? : SpellPort,
  read_only~ : Bool = false,
) -> RichPage raise {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let layout = @engine.LayoutStyle::default()
    .with_w(Pt(480.0))
    .with_h(Pt(640.0))
  let root = (if layers {
    driver.mount_layered_root(1UL, layout~)
  } else {
    driver.mount_root(1UL, layout~)
  }).unwrap()
  driver.set_surface_host(
    Some(
      @signal.SurfaceHost::new(
        @engine.MockPixelPort::new(),
        images=@engine.MockImagePort::new(),
      ),
    ),
  )
  let scope = root.scope()
  let ui = Ui::new(driver, scope)
  // All in a page that scrolls and takes the focus itself.
  let around = ui.add_box(scope, root, 2UL, layout={
    ..column_layout().with_h(Pt(640.0)),
    overflow: Clip,
  })
  driver.scene().set_control_flags(around.id(), @engine.ctrl_focusable)
  |> ignore
  ignore(driver.watch_scroll(around))
  ui.add_box(scope, around, 3UL, layout=column_layout().with_h(Pt(40.0)))
  |> ignore
  let editor = RichEditor::new(
    driver,
    scope,
    @richdoc.read_markdown(markdown).document,
  )
  if spell is Some(port) {
    assert_true(ui.spellcheck_rich(scope, editor, port))
  }
  let locked = scope.signal(read_only)
  let field = ui.rich_editor(
    scope,
    around,
    10UL,
    editor,
    height=() => height,
    max_height?,
    label="Notes",
    placeholder="Write",
    read_only=() => locked.get(),
    image?,
    keys?,
    on_link?,
  )
  let page : RichPage = {
    editor,
    driver,
    field,
    around,
    shaper: @engine.DeterministicMetricsShaper::new(),
    now_ns: 1000000000UL,
    locked,
  }
  page.frame()
  page
}

///|
fn RichPage::frame(self : RichPage) -> Unit raise {
  for _ in 0..<12 {
    match
      self.driver.frame_ext(self.shaper, viewport_w=480.0, viewport_h=640.0) {
      Staged(Accepted) | Unchanged => ()
      _ => fail("frame rejected")
    }
    if !self.driver.ext_needs_frame() {
      return
    }
  }
  fail("does not come to rest")
}

///|
/// The node of block `i`.
fn RichPage::node(self : RichPage, i : Int32) -> @engine.StableId raise {
  let view = self.editor.view.unwrap()
  guard (view.rows.items(_ => ()).shown)()
    .iter()
    .find_first(item => item.0 == i)
    is Some((_, id)) else {
    fail("block \{i} has no node")
  }
  id
}

///|
/// Where the caret before a character of block `i` is, or the middle of an atom.
fn RichPage::point(
  self : RichPage,
  at : (Int32, Int32),
) -> (Float, Float) raise {
  let id = self.node(at.0)
  let scene = self.driver.scene()
  let rect = match scene.text_caret_rect(self.shaper, id, at.1) {
    Some(rect) => rect
    None => scene.abs_rect(id).unwrap()
  }
  (rect.x + rect.w / 2.0, rect.y + rect.h / 2.0)
}

///|
fn RichPage::pointer(
  self : RichPage,
  at : (Int32, Int32),
  phase : @engine.PointerPhase,
  mods~ : UInt32 = 0U,
) -> Unit raise {
  let (x, y) = self.point(at)
  self.driver.push_pointer(x, y, phase, mods~, now_ns=self.now_ns)
}

///|
fn RichPage::click(
  self : RichPage,
  at : (Int32, Int32),
  count~ : Int32 = 1,
  mods~ : UInt32 = 0U,
) -> Unit raise {
  self.now_ns += 10000000000UL
  for _ in 0..<count {
    self.pointer(at, Down, mods~)
    self.pointer(at, Up, mods~)
    self.now_ns += 100000000UL
  }
  self.frame()
}

///|
fn RichPage::keys(
  self : RichPage,
  selectors : Array[UInt32],
  mods~ : UInt32 = 0U,
) -> Unit raise {
  for selector in selectors {
    self.driver.push_key({ ..@signal.KeyInput::selector(selector), mods, })
    |> ignore
    self.frame()
  }
}

///|
fn RichPage::type_text(self : RichPage, text : String) -> Unit raise {
  self.editor.host([InsertText(-1, 0, text)], ime=false)
  self.frame()
}

///|
test "a press puts the caret in a text, and what is typed comes there" {
  let page = RichPage("abc\n\ndef")
  let editor = page.editor
  page.click((1, 1))
  assert_eq(page.driver.scene().focused_id(), page.field.id())
  assert_eq(editor.draw(), "abc⏎d|ef")
  page.type_text("X")
  assert_eq(editor.draw(), "abc⏎dX|ef")
  assert_eq(page.driver.scene().text_of(page.node(1)).unwrap().0, "dXef")
  page.keys([@engine.sel_insert_newline])
  assert_eq(editor.draw(), "abc⏎dX⏎|ef")
  assert_eq(page.driver.scene().text_of(page.node(2)).unwrap().0, "ef")
  // The caret is drawn where the document has it.
  let caret = editor.view.unwrap().caret().unwrap()
  assert_eq((caret.text, caret.edit.focus), (page.node(2), 0))
}

///|
test "clicks select a word and a paragraph, and a drag goes on by them" {
  let page = RichPage("one two\n\nthree four")
  let editor = page.editor
  page.click((0, 5), count=2)
  assert_eq(editor.draw(), "one ‹two›⏎three four")
  page.click((0, 5), count=3)
  assert_eq(editor.draw(), "‹one two›⏎three four")
  page.click((0, 1))
  assert_eq(editor.draw(), "o|ne two⏎three four")
  page.click((1, 3), mods=@engine.mod_shift)
  assert_eq(editor.draw(), "o‹ne two⏎thr›ee four")
  // By words, forward and back over the first one.
  page.now_ns += 10000000000UL
  page.pointer((0, 5), Down)
  page.pointer((0, 5), Up)
  page.now_ns += 100000000UL
  page.pointer((0, 5), Down)
  page.pointer((1, 2), Move)
  assert_eq(editor.draw(), "one ‹two⏎three› four")
  page.pointer((0, 1), Move)
  assert_eq(editor.draw(), "‹one two›⏎three four")
  page.pointer((0, 1), Up)
}

///|
test "arrows go through the texts and stop at an atom" {
  let page = RichPage("ab\n\n---\n\ncd")
  let editor = page.editor
  let (left, right) = (@engine.sel_move_left, @engine.sel_move_right)
  page.click((0, 1))
  page.keys([right])
  assert_eq(editor.draw(), "ab|⏎\u{FFFC}⏎cd")
  page.keys([right])
  assert_eq(editor.draw(), "ab⏎‹\u{FFFC}›⏎cd")
  page.keys([right])
  assert_eq(editor.draw(), "ab⏎\u{FFFC}⏎|cd")
  page.keys([left])
  assert_eq(editor.draw(), "ab⏎‹\u{FFFC}›⏎cd")
  page.keys([left])
  assert_eq(editor.draw(), "ab|⏎\u{FFFC}⏎cd")
  page.keys([@engine.sel_move_right_and_modify_selection])
  page.keys([@engine.sel_move_right_and_modify_selection])
  page.keys([@engine.sel_move_right_and_modify_selection])
  assert_eq(editor.draw(), "ab‹⏎\u{FFFC}⏎c›d")
  page.keys([left])
  assert_eq(editor.draw(), "ab|⏎\u{FFFC}⏎cd")
  // By lines, one block at a time.
  let (up, down) = (@engine.sel_move_up, @engine.sel_move_down)
  page.click((0, 1))
  page.keys([down])
  assert_eq(editor.draw(), "ab⏎‹\u{FFFC}›⏎cd")
  page.keys([down])
  assert_eq(editor.draw(), "ab⏎\u{FFFC}⏎c|d")
  page.keys([up])
  assert_eq(editor.draw(), "ab⏎‹\u{FFFC}›⏎cd")
  page.keys([up])
  assert_eq(editor.draw(), "a|b⏎\u{FFFC}⏎cd")
  page.click((1, 0))
  assert_eq(editor.draw(), "ab⏎‹\u{FFFC}›⏎cd")
}

///|
test "words, lines and the ends of the document" {
  let page = RichPage("one two\n\nthree four")
  let editor = page.editor
  page.click((1, 0))
  page.keys([@engine.sel_move_word_right])
  assert_eq(editor.draw(), "one two⏎three| four")
  page.keys([@engine.sel_delete_word_backward])
  assert_eq(editor.draw(), "one two⏎| four")
  page.keys([@engine.sel_move_to_end_of_line])
  assert_eq(editor.draw(), "one two⏎ four|")
  page.keys([@engine.sel_delete_to_beginning_of_line])
  assert_eq(editor.draw(), "one two⏎|")
  let meta = @engine.mod_meta
  let press = (key : UInt32, mods : UInt32) => {
    page.driver.push_key(@signal.KeyInput::key(key, mods~)) |> ignore
    page.frame()
  }
  press(@engine.vk_up, meta)
  assert_eq(editor.draw(), "|one two⏎")
  press(@engine.vk_down, meta | @engine.mod_shift)
  assert_eq(editor.draw(), "‹one two⏎›")
  page.driver.push_key(@signal.KeyInput::chord(meta, 'b')) |> ignore
  assert_true(editor.style().bold)
  for _ in 0..<3 {
    page.driver.push_key(@signal.KeyInput::chord(meta, 'z')) |> ignore
  }
  assert_eq(editor.draw(), "one two⏎three| four")
}

///|
test "a press on the box of a task checks it and leaves the caret" {
  let page = RichPage("- [ ] a\n- [ ] b")
  let editor = page.editor
  page.click((0, 1))
  let (x, y) = page.point((1, 0))
  page.driver.push_pointer(x - 17.0, y, Down)
  page.driver.push_pointer(x - 17.0, y, Up)
  page.frame()
  assert_true(editor.doc.block(1).unwrap().levels[0] is Item(_, Task(true)))
  assert_eq(editor.draw(), "a|⏎b")
  page.type_text("c")
  assert_eq(editor.draw(), "ac|⏎b")
}

///|
/// What a new frame draws.
fn RichPage::quads(self : RichPage) -> Array[@engine.NbQuad] raise {
  self.driver.scene().mark_dirty(@engine.dirty_paint)
  let out = self.driver.frame_ext(
    self.shaper,
    viewport_w=480.0,
    viewport_h=640.0,
  )
  assert_true(out is Staged(Accepted))
  @engine.decode_packet(self.driver.staged_packet().unwrap()).quads
}

///|
test "a selected atom has a ring around it" {
  let page = RichPage("abc\n\n![dog](x)\n\ndef")
  let accent = Palette::light().accent
  // The field has one too, as it has the focus.
  let rings = () => {
    let field = page.driver.scene().abs_rect(page.field.id()).unwrap()
    page.quads().filter(q => q.border == accent && q.w < field.w)
  }
  page.click((0, 1))
  assert_eq(rings().length(), 0)
  page.click((1, 0))
  assert_eq(page.editor.draw(), "abc⏎‹\u{FFFC}›⏎def")
  let atom = page.driver.scene().abs_rect(page.node(1)).unwrap()
  guard rings() is [ring] else { fail("no ring, or more than one") }
  // On whole pixels.
  assert_true((ring.x - (atom.x - 4.0)).abs() <= 0.5)
  assert_true((ring.y - (atom.y - 4.0)).abs() <= 0.5)
  assert_true((ring.w - (atom.w + 8.0)).abs() <= 1.0)
  assert_true((ring.h - (atom.h + 8.0)).abs() <= 1.0)
}

///|
test "a selection over blocks has one color and keeps its caret" {
  let page = RichPage("abc\n\ndef\n\nghi")
  let editor = page.editor
  page.click((1, 0))
  for _ in 0..<3 {
    page.keys([@engine.sel_delete_forward])
  }
  page.click((0, 1))
  page.click((2, 2), mods=@engine.mod_shift)
  assert_eq(editor.draw(), "a‹bc⏎⏎gh›i")
  let caret = editor.view.unwrap().caret().unwrap()
  assert_eq(
    (caret.text, caret.edit.anchor, caret.edit.focus),
    (page.node(2), 0, 2),
  )
  let color = @engine.TextOverlayStyle::default().selection_bg
  let scene = page.driver.scene()
  let quads = page.quads()
  let drawn : (Float) -> Int32 = y => {
    let mut n = 0
    for quad in quads {
      if quad.fill == color && quad.y <= y && quad.y + quad.h >= y {
        n += 1
      }
    }
    n
  }
  for i in 0..<3 {
    let rect = scene.abs_rect(page.node(i)).unwrap()
    assert_eq(drawn(rect.y + rect.h / 2.0), 1)
  }
}

///|
test "Tab changes the level in a list and leaves the editor elsewhere" {
  let page = RichPage("- a\n- b\n\n```\nc\n```\n\nd")
  let editor = page.editor
  let levels = () => editor.doc.block(1).unwrap().levels.length()
  page.click((1, 1))
  page.keys([@engine.sel_insert_tab])
  assert_eq(levels(), 2)
  page.keys([@engine.sel_insert_backtab])
  assert_eq(levels(), 1)
  page.click((2, 1))
  page.keys([@engine.sel_insert_tab])
  assert_eq(editor.draw(), "a⏎b⏎c\t|⏎d")
  page.click((3, 1))
  page.keys([@engine.sel_insert_tab])
  assert_eq(editor.draw(), "a⏎b⏎c\t⏎d|")
  assert_true(page.driver.scene().focused_id() != page.field.id())
}

///|
test "a press while something is composed changes the session once" {
  let page = RichPage("abc\n\ndef")
  let editor = page.editor
  page.click((0, 1))
  editor.host([SetMarkedText(-1, 0, 1, 0, "n", [])])
  page.frame()
  assert_eq(editor.draw(), "a[n|]bc⏎def")
  let session = page.driver.ime_session()
  page.click((1, 1))
  assert_eq(editor.draw(), "anbc⏎d|ef")
  assert_true(!editor.is_composing())
  assert_true(page.driver.ime_session() - session <= 1U)
  assert_eq(page.driver.scene().focused_id(), page.field.id())
}

///|
test "an empty line is as high as one with text" {
  let page = RichPage("a\n\nb")
  let editor = page.editor
  let height = (i : Int32) => {
    page.driver.scene().abs_rect(page.node(i)).unwrap().h
  }
  let one = height(0)
  page.click((1, 0))
  page.keys([@engine.sel_delete_forward])
  assert_eq(editor.draw(), "a⏎|")
  assert_eq(height(1), one)
  let page = RichPage("```\na\n```")
  let height = () => page.driver.scene().abs_rect(page.node(0)).unwrap().h
  let one = height()
  page.click((0, 1))
  page.keys([@engine.sel_insert_newline])
  assert_eq(page.editor.draw(), "a\n|")
  assert_true((height() - one * 2.0).abs() < 1.0)
}

///|
test "a frame that may grow is as high as the document, within its limits" {
  let page = RichPage("one", height=100.0, max_height=() => 200.0)
  let editor = page.editor
  let height = () => page.driver.scene().abs_rect(page.field.id()).unwrap().h
  let top = () => page.driver.scene().abs_rect(page.node(0)).unwrap().y
  assert_eq(height(), 100.0)
  page.click((0, 3))
  let start = top()
  let mut was = height()
  let mut grew = 0
  while height() < 200.0 {
    page.driver.push_key(@signal.KeyInput::selector(@engine.sel_insert_newline))
    |> ignore
    // One frame has all of it, so that nothing jumps.
    page.driver.frame_ext(page.shaper, viewport_w=480.0, viewport_h=640.0)
    |> ignore
    if height() < 200.0 {
      assert_eq(top(), start)
    }
    assert_true(height() >= was)
    if height() > was {
      grew += 1
    }
    was = height()
    page.frame()
    assert_eq(height(), was)
  }
  assert_true(grew > 2)
  // From here on it scrolls.
  page.keys([@engine.sel_insert_newline, @engine.sel_insert_newline])
  assert_eq(height(), 200.0)
  assert_true(top() < start)
  ignore(editor.run(SelectAll))
  ignore(editor.run(Delete))
  page.frame()
  assert_eq((height(), top()), (100.0, start))
}

///|
fn RichPage::high(self : RichPage) -> Float {
  self.driver.scene().abs_rect(self.field.id()).unwrap().h
}

///|
test "a frame can be as high as a number of lines" {
  let page = RichPage("", height=rich_lines(3), max_height=() => rich_lines(6))
  page.click((0, 0))
  for line in 1..<9 {
    let high = page.high()
    assert_true(
      (high - rich_lines(line.max(3).min(6))).abs() < 0.01,
      msg="\{line} lines are \{high}",
    )
    page.keys([@engine.sel_insert_newline], mods=@engine.mod_shift)
  }
}

///|
test "a new width has its height in the next frame, whatever is in the document" {
  let words = "some words that take more than one line where it is narrow. "
  let page = RichPage(
    "\{words.repeat(3)}\n\n\{grid_text(3, 3)}\n\n![dog](x)\n\n" +
    "<details><summary>\{words}</summary>\n\n\{words.repeat(4)}\n\n</details>\n\n" +
    "- \{words}\n\n".repeat(30),
    height=100.0,
    max_height=() => 8000.0,
    // 400 by 300. Only the header of a PNG counts here.
    image=_ => {
      Some(
        @signal.ImageSource::bytes(
          b"\x89PNG\x0D\x0A\x1A\x0A\x00\x00\x00\x0DIHDR\x00\x00\x01\x90\x00\x00\x01\x2C\x08\x06\x00\x00\x00\x00\x00\x00\x00",
        ),
      )
    },
  )
  let { driver, around, shaper, .. } = page
  let picture = () => driver.scene().abs_rect(page.node(10)).unwrap()
  let highs = []
  for width in ([480.0, 300.0, 200.0, 480.0, 300.0] : Array[Float]) {
    around.write_layout({
      ..column_layout().with_h(Pt(640.0)).with_w(Pt(width)),
      overflow: Clip,
    })
    |> ignore
    let seen = Array::makei(8, _ => {
      driver.frame_ext(shaper, viewport_w=480.0, viewport_h=640.0) |> ignore
      page.high()
    })
    for high in seen[1:] {
      assert_eq(high, seen[1], msg="at \{width}")
    }
    // Nothing is missing at the end, and there is no room left.
    let last = page.node(page.editor.layer.text_at(page.editor.doc.count()) - 1)
    let last = driver.scene().abs_rect(last).unwrap()
    let field = driver.scene().abs_rect(page.field.id()).unwrap()
    let left = field.y + field.h - last.y - last.h
    assert_true((left - 17.0).abs() < 0.1, msg="\{left} at \{width}")
    assert_eq(picture().h, (picture().w * 0.75).min(300.0))
    highs.push(seen[1])
  }
  assert_eq(highs[3], highs[0])
  assert_eq(highs[4], highs[1])
  // The details close and open.
  guard page.editor.doc.block(3).unwrap().levels[0] is Fold(id) else {
    fail("no details")
  }
  for want in [false, true] {
    page.editor.turn(id)
    let seen = Array::makei(4, _ => {
      driver.frame_ext(shaper, viewport_w=480.0, viewport_h=640.0) |> ignore
      page.high()
    })
    assert_true(seen[1:].all(high => high == seen[1]))
    assert_eq(seen[1] == highs[1], want)
  }
}

///|
test "the view follows the caret, and only as far as it has to" {
  let text = Array::makei(3000, i => "line \{i}").join("\n\n")
  let page = RichPage(text)
  let editor = page.editor
  let sees = (i : Int32) => {
    let rect = page.driver.scene().abs_rect(page.node(i)).unwrap()
    assert_true(rect.y >= 40.0 && rect.y + rect.h <= 440.0)
  }
  page.click((0, 0))
  page.driver.push_key(
    @signal.KeyInput::key(@engine.vk_down, mods=@engine.mod_meta),
  )
  |> ignore
  page.frame()
  sees(2999)
  page.keys([@engine.sel_insert_newline])
  page.type_text("new")
  sees(3000)
  page.driver.push_key(
    @signal.KeyInput::key(@engine.vk_up, mods=@engine.mod_meta),
  )
  |> ignore
  page.frame()
  sees(0)
  for _ in 0..<40 {
    page.keys([@engine.sel_move_down])
  }
  assert_eq(
    editor.doc.selection(),
    {
      let pos : @richdoc.Pos = {
        text: editor.doc.block(40).unwrap().id,
        offset: 0,
      }
      @richdoc.Selection::Range(pos, pos)
    },
  )
  sees(40)
  // Few rows have nodes.
  assert_true(editor.view.unwrap().rows.cells.length() < 80)
}

///|
test "rows show what an edit did to them" {
  let page = RichPage("1. a\n2. b\n3. c")
  let editor = page.editor
  let scene = page.driver.scene()
  let texts = () => {
    let out = []
    let ids = [scene.root_id()]
    for i = 0; i < ids.length(); i = i + 1 {
      ids.append(scene.children_ids(ids[i]))
    }
    for id in ids {
      if scene.text_of(id) is Some((text, _)) {
        out.push((scene.abs_rect(id).unwrap().y, text))
      }
    }
    out.sort_by_key(item => item.0)
    out.map(item => item.1).filter(text => text.has_suffix("."))
  }
  assert_eq(texts(), ["1.", "2.", "3."])
  page.click((0, 1))
  page.keys([@engine.sel_insert_newline])
  assert_eq(texts(), ["1.", "2.", "3.", "4."])
  page.type_text("x")
  // A peer moves the last one to the front.
  editor.peer((0, 0), peer => {
    peer.run(
      MoveTo(
        editor.doc.block(3).unwrap().id,
        Before(editor.doc.block(0).unwrap().id),
      ),
      at_ms=0UL,
    )
  })
  page.frame()
  assert_eq(editor.draw(), "c⏎a⏎x|⏎b")
  assert_eq(texts(), ["1.", "2.", "3.", "4."])
  let y = (i : Int32) => scene.abs_rect(page.node(i)).unwrap().y
  assert_true(y(0) < y(1) && y(1) < y(2) && y(2) < y(3))
}

///|
test "the caret stays in sight when the editor gets lower" {
  let most : Ref[@signal.Signal[Float]?] = Ref(None)
  let page = RichPage("a", height=70.0, max_height=() => {
    most.val.map_or((300.0 : Float), most => most.get())
  })
  let { driver, field, .. } = page
  most.val = Some(driver.root_scope().signal(300.0))
  let height = to => {
    most.val.unwrap().set(to)
    page.frame()
  }
  let in_sight = () => {
    let r = driver.scene().window_rect(field.id()).unwrap()
    driver.ime_caret_rect() is Some((_, caret)) &&
    caret.y >= r.y &&
    caret.y + caret.h <= r.y + r.h
  }
  page.click((0, 1))
  page.keys(Array::make(9, @engine.sel_insert_newline))
  assert_true(in_sight())
  height(110.0)
  assert_true(in_sight())
  height(300.0)
  height(90.0)
  assert_true(in_sight())
  // Whoever looks at another part goes on with that.
  ignore(driver.push_scroll(200.0, 80.0, 0.0, -1000.0))
  page.frame()
  let top = page.point((0, 0))
  height(120.0)
  height(80.0)
  assert_eq((page.point((0, 0)), in_sight()), (top, false))
}

///|
test "spelling: rich heading accepts a replacement and code stays private" {
  let seen = []
  let page = RichPage("# teh cat\n\n```\nteh\n```", spell={
    check: (_, p, _, k) => {
      seen.push(p)
      k([(0, 3)])
    },
    suggest: (_, _, _, k) => k(["the"]),
    learn: (_, _) => (),
  })
  let driver = page.driver
  for t in [0UL, 300UL, 320UL, 340UL] {
    driver.set_frame_time(t)
    page.frame()
  }
  assert_eq(seen, ["teh cat"])
  let (x, y) = page.point((0, 1))
  driver.push_pointer(x, y, Down, button=Secondary)
  page.frame()
  page.frame()
  driver.push_key(@signal.KeyInput::key(@engine.vk_return)) |> ignore
  page.frame()
  let doc = page.editor.doc
  let id = doc.block(0).unwrap().id
  assert_eq(doc.shown(id).unwrap().text, "the cat")
  assert_true(page.editor.undo())
  assert_eq(doc.shown(id).unwrap().text, "teh cat")
}
