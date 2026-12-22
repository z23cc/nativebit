///|
test "a bound chord produces one command with the binding's scope and action" {
  let (_, driver) = sig_driver()
  assert_eq(driver.primary_mod(), @engine.mod_meta)
  driver.set_primary_mod(@engine.mod_ctrl)
  assert_eq(driver.primary_mod(), @engine.mod_ctrl)
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let chord = @engine.chord_char(driver.primary_mod(), 'k')
  root.bind_keymap(() => ([chord], [42U]), action=(3, 7)) |> ignore
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  assert_eq(driver.push_key(@signal.KeyInput::chord(@engine.mod_ctrl, 'k')), L3)
  assert_eq(driver.take_actions(), [Command(42U, 3, 7)])
  assert_eq(driver.take_actions(), [])
}

///|
test "a bound focus trap cycles Tab over only its own controls" {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scene = driver.scene()
  let box = key => {
    @signal.NodeHandle::box(
      driver.root_scope(),
      scene,
      key,
      layout=@engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(30.0)),
    )
  }
  let trap = box(2UL)
  let first = box(3UL)
  let second = box(4UL)
  let outside = box(5UL)
  assert_true(root.append(trap))
  assert_true(trap.append(first))
  assert_true(trap.append(second))
  assert_true(root.append(outside))
  for node in [first, second, outside] {
    assert_true(scene.set_control_flags(node.id(), @engine.ctrl_focusable))
  }
  trap.bind_focus_scope(() => @engine.scope_trap | @engine.scope_autofocus)
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  assert_eq(scene.focused_id(), first.id())
  for node in [second, first, second] {
    assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
    assert_eq(scene.focused_id(), node.id())
  }
}

///|
test "production L2.5 roves the toolbar on plain Right and keeps modified arrows out" {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scope = root.scope()
  let scene = driver.scene()
  let toolbar = @signal.NodeHandle::box(scope, scene, 2UL, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(160.0)).with_h(Pt(24.0)),
    direction: Row,
  })
  assert_true(root.append(toolbar))
  assert_true(scene.set_focus_group(toolbar.id(), @engine.focus_group_roving_h))
  let items = Array::makei(2, index => {
    let item = @signal.NodeHandle::box(
      scope,
      scene,
      (3 + index).to_uint64(),
      layout=@engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(24.0)),
    )
    assert_true(toolbar.append(item))
    assert_true(scene.set_control_flags(item.id(), @engine.ctrl_focusable))
    item
  })
  assert_true(
    scene.set_control_flags(
      items[1].id(),
      @engine.ctrl_focusable | @engine.ctrl_roving_choice,
    ),
  )
  assert_true(driver.register_action(items[1], 21))
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  assert_eq(scene.focused_id(), items[0].id())
  assert_eq(
    driver.push_key(
      @signal.KeyInput::key(@engine.vk_right, mods=@engine.mod_shift),
    ),
    Unhandled,
  )
  assert_eq(scene.focused_id(), items[0].id())
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_right)), L2_5)
  assert_eq(scene.focused_id(), items[1].id())
  assert_eq(driver.take_actions(), [Invoke(21, "", items[1].key())])
}

///|
test "production roving leaves a focused text field and its composition alone" {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scope = root.scope()
  let scene = driver.scene()
  assert_true(scene.set_focus_group(root.id(), @engine.focus_group_roving_h))
  let buffer = @signal.TextBuffer::new(scope, initial="abc")
  let field = driver
    .mount_text_field(
      scope,
      root,
      2UL,
      buffer,
      layout=@engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(24.0)),
    )
    .unwrap()
  let next = @signal.NodeHandle::box(
    scope,
    scene,
    3UL,
    layout=@engine.LayoutStyle::default().with_h(Pt(24.0)),
  )
  assert_true(root.append(next))
  assert_true(scene.set_control_flags(next.id(), @engine.ctrl_focusable))
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  assert_eq(scene.focused_id(), field.id())
  let arrow = @signal.KeyInput::key(@engine.vk_right)
  assert_eq(driver.push_key(arrow), Unhandled)
  assert_eq(scene.focused_id(), field.id())
  assert_true(driver.push_ime_marked("中文", session=driver.ime_session()))
  assert_eq(driver.push_key(arrow), L1)
  assert_eq(scene.focused_id(), field.id())
  assert_eq(buffer.marked(), "中文")
  assert_eq(driver.dispatch_log().l2_5(), 0)
}

