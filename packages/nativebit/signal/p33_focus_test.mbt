///|
fn p33_box_style(h : Float, clip~ : Bool = false) -> @engine.LayoutStyle {
  {
    ..@engine.LayoutStyle::default().with_w(Pt(120.0)).with_h(Pt(h)),
    direction: Column,
    overflow: if clip {
      Clip
    } else {
      Visible
    },
    flex_shrink: 0.0,
  }
}

///|
fn p33_frame(driver : @signal.SceneDriver) -> Unit raise {
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new())
    is (Staged(_) | Unchanged),
  )
}

///|
fn p33_key(
  driver : @signal.SceneDriver,
  code : UInt32,
  shift~ : Bool = false,
) -> Unit raise {
  driver.push_key(
    @signal.KeyInput::key(code, mods=if shift { @engine.mod_shift } else { 0U }),
  )
  |> ignore
  p33_frame(driver)
}

///|
test "P33 driver Tab exits visible virtual rows while arrows and focus_id reach overscan" {
  for is_virtual in [false, true] {
    let (_, driver) = sig_driver()
    let scene = driver.scene()
    let root = driver
      .mount_root(1UL, layout=p33_box_style(80.0, clip=true))
      .unwrap()
    let scope = root.scope()
    assert_true(
      root.append(
        @signal.NodeHandle::box(scope, scene, 2UL, layout=p33_box_style(100.0)),
      ),
    )
    let row = (s : @signal.Scope, parent : @signal.NodeHandle, i : Int32) => {
      let control = @signal.NodeHandle::box(
        s,
        scene,
        10UL + i.to_uint64(),
        layout=p33_box_style(20.0),
      )
      parent.append(control) |> ignore
      if i == 0 || i == 1 || i == 7 {
        scene.set_control_flags(control.id(), @engine.ctrl_focusable) |> ignore
      }
      if i == 1 {
        driver.set_hidden(control, true) |> ignore
      }
    }
    let list = if is_virtual {
      let v = @signal.mount_virtual_list(
        scope,
        root,
        3UL,
        row_h=20.0,
        viewport_h=60.0,
        () => 100,
        row,
        overscan=10,
      )
      driver.track_virtual_list(v)
      v.node()
    } else {
      let box = @signal.NodeHandle::box(
        scope,
        scene,
        3UL,
        layout=p33_box_style(60.0, clip=true),
      )
      assert_true(root.append(box))
      for i in 0..<8 {
        row(scope, box, i)
      }
      box
    }
    let after = @signal.NodeHandle::box(
      scope,
      scene,
      4UL,
      layout=p33_box_style(20.0),
    )
    assert_true(root.append(after))
    assert_true(scene.set_control_flags(after.id(), @engine.ctrl_focusable))
    let scroll = driver.watch_scroll(list)
    p33_frame(driver)
    let first = scene.find_unique_by_key(10UL)
    let last = scene.find_unique_by_key(17UL)
    let check = (target : @engine.StableId) => {
      let r = scene.abs_rect(target).unwrap()
      let outer = scene.abs_rect(root.id()).unwrap()
      let inner = scene.abs_rect(list.id()).unwrap()
      scene.focused_id() == target &&
      r.y >= outer.y.max(inner.y) &&
      r.y + r.h <= (outer.y + outer.h).min(inner.y + inner.h)
    }
    assert_true(scene.abs_rect(first).unwrap().y >= 80.0)
    assert_false(driver.focus_id(scene.find_unique_by_key(11UL)))
    assert_true(driver.focus_id(first))
    p33_frame(driver)
    assert_true(check(first))
    p33_key(driver, @engine.vk_tab)
    if is_virtual {
      assert_eq(scene.focused_id(), after.id())
      assert_eq(scroll.offset().1, 0.0)
    } else {
      assert_true(check(last))
      assert_true(scroll.offset().1 > 0.0)
    }
    p33_key(driver, @engine.vk_tab, shift=true)
    assert_true(check(first))
    assert_true(scene.set_focus_group(list.id(), @engine.focus_group_roving_v))
    p33_frame(driver)
    p33_key(driver, @engine.vk_down)
    assert_true(check(last))
    p33_key(driver, @engine.vk_up)
    assert_true(check(first))
    assert_true(driver.focus_id(last))
    p33_frame(driver)
    assert_true(check(last))
  }
}

