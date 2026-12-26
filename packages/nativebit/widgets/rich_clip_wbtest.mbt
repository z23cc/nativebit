///|
/// The document as Markdown.
fn RichEditor::markdown(self : RichEditor) -> String {
  @richdoc.write_markdown(self.doc.document().to_slice()).trim_end().to_owned()
}

///|
/// An editor with a clipboard that Shift can leave the formatting out of, as on the desktop.
fn RichEditor::connect(self : RichEditor, clip : Ref[@signal.Clip]) -> Unit {
  self.driver.set_clipboard_reader(Some(() => clip.val.text), rich=() => {
    clip.val
  })
}

///|
fn RichEditor::chord(
  self : RichEditor,
  c : Char,
  shift~ : Bool = false,
) -> Unit {
  let mods = self.driver.primary_mod() |
    (if shift { @engine.mod_shift } else { 0U })
  self.driver.push_host_key(Window, 0U, mods, chars=c.to_string(), batch=1UL)
  self.driver.push_host_key(Window, 0U, 0U)
}

///|
test "copying the selected picture asks for PNG once and preserves text fallback" {
  let png = b"\x89PNG\r\n\x1a\npayload"
  for with_bytes in [false, true] {
    let editor = rich("![a](https://a.b/i.png)")
    let results : Array[@signal.CopyResult] = []
    let writes = []
    editor.driver.set_data_writer(
      Some((bytes, paths, text, done) => {
        writes.push((bytes, paths, text))
        done(Done)
      }),
    )
    editor.on_copy_picture(
      p => if with_bytes && p.alt == "a" { Some(png) } else { None },
      r => results.push(r),
    )
    ignore(editor.run(SelectAll))
    editor.chord('c')
    if with_bytes {
      assert_eq(writes, [(png, "", "")])
      assert_eq(results, [Done])
      assert_true(editor.driver.take_clipboard_writes().is_empty())
    } else {
      assert_true(writes.is_empty())
      assert_eq(editor.driver.take_clipboard_writes().length(), 1)
    }
  }
}

///|
test "copy data validates before writing, reports the host result and keeps optional text" {
  let d = @signal.SceneDriver::new(@signal.Graph::new())
  let got : Array[@signal.CopyResult] = []
  let done = r => got.push(r)
  let files : @signal.ClipData = Files(["/é", "/b"])
  d.copy_data(files, done)
  let writes = []
  d.set_data_writer(
    Some((png, paths, text, finish) => {
      writes.push((png, paths, text))
      finish(Denied)
    }),
  )
  let invalid : Array[@signal.ClipData] = [
    Png(b"bad"),
    Files([]),
    Files([""]),
    Files(["/x\u{0}y"]),
  ]
  for bad in invalid {
    d.copy_data(bad, done)
  }
  d.copy_data(files, text="a\u{0}b", done)
  d.copy_data(WebFiles([]), done)
  d.copy_data(files, text="names", done)
  assert_eq(writes, [(b"", "/é\u{0}/b", "names")])
  assert_eq(got, [
    Unsupported,
    Invalid,
    Invalid,
    Invalid,
    Invalid,
    Invalid,
    Unsupported,
    Denied,
  ])
}

