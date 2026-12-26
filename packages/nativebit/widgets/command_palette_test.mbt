///|
fn palette_items() -> Array[@widgets.CommandItem] {
  [
    @widgets.CommandItem::new(1U, "Open File", shortcut_label="⌘O"),
    @widgets.CommandItem::new(2U, "Save File", shortcut_label="⌘S"),
    @widgets.CommandItem::new(3U, "Close Buffer"),
    @widgets.CommandItem::new(4U, "Toggle Sidebar", subtitle="View"),
  ]
}

///|
test "command palette filters typed text, steps with arrows and runs on Return" {
  let f = layered_fx()
  let model = f.scope.signal(@widgets.CommandPaletteModel::closed())
  let ran : Array[UInt32] = []
  assert_true(
    f.ui.command_palette(
      f.scope,
      50UL,
      model,
      palette_items,
      id => ran.push(id),
      title=() => "Open buffers",
    ),
  )
  f.frame()
  model.set({ ..@widgets.CommandPaletteModel::closed(), open: true, })
  f.frame()
  f.driver.push_key(@signal.KeyInput::text("file")) |> ignore
  f.frame()
  f.step_key(@engine.vk_down)
  f.step_key(@engine.vk_return)
  assert_eq(ran, [2U])
  assert_false(model.peek().open)
}

///|
test "fuzzy scores count code points and fold ASCII in ordered subsequences" {
  assert_eq(@widgets.fuzzy_match_score("", "Save"), Some(0))
  assert_eq(@widgets.fuzzy_match_score("sf", "Save File"), Some(51))
  assert_eq(@widgets.fuzzy_match_score("fs", "Save File"), None)
  assert_eq(@widgets.fuzzy_match_score("📁文", "📁文件"), Some(59))
  assert_eq(@widgets.fuzzy_match_score("文📁", "📁文件"), None)
}

///|
test "command filtering trims spaces and ranks by score, title length and source order" {
  let items = [
    @widgets.CommandItem::new(2U, "Other", subtitle="文件"),
    @widgets.CommandItem::new(7U, "B", subtitle="文件"),
    @widgets.CommandItem::new(1U, "A", subtitle="文件"),
    @widgets.CommandItem::new(3U, "文件"),
    @widgets.CommandItem::new(4U, "Save"),
  ]
  for query in ["", "   "] {
    let all = @widgets.filter_commands(items, query)
    assert_eq(all.map(m => m.id), [2U, 7U, 1U, 3U, 4U])
    assert_true(all.iter().all(m => m.score == 0))
  }
  let ranked = @widgets.filter_commands(items, "  文件 ")
  assert_eq(ranked, @widgets.filter_commands(items, "文件"))
  assert_eq(ranked.map(m => m.index), [3, 1, 2, 0])
  assert_eq(ranked.map(m => m.id), [3U, 7U, 1U, 2U])
  let score = @widgets.fuzzy_match_score("文件", "文件").unwrap()
  assert_eq(ranked.map(m => m.score), [score + 20, score, score, score])
}

///|
test "palette view clamps the cursor, follows it in both directions and resets on query change" {
  let m : @widgets.CommandPaletteModel = {
    open: true,
    query: "f",
    active: 6,
    top: 2,
  }
  assert_eq(m.at("f", 9, 3), { ..m, top: 4, })
  assert_eq(m.at("f", 3, 2), { ..m, active: 2, top: 1, })
  assert_eq({ ..m, active: 1, }.at("f", 9, 3).top, 1)
  assert_eq(m.at("file", 8, 2), { ..m, query: "file", active: 0, top: 0, })
  let empty = m.at("f", 0, 2)
  assert_eq(empty, { ..m, active: -1, top: 0, })
  assert_eq(empty.at("f", 2, 2).active, 0)
}

