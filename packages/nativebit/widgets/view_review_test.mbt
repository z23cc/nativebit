///|
test "P1-1 unflushed source wins over old actions" {
  let f = fx()
  let b = f.scope.signal("A\nkeep\n")
  let v = f.ui.diff_view(
    f.scope,
    f.root,
    2UL,
    () => Texts("a\nkeep\n", b.get()),
    viewport_h=180.0,
    on_change=(_, text) => b.set(text),
  )
  f.frame()
  b.set("A\nkeep\ntyped\n")
  v.accept_hunk(0)
  v.revert_hunk(0)
  assert_eq(b.peek(), "A\nkeep\ntyped\n")
}

///|
fn Fx::p36r_wheel(self : Fx, node : @signal.NodeHandle, dy : Float) -> Bool {
  let r = self.scene().abs_rect(node.id()).unwrap()
  self.driver.push_scroll(r.x + 40.0, r.y + 40.0, 0.0, dy)
}

///|
test "P1-2 live wheel wins over streaming and empty append" {
  let f = fx()
  let b = @terminal.LogBuffer::new()
  b.append_text("line\n".repeat(500))
  let v = f.ui.log_view(f.scope, f.root, 2UL, b, viewport_h=300.0)
  f.frame()
  f.frame()
  for _ in 0..<8 {
    f.p36r_wheel(v.pane.list.node(), -50.0) |> ignore
    b.append_text("x\n")
    f.frame()
  }
  assert_true(!v.follows_end())
  v.pane.scroll.set_offset(0.0, 9000.0)
  f.frame()
  f.p36r_wheel(v.pane.list.node(), 20.0) |> ignore
  b.append_text("")
  f.frame()
  assert_eq(v.pane.scroll.offset().1, 9020.0)
}

///|
fn p36r_surface(f : Fx) -> Unit {
  f.driver.set_surface_host(
    Some(
      @signal.SurfaceHost::new(
        @engine.MockPixelPort::new(),
        images=@engine.MockImagePort::new(),
      ),
    ),
  )
}

///|
fn Fx::p36r_ext(self : Fx, w : Float) -> Unit raise {
  let shaper = @engine.DeterministicMetricsShaper::new()
  for _ in 0..<4 {
    assert_true(
      self.driver.frame_ext(shaper, viewport_w=w, viewport_h=640.0)
      is (Staged(Accepted) | Unchanged),
    )
  }
}

///|
test "P1-3 anchor on continuation row" {
  let f = fx(w=900.0)
  p36r_surface(f)
  let width = f.scope.signal((800.0 : Float))
  let host = f.ui.surface(f.scope, f.root)
  host.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pt(width.get())),
    direction: Column,
    flex_shrink: 0.0,
  })
  let b = @terminal.LogBuffer::new()
  b.append_text(("x".repeat(405) + "\n").repeat(200))
  let v = f.ui.log_view(
    f.scope,
    host,
    2UL,
    b,
    viewport_h=300.0,
    row_h_pt=30.0,
    soft_wrap=() => true,
  )
  f.p36r_ext(900.0)
  v.pane.scroll.set_offset(0.0, 6037.0)
  f.p36r_ext(900.0)
  width.set(700.0)
  f.p36r_ext(900.0)
  assert_eq(v.pane.scroll.offset().1, 7537.0)
}

///|
test "P1-4 layout supplies width without surfaces" {
  let f = fx(w=800.0)
  let b = @terminal.LogBuffer::new()
  b.append_text("x".repeat(405))
  let v = f.ui.log_view(f.scope, f.root, 2UL, b, viewport_h=300.0, soft_wrap=() => {
    true
  })
  f.frame()
  f.frame()
  assert_eq(v.pane.list.total_rows(), 4)
}

///|
test "P1-6 tabs and ideographs are reachable" {
  for s in ["汉".repeat(100), "\t".repeat(25)] {
    let f = fx()
    let v = f.ui.diff_view(
      f.scope,
      f.root,
      2UL,
      () => Texts("", s),
      viewport_h=180.0,
      layout=() => Unified,
    )
    f.frame()
    f.frame()
    assert_true(v.left.horizontal.content().0 >= 1600.0)
  }
}