///|
test "one attachment callback on either field, only when paste is wanted" {
  let page = RichPage("rich")
  let { driver, editor, field, around, .. } = page
  let sc = around.scope()
  let draft = @signal.TextBuffer::new(sc, initial="draft", multiline=true)
  let plain = Ui::new(driver, sc).text_input(sc, around, 40UL, draft)
  let secret = driver
    .mount_secret_field(sc, around, 41UL, @signal.SecretBuffer::new(sc))
    .unwrap()
  page.frame()
  assert_true(driver.focus_id(field.id()))
  let png = b"\x89PNG\r\n\x1a\n\xff"
  let paths = ["/a", "/b"]
  let mut reads = 0
  let got : Array[@signal.ClipData] = []
  driver.set_clipboard_reader(Some(() => ""), data=() => {
    reads += 1
    if reads == 1 {
      Some(Png(png))
    } else {
      Some(Files(paths))
    }
  })
  editor.chord('v')
  assert_eq(reads, 0)
  for node in [field, plain, secret] {
    driver.on_paste_data(node, data => got.push(data))
  }
  editor.chord('v', shift=true)
  assert_eq(reads, 0)
  driver.push_host_key(Window, 0U, driver.primary_mod(), chars="v", interps=[
    Selector(0U),
    Selector(0U),
  ])
  assert_eq(got, [Png(png)])
  assert_eq(editor.markdown(), "rich")
  page.locked.set(true)
  page.frame()
  editor.chord('v')
  let old = driver.ime_session()
  assert_true(driver.focus_id(plain.id()))
  driver.push_png(old, png)
  driver.push_png(driver.ime_session(), b"bad")
  editor.chord('v')
  assert_eq(draft.text(), "draft")
  assert_true(driver.push_ime_marked("a", session=driver.ime_session()))
  assert_false(driver.takes_clip_data())
  assert_true(driver.focus_id(secret.id()))
  editor.chord('v')
  assert_eq(reads, 2)
  assert_eq(got, [Png(png), Files(paths)])
}

///|
test "a copy is one write of text and HTML, and comes back as it was" {
  let markdown =
    #|# **a** [b](https://a.b)
    #|
    #|1. c
    #|   - [x] d
    #|   - [ ] ~~e~~
    #|
    #|> f `g`
    #|
    #|```rust
    #|fn h() {}
    #|```
    #|
    #|---
    #|
    #|![i](https://a.b/i.png)
  let from = rich(markdown)
  ignore(from.run(SelectAll))
  from.chord('c')
  let writes = from.driver.take_clipboard_writes()
  guard writes is [clip] else { fail("\{writes.length()} writes") }
  assert_eq(clip.text, "a b\n1. c\n  [x] d\n  [ ] e\n> f g\nfn h() {}\n---\ni")
  let to = rich("")
  to.connect(Ref(clip))
  to.chord('v')
  assert_eq(to.markdown(), from.markdown())
  assert_eq(
    @richdoc.write_html(to.doc.document().to_slice()),
    @richdoc.write_html(from.doc.document().to_slice()),
  )
  // A cut and a paste of one batch of keys do without the clipboard.
  let editor = rich("a **b** c")
  editor.connect(Ref(@signal.Clip::text("old")))
  editor.pick((0, 2), (0, 4))
  editor.chord('x')
  assert_eq(editor.markdown(), "a c")
  editor.chord('v')
  assert_eq(editor.markdown(), "a **b** c")
}

///|
test "all of a document comes back after a cut, with one block as well" {
  for
    case in [
      ("# a *b*", "a b"),
      ("- [x] a", "a"),
      ("- a", "a"),
      ("> a", "a"),
      ("```rust\na\nb\n```", "a\nb"),
      ("`a`", "a"),
      ("![i](https://a.b/i.png)", "i"),
      ("> a\n>\n> - b", "> a\n> - b"),
      ("```rust\na\n```\n\n**b**", "a\nb"),
      ("---\n\n```\na\n```", "---\na"),
      ("- - [x] a\n\n      b\n  - [ ] c", "- [x] a\n    b\n  [ ] c"),
    ] {
    let (markdown, text) = case
    let from = rich(markdown)
    from.connect(Ref(@signal.Clip::text("old")))
    ignore(from.run(SelectAll))
    let was = from.markdown()
    from.chord('c')
    guard from.driver.take_clipboard_writes() is [clip] else { fail(markdown) }
    assert_eq((markdown, clip.text), (markdown, text))
    from.chord('x')
    from.chord('v')
    assert_eq(from.markdown(), was)
    let to = rich("")
    to.connect(Ref(clip))
    to.chord('v')
    assert_eq(to.markdown(), was)
  }
}