///|
test "palette events move by result, page and edge and only Open affects a closed palette" {
  let items = palette_items()
  let update = (m, ev) => {
    @widgets.command_palette_update(m, ev, items, "", visible_rows=2)
  }
  let first : @widgets.CommandPaletteModel = {
    open: true,
    query: "",
    active: 0,
    top: 0,
  }
  let last = { ..first, active: 3, top: 2, }
  let closed = { ..last, open: false, }
  let events : Array[@widgets.CommandPaletteEvent] = [
    Close,
    Dismiss(OutsideClick),
    Step(-1),
    Page(-1),
    Edge(false),
    Activate,
    Pick(1U),
  ]
  for ev in events {
    assert_eq(update(closed, ev), (closed, Idle))
  }
  assert_eq(
    @widgets.command_palette_update(closed, Open, items, "stale"),
    (first, Idle),
  )
  assert_eq(update(first, Step(1)), ({ ..first, active: 1, }, Idle))
  assert_eq(update(first, Page(1)), ({ ..first, active: 2, top: 1, }, Idle))
  assert_eq(update(first, Edge(true)), (last, Idle))
  assert_eq(update(last, Step(1)), (last, Idle))
  assert_eq(update(last, Edge(false)), (first, Idle))
  assert_eq(update(last, Close), (closed, Closed))
  assert_eq(update(last, Dismiss(OutsideClick)), (closed, Closed))
}

///|
test "palette activation and picks resolve against the current matches" {
  let m : @widgets.CommandPaletteModel = {
    open: true,
    query: "file",
    active: 1,
    top: 0,
  }
  let items = palette_items()
  assert_eq(
    @widgets.command_palette_update(m, Activate, items, "file"),
    ({ ..m, open: false, }, Run(2U)),
  )
  assert_eq(
    @widgets.command_palette_update(m, Pick(1U), items, "file"),
    ({ ..m, open: false, }, Run(1U)),
  )
  let (changed, outcome) = @widgets.command_palette_update(
    m,
    Pick(1U),
    items,
    "view",
  )
  assert_eq(outcome, Idle)
  assert_true(changed.open)
  assert_eq(
    @widgets.command_palette_update(changed, Activate, items, "view").1,
    Run(4U),
  )
  let (empty, idle) = @widgets.command_palette_update(m, Activate, items, "zzz")
  assert_eq(idle, Idle)
  assert_true(empty.open && empty.active == -1)
}

///|
priv struct PaletteTest {
  f : Fx
  model : @signal.Signal[@widgets.CommandPaletteModel]
  ran : Array[UInt32]
}

///|
fn open_palette(rows~ : Int32 = 4) -> PaletteTest raise {
  let f = layered_fx()
  let model = f.scope.signal(@widgets.CommandPaletteModel::closed())
  let ran = []
  f.ui.button(f.scope, f.root, 10UL, () => "Commands", () => {
    model.set(
      @widgets.command_palette_update(model.peek(), Open, palette_items(), "").0,
    )
  })
  |> ignore
  assert_true(
    f.ui.command_palette(
      f.scope,
      50UL,
      model,
      palette_items,
      id => ran.push(id),
      visible_rows=rows,
    ),
  )
  f.frame()
  f.step_key(@engine.vk_tab)
  assert_true(f.on(10UL))
  f.step_key(@engine.vk_return)
  assert_true(model.peek().open)
  { f, model, ran, }
}

///|
fn Fx::palette_text(self : Fx, part : UInt64) -> String {
  let scene = self.scene()
  scene.text_of(scene.find_unique_by_key(part_key_of(50UL, part))).unwrap().0
}

///|
fn Fx::palette_rows(self : Fx) -> Array[String] raise {
  self.ax().filter(n => n.role == 20U).map(n => n.label)
}

///|
test "palette focuses search and filters its AX options and header only on committed text" {
  let t = open_palette()
  let f = t.f
  let header = 0x50414C5F48454144UL
  assert_true(f.on(part_key_of(50UL, 0x50414C5F494E5055UL)))
  let nodes = f.ax()
  assert_eq(nodes.filter(n => n.role == 23U).map(n => n.label), [
    "Command Palette",
  ])
  assert_eq(nodes.filter(n => n.role == 19U).map(n => n.label), [
    "Command Palette",
  ])
  assert_eq(f.palette_rows(), palette_items().map(it => it.title))
  assert_eq(f.palette_text(header), "Command Palette · 4 results")
  f.driver.push_key(@signal.KeyInput::text("file")) |> ignore
  f.frame()
  assert_eq(f.palette_rows(), ["Open File", "Save File"])
  assert_eq(f.palette_text(header), "Command Palette · 2 results")
  let session = f.driver.ime_session()
  assert_true(f.driver.push_ime_marked("z", session~))
  f.frame()
  assert_eq(f.palette_rows(), ["Open File", "Save File"])
  assert_eq(f.palette_text(header), "Command Palette · 2 results")
  assert_true(f.driver.push_ime_commit("字", session~))
  f.frame()
  assert_eq(f.palette_rows(), [])
  assert_eq(f.palette_text(header), "Command Palette · 0 results")
  assert_eq(f.palette_text(0x50414C5F4E4F4E45UL), "No matching commands")
  f.step_key(@engine.vk_return)
  assert_true(t.model.peek().open)
  assert_eq(t.ran, [])
}

