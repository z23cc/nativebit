///|
fn test_focus_box(
  parent : @signal.NodeHandle,
  key : UInt64,
) -> @signal.NodeHandle raise {
  let scene = parent.scene()
  let child = @signal.NodeHandle::box(
    parent.scope(),
    scene,
    key,
    layout=@engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(24.0)),
  )
  assert_true(parent.append(child))
  assert_true(scene.set_control_flags(child.id(), @engine.ctrl_focusable))
  child
}

///|
test "focus-keymap: Tab roves once, Right moves inside the toolbar, and Primary+Shift+S routes" {
  for primary in [@engine.mod_meta, @engine.mod_ctrl] {
    let driver = @signal.SceneDriver::new(@signal.Graph::new())
    defer driver.root_scope().dispose()
    driver.set_primary_mod(primary)
    let root = driver
      .mount_root(1UL, layout=@engine.LayoutStyle::default().with_w(Pt(320.0)))
      .unwrap()
    let scene = driver.scene()
    root.bind_keymap(() => {
      (
        [@engine.chord_char(driver.primary_mod() | @engine.mod_shift, 's')],
        [7U],
      )
    })
    |> ignore
    let toolbar = @signal.NodeHandle::box(root.scope(), scene, 2UL, layout={
      ..@engine.LayoutStyle::default().with_h(Pt(24.0)),
      direction: Row,
    })
    assert_true(root.append(toolbar))
    assert_true(
      scene.set_focus_group(toolbar.id(), @engine.focus_group_roving_h),
    )
    let menu = test_focus_box(toolbar, 3UL)
    let palette = test_focus_box(toolbar, 4UL)
    let jump_top = test_focus_box(root, 5UL)
    assert_true(
      driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
    )
    let tab = @signal.KeyInput::key(@engine.vk_tab)
    assert_eq(driver.push_key(tab), L4)
    assert_eq(scene.focused_id(), menu.id())
    assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_right)), L2_5)
    assert_eq(scene.focused_id(), palette.id())
    assert_eq(driver.push_key(tab), L4)
    assert_eq(scene.focused_id(), jump_top.id())
    let other = if primary == @engine.mod_meta {
      @engine.mod_ctrl
    } else {
      @engine.mod_meta
    }
    assert_eq(
      driver.push_key(
        @signal.KeyInput::chord(other | @engine.mod_shift, 's', key_code=1U),
      ),
      Unhandled,
    )
    assert_eq(driver.take_actions(), [])
    assert_eq(
      driver.push_key(
        @signal.KeyInput::chord(primary | @engine.mod_shift, 's', key_code=1U),
      ),
      L3,
    )
    assert_eq(driver.take_actions(), [Command(7U, 0, 0)])
    assert_eq(scene.focused_id(), jump_top.id())
  }
}