///|
test "P1-7 focus after activating a control inside the diff" {
  let f = fx(w=800.0)
  let mid = Array::makei(60, i => "line \{i}\n").join("")
  let src = f.scope.signal(("a\n" + mid + "b\n", "A\n" + mid + "B\n"))
  let _v = f.ui.diff_view(
    f.scope,
    f.root,
    2UL,
    () => Texts(src.get().0, src.get().1),
    viewport_h=300.0,
    on_change=(a, b) => src.set((a, b)),
    actions=(sc, row, h) => {
      f.ui.link(
        sc,
        row,
        f.ui.next_key(),
        () => "Accept",
        h.accept,
        embedded=true,
      )
      |> ignore
      f.ui.link(
        sc,
        row,
        f.ui.next_key(),
        () => "Revert",
        h.revert,
        embedded=true,
      )
      |> ignore
    },
  )
  f.frame()
  let label = () => {
    let id = f.focused()
    let pk = (id.gen.to_uint64() << 32) | id.idx.to_uint64()
    f
    .ax()
    .filter(r => r.packed == pk)
    .map(r => "role \{r.role} '\{r.label}'")
    .join("")
  }

  for _ in 0..<12 {
    if label().contains("Accept") {
      break
    }
    f.step_key(@engine.vk_tab)
  }
  assert_true(label().contains("Accept"))
  f.press(@engine.vk_return) |> ignore
  f.frame()
  f.frame()
  assert_true(f.scene().is_valid(f.focused()) && label().contains("Accept"))
}

///|
test "P1-11 live log announces transitions only" {
  let f = fx()
  let b = @terminal.LogBuffer::new()
  f.ui.log_view(f.scope, f.root, 2UL, b, viewport_h=150.0, live=true) |> ignore
  f.frame()
  for _ in 0..<3 {
    b.append_text("x\n")
    f.frame()
    assert_eq(f.ax().filter(r => r.role == 22U)[0].label, "Following")
  }
}

///|
test "R12 next change after an accept" {
  let f = fx(w=800.0)
  let old = Array::makei(200, i => {
    if i % 20 == 10 {
      "old \{i}\n"
    } else {
      "line \{i}\n"
    }
  }).join("")
  let new = Array::makei(200, i => {
    if i % 20 == 10 {
      "new \{i}\n"
    } else {
      "line \{i}\n"
    }
  }).join("")
  let src = f.scope.signal((old, new))
  let v = f.ui.diff_view(
    f.scope,
    f.root,
    2UL,
    () => Texts(src.get().0, src.get().1),
    viewport_h=150.0,
    on_change=(a, b) => src.set((a, b)),
  )
  f.frame()
  for _ in 0..<6 {
    v.next_change()
    f.frame()
  }
  let y = v.left.scroll.offset().1
  v.accept_hunk(5)
  f.frame()
  f.frame()
  let _y1 = v.left.scroll.offset().1
  v.next_change()
  f.frame()
  f.frame()
  // The next hunk takes the slot vacated by the accepted hunk.
  assert_eq(v.left.scroll.offset().1, y)
  let scene = f.scene()
  let row = v.left.list.row_id((y / 22.0).to_int()).unwrap()
  let box = scene.children_ids(row)[0]
  assert_eq(scene.text_of(scene.children_ids(box)[1]).unwrap().0, "old 130")
}

///|
test "both all-actions commit once and stale batch actions stop" {
  let f = fx()
  let pair = ("a\nx\nb", "A\nx\nB")
  let src = f.scope.signal(pair)
  let v = f.ui.diff_view(
    f.scope,
    f.root,
    2UL,
    () => Texts(src.get().0, src.get().1),
    viewport_h=180.0,
    on_change=(a, b) => src.set((a, b)),
  )
  f.frame()
  v.accept_hunk(0)
  v.accept_hunk(1)
  assert_eq(src.peek(), ("A\nx\nb", pair.1))
  assert_eq(src.writes(), 1)
  f.frame()
  v.accept_all()
  assert_eq(src.peek(), (pair.1, pair.1))
  assert_eq(src.writes(), 2)
  src.set(pair)
  f.frame()
  v.revert_all()
  assert_eq(src.peek(), (pair.0, pair.0))
  assert_eq(src.writes(), 4)
}