///|
test "palette arrow, control and page keys scroll the active option into view" {
  let t = open_palette(rows=2)
  let f = t.f
  fn check(active : Int32, top : Int32) -> Unit raise {
    assert_eq((t.model.peek().active, t.model.peek().top), (active, top))
    let items = palette_items()
    assert_eq(f.palette_rows(), [items[top].title, items[top + 1].title])
    let options = f.ax().filter(n => n.role == 20U && has(n.flags, ax_active))
    assert_eq(options.map(n => n.label), [items[active].title])
  }
  check(0, 0)
  f.step_key(@engine.vk_down)
  check(1, 0)
  f.driver.push_key(@signal.KeyInput::chord(@engine.mod_ctrl, 'n')) |> ignore
  f.frame()
  check(2, 1)
  f.driver.push_key(@signal.KeyInput::chord(@engine.mod_ctrl, 'p')) |> ignore
  f.frame()
  check(1, 1)
  f.step_key(@engine.vk_page_down)
  check(3, 2)
  f.step_key(@engine.vk_page_up)
  check(1, 1)
  f.step_key(@engine.vk_up)
  check(0, 0)
}

///|
test "clicking a scrolled palette row runs the command shown in that slot" {
  let t = open_palette(rows=2)
  t.f.step_key(@engine.vk_page_down)
  assert_eq(t.f.palette_rows(), ["Save File", "Close Buffer"])
  t.f.click_key(part_key_of(50UL, 0x50414C5F524F5700UL))
  t.f.frame()
  assert_eq(t.ran, [2U])
  assert_false(t.model.peek().open)
}

///|
test "Escape and outside clicks dismiss the palette and restore its opener" {
  let t = open_palette()
  let f = t.f
  f.step_key(@engine.vk_escape)
  assert_false(t.model.peek().open)
  assert_true(f.on(10UL))
  f.step_key(@engine.vk_return)
  assert_true(t.model.peek().open)
  f.driver.push_pointer(2.0, 2.0, Down)
  f.driver.push_pointer(2.0, 2.0, Up)
  f.frame()
  assert_false(t.model.peek().open)
  assert_true(f.on(10UL))
  assert_eq(t.ran, [])
}

///|
test "Backspace to an empty palette query does not revive the previous selection" {
  let t = open_palette(rows=2)
  let f = t.f
  f.step_key(@engine.vk_down)
  f.step_key(@engine.vk_down)
  assert_eq((t.model.peek().active, t.model.peek().top), (2, 1))
  f.driver.push_key(@signal.KeyInput::text("f")) |> ignore
  f.frame()
  let edited = t.model.peek()
  assert_eq((edited.query, edited.active, edited.top), ("f", 0, 0))
  // The host supplies the editing selector along with the physical key.
  f.driver.push_key({
    ..@signal.KeyInput::key(@engine.vk_backspace),
    selector: @engine.sel_delete_backward,
  })
  |> ignore
  f.frame()
  let cleared = t.model.peek()
  assert_eq((cleared.query, cleared.active, cleared.top), ("", 0, 0))
  let active = f.ax().filter(n => n.role == 20U && has(n.flags, ax_active))
  assert_eq(active.map(n => n.label), ["Open File"])
}

///|
test "marked text keeps the scrolled palette selection until commit" {
  let t = open_palette(rows=2)
  let f = t.f
  f.step_key(@engine.vk_page_down)
  let before = t.model.peek()
  assert_eq((before.active, before.top), (2, 1))
  let session = f.driver.ime_session()
  assert_true(f.driver.push_ime_marked("file", session~))
  f.frame()
  assert_eq(t.model.peek(), before)
  let active = f.ax().filter(n => n.role == 20U && has(n.flags, ax_active))
  assert_eq(active.map(n => n.label), ["Close Buffer"])
  assert_true(f.driver.push_ime_commit("file", session~))
  f.frame()
  let committed = t.model.peek()
  assert_eq((committed.query, committed.active, committed.top), ("file", 0, 0))
}