///|
test "Cocoa Ctrl+N reaches single-line scoped keymap and remains with multiline or IME" {
  for multiline in [false, true] {
    let (_, driver) = sig_driver()
    let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
    let scope = root.scope()
    let scene = driver.scene()
    let palette = @signal.NodeHandle::box(
      scope,
      scene,
      2UL,
      layout=@engine.LayoutStyle::default().with_h(Pt(48.0)),
    )
    assert_true(root.append(palette))
    palette.bind_keymap(
      () => ([@engine.chord_char(@engine.mod_ctrl, 'n')], [17U]),
      action=(0, 7),
    )
    |> ignore
    let buf = @signal.TextBuffer::new(scope, initial="abc", multiline~)
    let field = driver.mount_text_field(scope, palette, 3UL, buf).unwrap()
    assert_true(
      driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
    )
    assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
    assert_eq(scene.focused_id(), field.id())
    assert_eq(
      driver.push_key(@signal.KeyInput::selector(@engine.sel_move_left)),
      L1,
    )
    assert_eq(buf.selection(), (2, 2))
    let ctrl_n = {
      ..@signal.KeyInput::key(45U, mods=@engine.mod_ctrl, chars="n"),
      selector: @engine.sel_move_down,
    }
    assert_eq(driver.push_key(ctrl_n), if multiline { L1 } else { L3 })
    if multiline {
      assert_eq(buf.selection(), (3, 3))
      assert_eq(driver.take_actions(), [])
    } else {
      assert_eq(buf.selection(), (2, 2))
      assert_eq(driver.take_actions(), [Command(17U, 0, 7)])
      assert_eq(
        driver.push_key(@signal.KeyInput::selector(@engine.sel_move_down)),
        L1,
      )
      assert_eq(buf.selection(), (3, 3))
      assert_eq(
        driver.push_key(@signal.KeyInput::selector(@engine.sel_move_up)),
        L1,
      )
      assert_eq(buf.selection(), (0, 0))
      assert_eq(
        driver.push_key(
          @signal.KeyInput::selector(@engine.sel_move_down_and_modify_selection),
        ),
        L1,
      )
      assert_eq(buf.selection(), (0, 3))
      assert_eq(
        driver.push_key(
          @signal.KeyInput::selector(@engine.sel_move_up_and_modify_selection),
        ),
        L1,
      )
      assert_eq(buf.selection(), (0, 0))
      assert_eq(driver.take_actions(), [])
    }
    assert_true(driver.push_ime_marked("中文", session=driver.ime_session()))
    assert_eq(driver.push_key(ctrl_n), L1)
    assert_eq(buf.marked(), "中文")
    assert_eq(driver.take_actions(), [])
  }
}

///|
test "a secret field roves only for a bound vertical key and otherwise moves its masked caret" {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scope = root.scope()
  root.bind_keymap(() => ([@engine.chord_key(0U, @engine.vk_down)], [23U]))
  |> ignore
  let secret = @signal.SecretBuffer::new(scope)
  let field = driver.mount_secret_field(scope, root, 2UL, secret).unwrap()
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  assert_eq(driver.scene().focused_id(), field.id())
  assert_eq(driver.push_key(@signal.KeyInput::text("abc")), L1)
  ignore(driver.take_actions())
  assert_eq(
    driver.push_key(@signal.KeyInput::selector(@engine.sel_move_up)),
    L1,
  )
  assert_eq(secret.caret(), 0)
  let bound = {
    ..@signal.KeyInput::key(@engine.vk_down),
    selector: @engine.sel_move_down,
  }
  assert_eq(driver.push_key(bound), L3)
  assert_eq(driver.take_actions(), [Command(23U, 0, 0)])
  assert_eq(secret.caret(), 0)
  assert_eq(
    driver.push_key(@signal.KeyInput::selector(@engine.sel_move_down)),
    L1,
  )
  assert_eq(secret.caret(), 3)
}