///|
test "cmd-palette-ime: composing blocks menu, Chinese commit filters, Ctrl+N and Return restore focus" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let root = driver
    .mount_root(1UL, layout=@engine.LayoutStyle::default().with_w(Pt(400.0)))
    .unwrap()
  let scope = root.scope()
  defer scope.dispose()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let editor = driver
    .mount_text_field(
      scope,
      root,
      2UL,
      @signal.TextBuffer::new(scope, initial="editor"),
      layout=@engine.LayoutStyle::default().with_w(Pt(120.0)).with_h(Pt(28.0)),
    )
    .unwrap()
  root.bind_keymap(() => {
    (
      [
        @engine.chord_char(@engine.mod_meta, 'k'),
        @engine.chord_char(@engine.mod_meta, 'm'),
      ],
      [7U, 8U],
    )
  })
  |> ignore
  assert_true(driver.frame(shaper) is Staged(_))
  driver.push_pointer(10.0, 10.0, Down)
  driver.push_pointer(10.0, 10.0, Up)
  assert_true(driver.frame(shaper) is Staged(_))
  assert_eq(scene.focused_id(), editor.id())
  let editor_session = driver.ime_session()
  assert_eq(
    driver.push_key(
      @signal.KeyInput::chord(@engine.mod_meta, 'k', key_code=40U),
    ),
    L3,
  )
  assert_eq(driver.take_actions(), [Command(7U, 0, 0)])

  let panel_scope = scope.child()
  let panel = @signal.NodeHandle::box(
    panel_scope,
    scene,
    3UL,
    layout=@engine.LayoutStyle::default().with_h(Pt(72.0)),
  )
  assert_true(root.append(panel))
  panel.bind_focus_scope(() => {
    @engine.scope_trap | @engine.scope_restore | @engine.scope_autofocus
  })
  panel.bind_keymap(
    () => {
      (
        [
          @engine.chord_char(@engine.mod_ctrl, 'n'),
          @engine.chord_key(0U, @engine.vk_return),
        ],
        [9U, 10U],
      )
    },
    action=(0, 1),
  )
  |> ignore
  let buffer = @signal.TextBuffer::new(panel_scope)
  let query = driver
    .mount_text_field(
      panel_scope,
      panel,
      4UL,
      buffer,
      layout=@engine.LayoutStyle::default().with_w(Pt(120.0)).with_h(Pt(28.0)),
    )
    .unwrap()
  let candidate = test_focus_box(panel, 5UL)
  assert_true(driver.frame(shaper) is Staged(_))
  assert_eq(scene.focused_id(), query.id())
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  assert_eq(scene.focused_id(), candidate.id())
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  assert_eq(scene.focused_id(), query.id())
  // Discards from leaving a field during setup precede the measured IME session.
  ignore(driver.take_actions())
  let session = driver.ime_session()
  assert_true(session != editor_session)
  let items = [
    @base.command_item(0U, "列表顶部"),
    @base.command_item(50_000U, "列表中部"),
    @base.command_item(99_999U, "列表底部"),
  ]
  let (palette, _) = @base.command_palette_update(
    @base.CommandPaletteModel::closed(),
    Open,
    items,
  )
  driver.dispatch_log().reset()
  assert_true(
    driver.push_ime_marked("liebiao", session~, sel_start=0, sel_len=7, clauses=[
      { start: 0U, len: 7U, style: @engine.clause_style_selected, },
    ]),
  )
  assert_true(driver.frame(shaper) is Staged(_))
  let (palette, _) = @base.command_palette_update(
    palette,
    Edit(buffer.state()),
    items,
  )
  assert_eq(palette.query.committed_text(), "")
  assert_eq(palette.active, 0)
  assert_eq(buffer.marked(), "liebiao")
  assert_eq(driver.ime_model().unwrap().text, "liebiao")
  assert_eq(
    driver.push_key(
      @signal.KeyInput::chord(@engine.mod_meta, 'm', key_code=46U),
    ),
    L1,
  )
  let move_down = {
    ..@signal.KeyInput::key(45U, mods=@engine.mod_ctrl, chars="n"),
    selector: @engine.sel_move_down,
    ime_session: session,
  }
  assert_eq(driver.push_key(move_down), L1)
  assert_eq(scene.focused_id(), query.id())
  assert_eq(driver.take_actions(), [])
  assert_eq(bench_ime_dispatches(driver), 0)
  assert_eq(buffer.discard_requests(), 0)
  assert_eq(driver.ime_session(), session)

  assert_true(driver.push_ime_commit("列表", session~))
  assert_true(driver.frame(shaper) is Staged(_))
  assert_eq(buffer.text(), "列表")
  assert_false(buffer.is_composing())
  assert_eq(driver.take_actions(), [TextEdited(4UL)])
  let (palette, _) = @base.command_palette_update(
    palette,
    Edit(buffer.state()),
    items,
  )
  assert_eq(
    @base.filter_commands(items, palette.query.committed_text()).map(item => {
      item.id
    }),
    [0U, 50_000U, 99_999U],
  )
  assert_eq(driver.push_key(move_down), L3)
  assert_eq(driver.take_actions(), [Command(9U, 0, 1)])
  let (palette, _) = @base.command_palette_update(
    palette,
    SetActive(palette.active + 1),
    items,
  )
  assert_eq(palette.active, 1)

  let enter = {
    ..@signal.KeyInput::key(@engine.vk_return),
    selector: @engine.sel_insert_newline,
    ime_session: session,
  }
  assert_eq(driver.push_key(enter), L3)
  assert_eq(driver.take_actions(), [Command(10U, 0, 1)])
  let (palette, outcome) = @base.command_palette_update(
    palette,
    Activate(palette.active),
    items,
  )
  assert_true(outcome is Run(50_000U))
  assert_false(palette.open)
  panel_scope.dispose()
  assert_true(driver.frame(shaper) is Staged(_))
  assert_eq(driver.take_actions(), [])
  assert_eq(scene.focused_id(), editor.id())
  assert_true(driver.ime_session() > session)
  assert_false(driver.push_ime_marked("stale", session~))
  assert_eq(driver.ime_model().unwrap().text, "editor")
}