///|
test "what of a clip is pasted" {
  let clip = Ref(@signal.Clip::text(""))
  let editor = rich("x")
  editor.connect(clip)
  let pasted = (text : String, html : String, shift : Bool) => {
    ignore(editor.undo())
    clip.val = { text, html, }
    editor.chord('v', shift~)
    editor.markdown()
  }
  let html = "<b>a</b> b"
  assert_eq(pasted("a b", html, false), "**a** bx")
  assert_eq(pasted("a b", html, true), "a bx")
  assert_eq(pasted("a b", "", false), "a bx")
  assert_eq(pasted("", html, false), "**a** bx")
  // Without a use in the HTML it is the text.
  for html in ["<!--", "<script>a</script>", "<p style='display:none'>a"] {
    assert_eq((html, pasted("a b", html, false)), (html, "a bx"))
  }
  // Nor is there one in too much of it, and in too much text neither.
  let large = "<p>a</p>".repeat(20001)
  assert_eq(pasted("a b", large, false), "a bx")
  assert_eq(editor.rejected(), 0)
  assert_eq(pasted("a\n".repeat(20001), large, false), "x")
  assert_eq(editor.rejected(), 1)
  let page = "<a href='javascript:alert(1)' onclick='x'>a</a><script>b</script>"
  assert_eq(pasted("a", page, false), "ax")
  // An app says which of its own blocks a page may bring in.
  let own = "<span data-mention=\"user\" data-id=\"1\" data-label=\"@ann\">ann</span>"
  assert_eq(pasted("ann", own, false), "@annx")
  let editor = RichEditor::new(
    editor.driver,
    editor.driver.root_scope(),
    editor.doc.document(),
    allow=claim => claim is Mention({ kind: "user", .. }),
  )
  editor.paste({ text: "ann", html: own, }, false)
  assert_true(
    editor.doc.block(0).unwrap().body.inlines().unwrap().runs()[0].atom
    is Some(Mention(_)),
  )
}

///|
test "code takes text alone, and a field of plain text knows no HTML" {
  let clip : Ref[@signal.Clip] = Ref({
    text: "a\n  b",
    html: "<p>a</p><p>b</p>",
  })
  let editor = rich("```\nx\n```")
  editor.connect(clip)
  editor.chord('v')
  assert_eq(editor.markdown(), "```\na\n  bx\n```")
  clip.val = { text: "https://a.b", html: "", }
  let editor = rich("`xy`")
  editor.connect(clip)
  editor.pick((0, 1), (0, 1))
  editor.chord('v')
  assert_true(!editor.markdown().contains("]("))
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let root = driver.mount_root(1UL).unwrap()
  let buffer = @signal.TextBuffer::new(root.scope())
  let field = Ui::new(driver, root.scope()).text_input(
    root.scope(),
    root,
    40UL,
    buffer,
  )
  driver.set_clipboard_reader(Some(() => "a"), rich=() => {
    abort("HTML was read for a field of plain text")
  })
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(Accepted),
  )
  assert_true(driver.focus_id(field.id()))
  driver.push_host_key(Window, 0U, driver.primary_mod(), chars="v")
  assert_eq(buffer.text(), "a")
  assert_true(!driver.push_paste("", html="<b>b</b>"))
  assert_eq(buffer.text(), "a")
}

