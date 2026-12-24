///|
test "reader link menu uses the app for open and copies the address by keyboard or pointer" {
  let calls = []
  let r = reader(
    Markdown("[Read **this**](/doc)"),
    false,
    options=@widgets.TextViewOptions::new(link_menu=true),
    on_link=l => calls.push(l.url),
  )
  let writes = r.f.capture_copies()
  let p = r.point("Read this", 6)
  r.f.driver.push_pointer(p.0, p.1, Down, button=Secondary)
  r.f.driver.push_pointer(p.0, p.1, Up, button=Secondary)
  r.frame()
  assert_eq(r.f.menu_rows().map(a => a.label), [
    "Open link", "Copy link address",
  ])
  r.f.press(@engine.vk_end) |> ignore
  r.f.press(@engine.vk_return) |> ignore
  r.frame()
  assert_eq(writes, ["/doc"])
  assert_true(calls.is_empty())
  let link = r.ax().iter().find_first(a => a.role == 25U).unwrap()
  assert_true(r.f.driver.push_ax_action_packed(2, link.packed))
  r.f.press(@engine.vk_f10, mods=@engine.mod_shift) |> ignore
  r.frame()
  r.f.press(@engine.vk_return) |> ignore
  assert_eq(calls, ["/doc"])
}

///|
test "an inserted task changes the index for the existing mark and linked images take precedence" {
  let tasks = []
  let photos = []
  let links = []
  let source = "- [ ] publish\n\n![sun](pic)\n\n[![moon](pic)](/moon)"
  let r = reader(
    Markdown(source),
    false,
    options=@widgets.TextViewOptions::new(
      on_task=(i, on) => tasks.push((i, on)),
      on_image=i => photos.push(i.alt),
    ),
    on_link=l => links.push(l.url),
    image=_ => Some(Data("pic", widget_png)),
  )
  r.source.set(Markdown("- [x] prepare\n" + source))
  r.frame()
  for name in ["publish", "sun", "moon"] {
    let row = r
      .ax()
      .iter()
      .find_first(a => {
        a.label == name && (a.role == 11U || a.role == 2U || a.role == 25U)
      })
      .unwrap()
    assert_true(r.f.driver.push_ax_action_packed(1, row.packed), msg=name)
    r.frame()
  }
  assert_eq(tasks, [(1, true)])
  assert_eq(photos, ["sun"])
  assert_eq(links, ["/moon"])
}

///|
test "code and table actions read current content after the same rows are reused" {
  let code = []
  let table = []
  let source = (s : String) => {
    @widgets.TextSource::Markdown(
      "A|B\n-|-\n" + s + "|y\n\n```mbt\n" + s + "\n```",
    )
  }
  let r = reader(
    source("old"),
    false,
    options=@widgets.TextViewOptions::new(
      wrap_code=true,
      show_language=false,
      code_actions=(sc, _, read) => sc.effect(() => code.push(read().code)),
      table_actions=(sc, _, read) => {
        sc.effect(() => table.push(@markdown.plain_text(read().rows[0][0])))
      },
    ),
  )
  assert_eq(code.last(), Some("old"))
  assert_eq(table.last(), Some("old"))
  r.source.set(source("new"))
  r.frame()
  assert_eq(code.last(), Some("new"))
  assert_eq(table.last(), Some("new"))
}