///|
test "code pane is a named group and a single outlined tab stop" {
  let f = fx()
  let v = f.ui.diff_view(
    f.scope,
    f.root,
    2UL,
    () => Texts("x", "y"),
    viewport_h=180.0,
  )
  f.frame()
  let group = f.ax_of(v.left.region.node)
  assert_eq((group.role, group.label), (1U, "Before"))
  assert_eq(f.ax_of(v.left.list.node()).label, "Before")
  assert_eq(
    f.scene().control_flags_of(v.left.list.id()) & @engine.ctrl_focusable,
    0U,
  )
  f.step_key(@engine.vk_tab)
  assert_eq(f.focused(), v.left.region.node.id())
  assert_eq(
    f.scene().resolved_paint(f.focused()).unwrap().outline_width_pt,
    2.0,
  )
  f.step_key(@engine.vk_tab)
  let header = f.focused()
  f.press(@engine.vk_return) |> ignore
  f.frame()
  assert_eq(f.focused(), header)
  assert_eq(v.left.list.total_rows(), 1)
}

///|
test "wrap switch and filter retain log source key" {
  let f = fx(w=800.0)
  let b = @terminal.LogBuffer::new()
  for i in 0..<100 {
    b.append_text(
      (if i % 2 == 0 { "keep" } else { "drop" }) + "x".repeat(401) + "\n",
    )
  }
  let wrap = f.scope.signal(false)
  let q = f.scope.signal("")
  let v = f.ui.log_view(
    f.scope,
    f.root,
    2UL,
    b,
    viewport_h=150.0,
    soft_wrap=() => wrap.get(),
    filter=() => q.get(),
  )
  f.frame()
  v.pane.scroll.set_offset(0.0, 447.0)
  f.frame()
  wrap.set(true)
  f.frame()
  f.frame()
  assert_eq(v.pane.scroll.offset().1, 1767.0)
  q.set("keep")
  f.frame()
  f.frame()
  assert_eq(v.pane.scroll.offset().1, 887.0)
}

///|
test "split and unified reflow preserve visible context" {
  let f = fx(w=800.0)
  let mode = f.scope.signal(@widgets.DiffLayout::Split)
  let data = ("x".repeat(64) + "\n").repeat(80)
  let v = f.ui.diff_view(
    f.scope,
    f.root,
    2UL,
    () => Texts(data, data),
    viewport_h=180.0,
    row_h_pt=30.0,
    layout=() => mode.get(),
    soft_wrap=() => true,
  )
  f.frame()
  v.expand(0, All)
  f.frame()
  f.frame()
  assert_eq(v.left.list.total_rows(), 161)
  v.left.scroll.set_offset(0.0, 1267.0)
  f.frame()
  mode.set(Unified)
  f.frame()
  f.frame()
  assert_eq(v.left.list.total_rows(), 81)
  assert_eq(v.left.scroll.offset().1, 637.0)
  mode.set(Split)
  f.frame()
  f.frame()
  assert_eq(v.left.scroll.offset().1, 1237.0)
  assert_eq(v.right.unwrap().scroll.offset().1, 1237.0)
}

///|
test "keyboard follows an expanding gap to its new row" {
  let f = fx(w=800.0)
  let data = "line\n".repeat(80)
  let v = f.ui.diff_view(
    f.scope,
    f.root,
    2UL,
    () => Texts(data, data),
    viewport_h=180.0,
  )
  f.frame()
  let label = () => {
    let id = f.focused()
    let pk = (id.gen.to_uint64() << 32) | id.idx.to_uint64()
    f.ax().filter(r => r.packed == pk).map(r => r.label).join("")
  }
  for _ in 0..<8 {
    if label() == "Expand downward" {
      break
    }
    f.step_key(@engine.vk_tab)
  }
  assert_eq(label(), "Expand downward")
  for count in [22, 42] {
    f.press(@engine.vk_return) |> ignore
    for _ in 0..<3 {
      f.frame()
    }
    assert_eq(v.left.list.total_rows(), count)
    assert_eq(label(), "Expand downward")
  }
}