///|
test "the field that takes a paste decides what is read for it" {
  let page = RichPage("rich")
  let { driver, editor, .. } = page
  let sc = driver.root_scope()
  let buffer = @signal.TextBuffer::new(sc)
  let plain = Ui::new(driver, sc).text_input(sc, page.around, 40UL, buffer)
  page.frame()
  let reads : Array[String] = []
  let took = () => {
    let all = reads.copy()
    reads.clear()
    all
  }
  driver.set_clipboard_reader(
    Some(() => {
      reads.push("text")
      "old"
    }),
    rich=() => {
      reads.push("rich")
      { text: "old", html: "<b>old</b>", }
    },
  )
  let batch = Ref(0UL)
  let chord = (c : String, shift : Bool) => {
    batch.val += 1UL
    let mods = driver.primary_mod() |
      (if shift { @engine.mod_shift } else { 0U })
    driver.push_host_key(Window, 0U, mods, chars=c, batch=batch.val)
  }
  // Nobody has the focus.
  chord("v", false)
  chord("v", true)
  assert_eq(took(), [])
  let select_plain = () => {
    assert_true(driver.focus_id(plain.id()))
    ignore(buffer.set_text("cut me"))
    chord("a", false)
  }
  fn during_submit(send : () -> Unit) -> Unit raise {
    driver.scene().mark_dirty(@engine.dirty_paint)
    let before = (buffer.text(), editor.markdown())
    let mut queued = false
    assert_true(
      driver.frame_ext(page.shaper, submit=_ => {
        send()
        queued = driver.pending_input() > 0 &&
          reads.is_empty() &&
          (buffer.text(), editor.markdown()) == before
        Retry
      })
      is Staged(Retry),
    )
    assert_true(queued)
    assert_eq(driver.pending_input(), 0)
  }
  let writes = () => driver.take_clipboard_writes().map(clip => clip.text)
  // A field of plain text has no paste without formatting, so the cut stays the newest.
  select_plain()
  during_submit(() => {
    chord("x", false)
    chord("v", true)
  })
  assert_eq((took(), writes(), buffer.text()), ([], ["cut me"], ""))
  page.frame()
  // Its own paste reads the text alone.
  chord("v", false)
  assert_eq((took(), buffer.text()), (["text"], "old"))
  // The focus is on its way to the editor when the keys come. What it takes is the cut.
  select_plain()
  let (x, y) = page.point((0, 0))
  during_submit(() => {
    chord("x", false)
    driver.push_pointer(x, y, Down, now_ns=page.now_ns)
    driver.push_pointer(x, y, Up, now_ns=page.now_ns)
    chord("v", true)
  })
  assert_eq((took(), editor.markdown()), ([], "cut merich"))
  assert_eq(writes(), ["cut me"])
  // A cut in the editor itself is as new for it.
  page.frame()
  assert_eq(editor.markdown(), "cut merich")
  editor.pick((0, 0), (0, 6))
  during_submit(() => {
    chord("x", false)
    chord("v", true)
  })
  assert_eq((took(), writes()), ([], ["cut me"]))
  assert_eq(editor.markdown(), "cut merich")
  page.frame()
  // The focus is on its way out of the editor, to a field that has no such paste.
  ignore(buffer.set_text("cut too"))
  let at = driver.scene().abs_rect(plain.id()).unwrap()
  during_submit(() => {
    for phase in ([Down, Up] : Array[@engine.PointerPhase]) {
      driver.push_pointer(at.x + 5.0, at.y + 5.0, phase, now_ns=page.now_ns)
    }
    chord("a", false)
    chord("x", false)
    chord("v", true)
  })
  assert_eq((took(), writes(), buffer.text()), ([], ["cut too"], ""))
  page.frame()
  page.click((0, 6))
  // What the editor takes it reads as one, and without formatting the text alone.
  chord("v", false)
  assert_eq((took(), editor.markdown()), (["rich"], "cut me**old**rich"))
  chord("v", true)
  assert_eq(took(), ["text"])
}

