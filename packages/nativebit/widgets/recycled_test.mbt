///|
fn recycle(kind : Int32) -> Unit raise {
  let f = fx()
  let d = f.driver
  let count = f.scope.signal(500)
  let total = () => count.get()
  let fields : Map[Int32, @signal.NodeHandle] = Map([])
  let row = (s, p, i) => {
    fields[i] = d
      .mount_text_field(
        s,
        p,
        500UL + i.to_uint64(),
        @signal.TextBuffer::new(s),
        layout=@engine.LayoutStyle::default().with_h(Pt(40)),
      )
      .unwrap()
  }
  let ext = @signal.WorkbenchExt::new(d)
  let node = match kind {
    0 =>
      f.ui.lazy_list(
        f.scope,
        f.root,
        30UL,
        total,
        item_pt=40,
        viewport_h=120,
        active=f.scope.signal(-1),
        selected=f.scope.signal(-1),
        (s, p, i, _) => row(s, p, i),
      ).scroll.node
    3 =>
      f.ui
      .list(
        f.scope,
        f.root,
        30UL,
        total,
        viewport_h=120,
        active=f.scope.signal(-1),
        selected=f.scope.signal(-1),
        (s, p, i, _) => row(s, p, i),
      )
      .node()
    1 => {
      let l = @signal.mount_virtual_list(
        f.scope,
        f.root,
        30UL,
        row_h=40,
        viewport_h=120,
        total,
        row,
      )
      d.track_virtual_list(l)
      l.keep_focus(d)
      l.node()
    }
    _ => {
      let l = @signal.mount_var_list(
        ext,
        f.scope,
        f.root,
        30UL,
        viewport_h=120,
        total,
        row,
      )
      l.keep_focus(d)
      assert_true(ext.install())
      l.node()
    }
  }
  let step = () => {
    if kind == 2 {
      if d.begin_frame_ext(
          480,
          640,
          1,
          @nb.Color::rgb(0, 0, 0),
          @engine.DeterministicMetricsShaper::new(),
        )
        is Staged(_) {
        d.on_submit_result_ext(Accepted)
      }
    } else {
      d.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
    }
  }
  step()
  let a = fields[1]
  assert_true(d.focus_id(a.id()))
  step()
  let scroll = d.watch_scroll(node)
  scroll.set_offset(0, 24000)
  step()
  assert_true(scroll.offset().1 > (if kind == 3 { 8000.0 } else { 19000.0 }))
  assert_true(a.is_alive() && f.is_focused(a))
  assert_eq(d.push_key(@signal.KeyInput::text("Z")), L1)
  step()
  assert_true(scroll.offset().1 < 80)
  scroll.set_offset(0, 8000)
  step()
  f.press(@engine.vk_tab) |> ignore
  step()
  assert_true(f.is_focused(fields[2]))
  scroll.set_offset(0, 8000)
  step()
  f.press(@engine.vk_tab, mods=@engine.mod_shift) |> ignore
  step()
  assert_true(f.is_focused(fields[1]))
  scroll.set_offset(0, 8000)
  step()
  count.set(1)
  step()
  assert_false(a.is_alive())
}

///|
test "recycle lazy" {
  recycle(0)
}

///|
test "recycle fixed" {
  recycle(1)
}

///|
test "recycle measured" {
  recycle(2)
}

///|
test "recycle grid" {
  let g = p33_grid()
  g.draft("draft")
  let f = g.f
  let old = f.focused()
  let area = f.scene().abs_rect(g.grid.body.id()).unwrap()
  assert_true(f.driver.push_scroll(area.x + 30, area.y + 40, 0, 2000))
  f.frame()
  assert_eq(f.focused(), old)
  assert_eq(f.driver.push_key(@signal.KeyInput::text("Z")), L1)
  f.frame()
  assert_true(f.scene().scroll_offset_d(g.grid.body.id()).unwrap().1 < 40)
}