///|
priv enum P33Loss {
  Dispose
  Disable
  Hide
}

///|
test "P33 driver resumes on either side of a disposed, disabled or hidden subtree" {
  for loss in ([Dispose, Disable, Hide] : Array[P33Loss]) {
    for shift in [false, true] {
      let (_, driver) = sig_driver()
      let root = driver.mount_root(1UL, layout=p33_box_style(120.0)).unwrap()
      let scene = driver.scene()
      let owner = root.scope().child()
      let branch = @signal.NodeHandle::box(
        owner,
        scene,
        2UL,
        layout=p33_box_style(20.0),
      )
      let controls = Array::makei(5, i => {
        let scope = if i == 2 { owner } else { root.scope() }
        let item = @signal.NodeHandle::box(
          scope,
          scene,
          10UL + i.to_uint64(),
          layout=p33_box_style(20.0),
        )
        if i == 2 {
          root.append(branch) |> ignore
          branch.append(item) |> ignore
        } else {
          root.append(item) |> ignore
        }
        scene.set_control_flags(item.id(), @engine.ctrl_focusable) |> ignore
        item
      })
      p33_frame(driver)
      assert_true(driver.focus_id(controls[2].id()))
      match loss {
        Dispose => owner.dispose()
        Disable =>
          assert_true(
            scene.set_control_flags(branch.id(), @engine.ctrl_disabled),
          )
        Hide => assert_true(driver.set_hidden(branch, true))
      }
      p33_frame(driver)
      if loss is Hide {
        assert_eq(scene.focused_id(), controls[2].id())
      } else {
        assert_false(scene.focused_id().is_present())
      }
      p33_key(driver, @engine.vk_tab, shift~)
      assert_eq(scene.focused_id(), controls[if shift { 1 } else { 3 }].id())
    }
  }
}

///|
test "P33 driver settles pending layout focus and honors an explicit handoff after loss" {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=p33_box_style(100.0)).unwrap()
  let scene = driver.scene()
  let controls = Array::makei(4, i => {
    let item = @signal.NodeHandle::box(
      root.scope(),
      scene,
      10UL + i.to_uint64(),
      layout=p33_box_style(20.0),
    )
    root.append(item) |> ignore
    scene.set_control_flags(item.id(), @engine.ctrl_focusable) |> ignore
    item
  })
  assert_true(driver.focus_id(controls[1].id()))
  p33_frame(driver)
  assert_eq(scene.focused_id(), controls[1].id())
  assert_true(driver.set_hidden(controls[1], true))
  p33_frame(driver)
  assert_true(driver.focus_id(controls[2].id()))
  p33_key(driver, @engine.vk_tab)
  assert_eq(scene.focused_id(), controls[3].id())
  assert_true(scene.set_layout(controls[0].id(), p33_box_style(0.0)))
  p33_frame(driver)
  assert_false(driver.focus_id(controls[0].id()))
  p33_key(driver, @engine.vk_tab)
  assert_eq(scene.focused_id(), controls[2].id())
}

///|
test "P33 watched virtual geometry reflects clamped aligned row requests" {
  let (driver, list, _) = virtual_list_fixture()
  let scroll = driver.watch_scroll(list.node(), reduced_motion=() => true)
  p33_frame(driver)
  assert_eq(scroll.viewport().1, 400.0)
  assert_eq(scroll.content().1, 2000000.0)
  assert_true(scroll.at_edge().1)
  scroll.fixed_row(list, 1000, align=Center, smooth=true)
  p33_frame(driver)
  assert_eq(scroll.offset().1, 19810.0)
  assert_true(list.row_id(1000) is Some(_))
  scroll.fixed_row(list, 99999, align=Start)
  p33_frame(driver)
  assert_eq(scroll.offset().1, 1999600.0)
  assert_true(scroll.at_edge().3)
}
