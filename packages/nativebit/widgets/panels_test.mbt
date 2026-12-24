///|
test "grips track both axes, AX set, release outside and double click reset" {
  for vertical in [false, true] {
    let f = fx(w=400, h=400)
    let p = f.scope.signal([
      @widgets.Panel::new(size=100, min=50),
      @widgets.Panel::new(min=50),
    ])
    let mut commits = 0
    f.ui.panels(
      f.scope,
      f.root,
      2UL,
      () => p.get(),
      a => p.set(a),
      (_, _, _) => (),
      on_commit=_ => commits += 1,
      vertical~,
    )
    |> ignore
    f.settle_layout()
    let k = @widgets.part_key(@widgets.part_key(2UL, 0x47524950UL), 0UL)
    assert_eq(f.ax_by_key(k).value, "100 pt")
    f.step_key(@engine.vk_tab)
    f.step_key(if vertical { @engine.vk_down } else { @engine.vk_right })
    assert_eq(f.ax_by_key(k).value, "108 pt")
    assert_true(
      f.driver.push_ax_action_packed(8, f.ax_by_key(k).packed, position=0.5),
    )
    f.frame()
    assert_eq(f.ax_by_key(k).value, "197 pt")
    let point = (v : Float, phase : @engine.PointerPhase, ns : UInt64) => {
      f.driver.push_pointer(
        if vertical {
          10
        } else {
          v
        },
        if vertical {
          v
        } else {
          10
        },
        phase,
        now_ns=ns,
      )
    }
    point(200, Down, 1UL)
    assert_true(f.driver.dragging())
    point(230, Move, 2UL)
    f.frame()
    assert_eq(f.ax_by_key(k).value, "227 pt")
    point(600, Up, 3UL)
    f.frame()
    assert_eq(f.ax_by_key(k).value, "344 pt")
    assert_eq(commits, 3)
    for t in [800000000UL, 900000000UL] {
      point(347, Down, t)
      point(347, Up, t + 1UL)
      f.frame()
    }
    assert_eq(f.ax_by_key(k).value, "100 pt")
  }
}

///|
test "a hidden neighbor cancels a drag and a box resize sends no value" {
  let f = fx()
  let hidden = f.scope.signal(false)
  let enabled = f.scope.signal(true)
  let width = f.scope.signal((380 : Float))
  let host = f.ui.surface(f.scope, f.root)
  host.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pt(width.get())).with_h(Pt(120)),
    direction: Column,
  })
  let mut calls = 0
  f.ui.panels(
    f.scope,
    host,
    2UL,
    () => {
      [
        @widgets.Panel::new(size=180),
        @widgets.Panel::new(size=100, hidden=hidden.get()),
        @widgets.Panel::new(),
      ]
    },
    _ => calls += 1,
    (_, _, _) => (),
    enabled=() => enabled.get(),
  )
  |> ignore
  let k = @widgets.part_key(@widgets.part_key(2UL, 0x47524950UL), 0UL)
  f.settle_layout()
  width.set(200)
  f.frame()
  assert_true(f.key_rect(k).x < 180)
  width.set(380)
  f.frame()
  assert_eq(f.key_rect(k).x, 180)
  f.driver.push_pointer(183, 10, Down)
  hidden.set(true)
  f.frame()
  f.driver.push_pointer(200, 10, Up)
  assert_eq(calls, 0)
  enabled.set(false)
  f.frame()
  assert_false(has(f.ax_by_key(k).flags, ax_enabled))
}

///|
test "vertical groups reserve a separator and fold excess items" {
  let f = layered_fx(h=130)
  let items = Array::makei(6, i => {
    @widgets.ToolbarItem::new(11UL + i.to_uint64(), "Tool " + i.to_string(), () => {
      ()
    })
  })
  f.ui.toolbar(
    f.scope,
    f.root,
    10UL,
    "Edit",
    [[items[0]], items[1:].to_owned()],
    vertical=true,
  )
  |> ignore
  f.settle_layout()
  f.step_key(@engine.vk_tab)
  assert_true(f.on(11UL))
  f.step_key(@engine.vk_down)
  assert_true(f.on(12UL))
  assert_true(f.ax().any(r => r.role == 30U))
  f.step_key(@engine.vk_end)
  assert_true(f.on(@widgets.part_key(10UL, 0x54424D42UL)))
  f.step_key(@engine.vk_return)
  assert_true(f.menu_rows().length() > 0)
}

