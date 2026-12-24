///|
test "widget defaults follow language in an open palette with a pending query" {
  let f = layered_fx()
  let model = f.scope.signal(@widgets.CommandPaletteModel::closed())
  let de = f.scope.signal(false)
  let ui = f.ui.with_words((key, english) => {
    if !de.get() {
      return english
    }
    match key {
      CommandTitle => "Befehle"
      SearchPrompt => "Befehl eingeben"
      Results(title, count) => "\{count} Treffer in \{title}"
      _ => english
    }
  })
  let ran = []
  assert_true(
    ui.command_palette(f.scope, 50UL, model, palette_items, id => ran.push(id)),
  )
  f.frame()
  model.set({ ..@widgets.CommandPaletteModel::closed(), open: true, })
  f.frame()
  f.driver.push_key(@signal.KeyInput::text("save")) |> ignore
  let field = part_key_of(50UL, 0x50414C5F494E5055UL)
  assert_eq(f.ax_by_key(field).label, "Type a command")
  de.set(true)
  assert_eq(f.ax_by_key(field).label, "Befehl eingeben")
  assert_true(f.on(field))
  let header = f
    .scene()
    .find_unique_by_key(part_key_of(50UL, 0x50414C5F48454144UL))
  assert_true(f.scene().text_of(header) is Some(("1 Treffer in Befehle", _)))
  f.step_key(@engine.vk_return)
  assert_eq(ran, [2U])
}

///|
test "app labels and the original Ui keep their words while the translated Ui changes" {
  let f = fx()
  let language = f.scope.signal(false)
  let ui = f.ui.with_words((_, en) => {
    if language.get() {
      "«" + en + "»"
    } else {
      en
    }
  })
  let form = @widgets.Form::new(f.scope, f.driver)
  let draft = @signal.TextBuffer::new(f.scope, initial=" ")
  let field = form.field(draft, ui.required())
  let input = ui.text_input(f.scope, f.root, 5UL, draft, error=() => {
    field.error()
  })
  assert_true(field.bind(input))
  let copy = ui.copy_button(f.scope, f.root, 6UL, () => "")
  let custom = ui.copy_button(f.scope, f.root, 7UL, () => "", label="Send")
  let plain = f.ui.copy_button(f.scope, f.root, 8UL, () => "")
  f.frame()
  f.click(input)
  f.click(copy)
  f.frame()
  assert_eq(field.error(), "Required")
  language.set(true)
  f.frame()
  assert_eq(field.error(), "«Required»")
  assert_eq(draft.text(), " ")
  assert_eq(f.ax_of(custom).label, "Send")
  assert_eq(f.ax_of(plain).label, "Copy")
  f.click(custom)
  assert_eq(f.ax_of(copy).label, "«Copy»")
}

///|
test "a language change during a silent refresh rewords the visible status" {
  let f = fx()
  let runs : Array[@signal.Load[Int32, String]] = []
  let value = f.scope.async_value(run => runs.push(run))
  let language = f.scope.signal(false)
  let ui = f.ui.with_words((_, en) => {
    if language.get() {
      "«" + en + "»"
    } else {
      en
    }
  })
  ui.async_view(f.scope, f.root, 2UL, value, (_, _, _) => (), message=e => e)
  |> ignore
  f.frame()
  runs[0].finish(Ok(1))
  let status = async_status(f, 1U)
  value.refetch()
  assert_eq(async_status(f, 2U), status)
  language.set(true)
  assert_eq(async_status(f, 3U).0, "«Loaded»")
  runs[1].finish(Err("offline"))
  assert_eq(async_status(f, 4U).0, "«Load failed: offline»")
  assert_eq(
    f.ax_by_key(@widgets.part_key(2UL, 0x52545259UL)).label,
    "«Retry»",
  )
}

///|
test "search in an open choice uses new words and keeps its filter" {
  let f = layered_fx()
  let de = f.scope.signal(false)
  let ui = f.ui.with_words((_, en) => {
    if de.get() {
      "«" + en + "»"
    } else {
      en
    }
  })
  let model = f.scope.signal(@widgets.SelectModel::closed())
  ui.combo_box(
    f.scope,
    f.root,
    50UL,
    "Fruit",
    () => {
      [
        @widgets.SelectOption::new(1UL, "Apple"),
        @widgets.SelectOption::new(2UL, "Berry"),
      ]
    },
    () => 1UL,
    _ => (),
    model,
  )
  |> ignore
  f.frame()
  f.click_key(50UL)
  f.frame()
  f.driver.push_key(@signal.KeyInput::text("ber")) |> ignore
  let field = part_key_of(50UL, 0x434D425F494E5055UL)
  assert_eq(f.ax_by_key(field).label, "Search")
  de.set(true)
  assert_eq(f.ax_by_key(field).label, "«Search»")
  assert_true(f.on(field))
  assert_eq(f.ax().filter(n => n.role == 20U).map(n => n.label), ["Berry"])
}

///|
test "diff, log and rich block words follow one signal without rereading the patch" {
  let f = fx()
  let localized = f.scope.signal(false)
  let ui = f.ui.with_words((_, en) => {
    if localized.get() {
      "«" + en + "»"
    } else {
      en
    }
  })
  let mut reads = 0
  ui.diff_view(
    f.scope,
    f.root,
    2UL,
    () => {
      reads += 1
      Texts("a", "b")
    },
    viewport_h=120.0,
  )
  |> ignore
  ui.log_view(
    f.scope,
    f.root,
    3UL,
    @terminal.LogBuffer::new(),
    viewport_h=100.0,
  )
  |> ignore
  let blocks = f.scope.memo(() => @widgets.rich_entries(ui~)[0].label)
  f.frame()
  f.frame()
  let before = reads
  assert_eq(blocks.get(), "Text")
  localized.set(true)
  let names = f.ax().map(n => n.label)
  assert_true(names.contains("«Log»"))
  assert_true(names.contains("«After»") || names.contains("«Changes»"))
  assert_eq(blocks.get(), "«Text»")
  assert_eq(reads, before)
}