///|
test "a pasted address is a link, of the selected words if there are any" {
  let clip = Ref(@signal.Clip::text("https://a.b/c\n"))
  let pasted = (
    markdown : String,
    selection : ((Int32, Int32), (Int32, Int32)),
    shift : Bool,
  ) => {
    let editor = rich(markdown)
    editor.connect(clip)
    editor.pick(selection.0, selection.1)
    editor.chord('v', shift~)
    editor.markdown()
  }
  let link = "[https\\://a.b/c](https://a.b/c)"
  assert_eq(pasted("x y", ((0, 0), (0, 1)), false), "[x](https://a.b/c) y")
  assert_eq(pasted("x y", ((0, 3), (0, 3)), false), "x y\{link}")
  assert_eq(pasted("x y", ((0, 2), (0, 3)), true), "x https\\://a.b/c")
  // Over an address, or more than one block, it takes the place of what is there.
  assert_eq(pasted("www\\.c.d", ((0, 0), (0, 7)), false), link)
  assert_eq(pasted("x\n\ny", ((0, 0), (1, 1)), false), link)
  // The same address on its own words changes nothing.
  assert_eq(
    pasted("[x](https://a.b/c) y", ((0, 0), (0, 1)), false),
    "[x](https://a.b/c) y",
  )
  // HTML that says nothing but the address is the same gesture, as a browser writes it as well.
  for
    html in [
      "https://a.b/c", "<p>https://a.b/c</p>", "<meta charset='utf-8'><a href=\"https://a.b/c/\" style=\"color: rgb(9, 105, 218); text-decoration: underline;\">https://a.b/c</a>",
    ] {
    clip.val = { text: "https://a.b/c", html, }
    assert_eq(
      (html, pasted("x y", ((0, 0), (0, 1)), false)),
      (html, "[x](https://a.b/c) y"),
    )
  }
  // HTML that says more stays what it is.
  for
    case in [
      ("https://a.b/c", "<a href='https://e.f'>x</a>", "[x](https://e.f)"),
      (
        "www.a.b", "<a href='https://a.b/detail'>www.a.b</a>", "[www\\.a.b](https://a.b/detail)",
      ),
      ("https://a.b", "<code>https://a.b</code>", "`https://a.b`"),
      (
        "https://a.b", "<a href='https://a.b'><b>https://a.b</b></a>", "[**https\\://a.b**](https://a.b)",
      ),
      ("https://a.b", "<h1>https://a.b</h1>", "# https\\://a.b"),
    ] {
    let (text, html, markdown) = case
    clip.val = { text, html, }
    assert_eq(pasted("", ((0, 0), (0, 0)), false), markdown)
  }
  clip.val = @signal.Clip::text("javascript:alert(1)")
  assert_true(!pasted("x y", ((0, 0), (0, 1)), false).contains("]("))
}

///|
test "a link opens only when the user means it, and only the app opens it" {
  let opened : Array[String] = []
  let took = () => {
    let urls = opened.copy()
    opened.clear()
    urls
  }
  let page = RichPage("ab [link](https://a.b) c\n\n[x](/y)", on_link=link => {
    opened.push(link.url)
  })
  let primary = page.driver.primary_mod()
  page.click((0, 5))
  assert_eq(took(), [])
  assert_eq(page.editor.draw(), "ab li|nk c⏎x")
  page.click((0, 5), mods=primary)
  assert_eq(took(), ["https://a.b"])
  page.click((0, 1), mods=primary)
  page.click((0, 5), mods=primary | @engine.mod_shift)
  assert_eq(took(), [])
  // A double click opens once, and a drag not at all.
  page.click((0, 5), count=2, mods=primary)
  assert_eq(took(), ["https://a.b"])
  page.now_ns += 10000000000UL
  page.pointer((0, 4), Down, mods=primary)
  page.pointer((0, 6), Move, mods=primary)
  page.pointer((0, 6), Up, mods=primary)
  assert_eq(took(), [])
  // The end of the line is nearest to the link, but the pointer is not on it.
  let (x, y) = page.point((1, 1))
  page.now_ns += 10000000000UL
  for phase in ([Down, Up] : Array[@engine.PointerPhase]) {
    page.driver.push_pointer(
      x + 50.0,
      y,
      phase,
      mods=primary,
      now_ns=page.now_ns,
    )
  }
  assert_eq(took(), [])
  // The key works at the caret, and is the platform's away from a link.
  let enter = () => {
    page.host_key(@engine.vk_return, @engine.mod_alt, chars="\r")
  }
  page.editor.pick((1, 0), (1, 0))
  enter()
  assert_eq(took(), ["/y"])
  page.editor.pick((0, 1), (0, 1))
  enter()
  assert_eq(took(), [])
  // To read, a click is enough, and the hand says so.
  page.locked.set(true)
  page.frame()
  page.click((0, 5))
  assert_eq(took(), ["https://a.b"])
  let cursor = (at : (Int32, Int32)) => {
    page.pointer(at, Move)
    page.driver.cursor()
  }
  assert_eq(cursor((0, 5)), Some(PointingHand))
  assert_eq(cursor((0, 1)), Some(IBeam))
  page.locked.set(false)
  page.frame()
  assert_eq(cursor((0, 5)), Some(IBeam))
  let page = RichPage("x [🚀](/a) z", on_link=link => opened.push(link.url))
  page.click((0, 2), mods=primary)
  assert_eq(took(), ["/a"])
}