///|
test "sheet grip snaps by key, AX and fast drag, including a single stop" {
  for one in [true, false] {
    let f = layered_fx()
    let mut closes = 0
    f.ui.sheet(
      f.scope,
      20UL,
      () => true,
      "Height",
      (_, _) => (),
      _ => closes += 1,
      side=Bottom,
      size=() => Fixed(200),
      heights=if one { [200] } else { [400, 200, 300] },
    )
    |> ignore
    f.settle_layout()
    let k = @widgets.part_key(20UL, 0x53484752UL)
    assert_eq(f.ax_by_key(k).value, "200 pt")
    f.step_key(@engine.vk_up)
    assert_eq(f.ax_by_key(k).value, if one { "200 pt" } else { "300 pt" })
    assert_true(
      f.driver.push_ax_action_packed(8, f.ax_by_key(k).packed, position=0),
    )
    f.frame()
    let y = f.key_rect(k).y + 5
    f.driver.push_pointer(30, y, Down)
    f.driver.push_pointer(30, y - 20, Up)
    f.frame()
    assert_eq(f.ax_by_key(k).value, if one { "200 pt" } else { "300 pt" })
    let y = f.key_rect(k).y + 5
    f.driver.push_pointer(30, y, Down)
    f.driver.push_pointer(30, y + 250, Up)
    assert_eq(closes, 1)
  }
}

///|
test "folded stack reveals older cards on hover or focus and waits" {
  for hover in [true, false] {
    let f = layered_fx()
    let stack = @widgets.Toasts::new(f.scope)
    f.ui.toast_stack(f.scope, 70UL, stack, folded=true) |> ignore
    let a = toast_card_key(
      stack.push(@widgets.ToastSpec::new("Older", duration_ms=1000)),
    )
    let b = toast_card_key(
      stack.push(@widgets.ToastSpec::new("Newest", duration_ms=0)),
    )
    f.at_ms(1000UL)
    f.at_ms(1010UL)
    assert_true(f.key_rect(a).h < f.key_rect(b).h)
    if hover {
      f.hover_key(b)
    } else {
      assert_true(
        f.driver.focus_id(
          f.scene().find_unique_by_key(@widgets.part_key(b, 0x434C4F53UL)),
        ),
      )
    }
    f.at_ms(1020UL)
    f.at_ms(5000UL)
    assert_eq(stack.visible().length(), 2)
    assert_true(f.key_rect(a).h > 20)
  }
}

///|
test "nested master detail exposes three columns or two successive Back actions" {
  let f = layered_fx(w=900)
  let width = f.scope.signal((800 : Float))
  let outer = f.ui.surface(f.scope, f.root)
  outer.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pt(width.get())).with_h(Pt(320)),
    direction: Column,
  })
  let folder = f.scope.signal(1UL)
  let selected = f.scope.signal(2UL)
  let button = (s : @signal.Scope, p : @signal.NodeHandle, k : UInt64) => {
    f.ui.button(s, p, k, () => "Content " + k.to_string(), () => ()) |> ignore
  }
  f.ui.master_detail(
    f.scope,
    outer,
    2UL,
    () => folder.get(),
    () => folder.set(0UL),
    _ => "Folder",
    (s, p) => button(s, p, 21UL),
    (s, p, _) => {
      f.ui.master_detail(
        s,
        p,
        3UL,
        () => selected.get(),
        () => selected.set(0UL),
        _ => "Message",
        (t, q) => button(t, q, 22UL),
        (t, q, _) => button(t, q, 23UL),
        split_at=480,
        master_width=165,
      )
      |> ignore
    },
    header=false,
    split_at=640,
    master_width=125,
  )
  |> ignore
  f.settle_layout()
  assert_true(
    f.key_rect(21UL).x < f.key_rect(22UL).x &&
    f.key_rect(22UL).x < f.key_rect(23UL).x,
  )
  width.set(350)
  f.settle_layout()
  assert_eq(f.ax().filter(r => r.label.has_prefix("Content")).length(), 1)
  assert_true(f.driver.focus_id(f.scene().find_unique_by_key(23UL)))
  f.press(@engine.vk_left, mods=@engine.mod_alt) |> ignore
  f.settle_layout()
  assert_eq((folder.get(), selected.get()), (1UL, 0UL))
  assert_true(f.driver.focus_id(f.scene().find_unique_by_key(22UL)))
  f.press(@engine.vk_left, mods=@engine.mod_alt) |> ignore
  f.settle_layout()
  assert_eq(folder.get(), 0UL)
}

///|
test "a panel responds to its own width with one dependent layout update" {
  let f = fx()
  let width = f.scope.signal((300 : Float))
  let host = f.ui.surface(f.scope, f.root)
  host.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pt(width.get())).with_h(Pt(100)),
  })
  let rect = f.driver.watch_layout(host)
  let child = f.ui.surface(f.scope, host)
  let mut reads = 0
  child.bind_layout(() => {
    reads += 1
    @engine.LayoutStyle::default().with_h(
      Pt(if rect().w < 240 { 20 } else { 40 }),
    )
  })
  f.settle_layout()
  reads = 0
  width.set(200)
  f.frame()
  assert_eq(f.scene().abs_rect(child.id()).unwrap().h, 20)
  assert_eq(reads, 1)
  f.frame()
  assert_eq(reads, 1)
}