///|
test "key replacement does not let a retained editor write into another record" {
  let f = fx()
  let k = f.scope.signal(500UL)
  let fields : Map[Int32, @signal.NodeHandle] = Map([])
  let l = f.ui.lazy_list(
    f.scope,
    f.root,
    30UL,
    () => 500,
    item_pt=40,
    viewport_h=120,
    row_key=i => k.get() + i.to_uint64(),
    active=f.scope.signal(-1),
    selected=f.scope.signal(-1),
    (s, p, i, _) => {
      fields[i] = f.driver
        .mount_text_field(
          s,
          p,
          501UL + i.to_uint64(),
          @signal.TextBuffer::new(s),
        )
        .unwrap()
    },
  )
  f.frame()
  let a = fields[0]
  f.driver.focus_id(a.id()) |> ignore
  f.frame()
  l.scroll.set_offset(0, 8000)
  f.frame()
  assert_true(f.is_focused(a))
  assert_eq(l.mounted_rows(), 4)
  k.set(1000UL)
  f.frame()
  assert_false(f.is_focused(a))
  assert_false(f.driver.push_paste("stale"))
}

///|
test "Tab stays inside an offscreen record until the last field" {
  let f = fx()
  let fields : Map[Int32, @signal.NodeHandle] = Map([])
  let l = @signal.mount_virtual_list(
    f.scope,
    f.root,
    19UL,
    row_h=60,
    viewport_h=120,
    () => 500,
    (s, p, i) => {
      for j in 0..<2 {
        let key = 2 * i + j
        fields[key] = f.driver
          .mount_text_field(
            s,
            p,
            100UL + key.to_uint64(),
            @signal.TextBuffer::new(s),
            layout=@engine.LayoutStyle::default().with_h(Pt(25)),
          )
          .unwrap()
      }
    },
  )
  f.driver.track_virtual_list(l)
  l.keep_focus(f.driver)
  let scroll = f.driver.watch_scroll(l.node())
  f.frame()
  assert_true(f.driver.focus_id(fields[0].id()))
  f.frame()
  scroll.set_offset(0, 8000)
  f.frame()
  f.press(@engine.vk_tab) |> ignore
  f.frame()
  assert_true(f.is_focused(fields[1]))
  assert_true(scroll.offset().1 < 60)
  scroll.set_offset(0, 8000)
  f.frame()
  f.press(@engine.vk_tab) |> ignore
  f.frame()
  assert_true(f.is_focused(fields[2]))
  scroll.set_offset(0, 8000)
  f.frame()
  f.press(@engine.vk_tab, mods=@engine.mod_shift) |> ignore
  f.frame()
  assert_true(f.is_focused(fields[1]))
}

///|
test "widget list retains a focused editor by default" {
  recycle(3)
}

///|
test "Tab crosses the inner window before leaving for the outer row" {
  let f = fx()
  let fields : Map[Int32, @signal.NodeHandle] = Map([])
  let field = (s, p, i) => {
    fields[i] = f.driver
      .mount_text_field(
        s,
        p,
        900UL + i.to_uint64(),
        @signal.TextBuffer::new(s),
        layout=@engine.LayoutStyle::default().with_h(Pt(32)),
      )
      .unwrap()
  }
  f.ui.lazy_list(
    f.scope,
    f.root,
    90UL,
    () => 1,
    item_pt=180,
    viewport_h=180,
    active=f.scope.signal(-1),
    selected=f.scope.signal(-1),
    (sc, p, _, _) => {
      f.ui.lazy_list(
        sc,
        p,
        91UL,
        () => 100,
        item_pt=36,
        viewport_h=108,
        active=sc.signal(-1),
        selected=sc.signal(-1),
        (s, r, i, _) => field(s, r, i),
      )
      |> ignore
      field(sc, p, 100)
    },
  )
  |> ignore
  f.frame()
  let last = fields.length() - 2
  assert_true(last >= 0 && last < 99)
  assert_true(f.driver.focus_id(fields[last].id()))
  f.frame()
  f.press(@engine.vk_tab) |> ignore
  f.frame()
  assert_true(fields.contains(last + 1) && f.is_focused(fields[last + 1]))
  for i in (last + 2)..<=100 {
    f.press(@engine.vk_tab) |> ignore
    f.frame()
    assert_true(fields.contains(i) && f.is_focused(fields[i]))
  }
}