///|
test "PageDown and Down keep the active palette row fully inside a short viewport" {
  let f = layered_fx(h=240.0)
  let items = Array::makei(20, i => {
    @widgets.CommandItem::new(i.reinterpret_as_uint(), "Command \{i}")
  })
  let model = f.scope.signal(@widgets.CommandPaletteModel::closed())
  assert_true(
    f.ui.command_palette(
      f.scope,
      50UL,
      model,
      () => items,
      _ => (),
      visible_rows=8,
    ),
  )
  assert_true(
    f.driver.frame(
      @engine.DeterministicMetricsShaper::new(),
      viewport_w=480.0,
      viewport_h=240.0,
    )
    is Staged(Accepted),
  )
  model.set(@widgets.command_palette_update(model.peek(), Open, items, "").0)
  f.frame()
  let rows = f.palette_rows().length()
  assert_true(rows > 0 && rows < 8)
  fn check_row(expected : Int32) -> Unit raise {
    let m = model.peek()
    assert_eq(m.active, expected)
    let slot = m.active - m.top
    assert_true(slot >= 0 && slot < rows)
    let key = part_key_of(50UL, 0x50414C5F524F5700UL + slot.to_uint64())
    let option = f.ax_by_key(key)
    assert_eq(option.label, items[expected].title)
    assert_true(has(option.flags, ax_active))
    let r = f.key_rect(key)
    assert_true(r.h > 0.0 && r.y >= 0.0 && r.y + r.h <= 240.0)
  }
  check_row(0)
  let mut active = 0
  while active < 19 {
    f.step_key(@engine.vk_page_down)
    active = (active + rows).min(19)
    check_row(active)
    f.step_key(@engine.vk_down)
    active = (active + 1).min(19)
    check_row(active)
  }
}

///|
test "a command can move focus away from the opener after palette dismissal" {
  let f = layered_fx()
  let model = f.scope.signal(@widgets.CommandPaletteModel::closed())
  let opener = f.ui.button(f.scope, f.root, 10UL, () => "Commands", () => {
    model.set(
      @widgets.command_palette_update(model.peek(), Open, palette_items(), "").0,
    )
  })
  let target = f.ui.button(f.scope, f.root, 11UL, () => "Editor", () => ())
  let focused = []
  assert_true(
    f.ui.command_palette(f.scope, 50UL, model, palette_items, id => {
      focused.push((id, f.driver.focus_id(target.id())))
    }),
  )
  f.frame()
  f.step_key(@engine.vk_tab)
  assert_true(f.is_focused(opener))
  f.step_key(@engine.vk_return)
  assert_true(model.peek().open)
  f.step_key(@engine.vk_return)
  f.frame()
  assert_false(model.peek().open)
  assert_eq(focused, [(1U, true)])
  assert_true(f.is_focused(target))
}

///|
test "palette keeps the active command by id on reorder and navigation reuses the search" {
  let f = layered_fx()
  let model = f.scope.signal(@widgets.CommandPaletteModel::closed())
  let all = palette_items()
  let source = f.scope.signal(all)
  let ran : Array[UInt32] = []
  let mut reads = 0
  assert_true(
    f.ui.command_palette(
      f.scope,
      50UL,
      model,
      () => {
        reads = reads + 1
        source.get()
      },
      id => ran.push(id),
      visible_rows=2,
    ),
  )
  f.frame()
  model.set({ ..@widgets.CommandPaletteModel::closed(), open: true, })
  f.frame()
  let opened = reads
  f.step_key(@engine.vk_down)
  source.set([all[0], all[2], all[3], all[1]])
  f.frame()
  assert_eq((model.peek().active, model.peek().top), (3, 2))
  let active = f.ax().filter(n => n.role == 20U && has(n.flags, ax_active))
  assert_eq(active.map(n => n.label), ["Save File"])
  f.step_key(@engine.vk_up)
  f.step_key(@engine.vk_down)
  f.step_key(@engine.vk_return)
  assert_eq(ran, [2U])
  assert_eq(reads, opened + 1)
}
