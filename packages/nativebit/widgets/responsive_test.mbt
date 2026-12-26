///|
fn Fx::responsive_frame(self : Fx, width : Float) -> Unit raise {
  let out = self.driver.frame(
    @engine.DeterministicMetricsShaper::new(),
    viewport_w=width,
    viewport_h=640.0,
  )
  assert_true(out is (Staged(Accepted) | Unchanged))
}

///|
test "is_compact tracks strict breakpoint crossings until disposal" {
  let f = fx()
  f.responsive_frame(401.0)
  let graph = f.driver.graph()
  let baseline = graph.live_subscriptions()
  let sc = f.scope.child()
  let seen : Array[Bool] = []
  sc.effect(() => seen.push(f.ui.is_compact(400.0)))
  assert_eq(seen, [false])
  assert_true(graph.live_subscriptions() > baseline)
  f.responsive_frame(399.0)
  assert_eq(seen, [false, true])
  f.responsive_frame(400.0)
  assert_eq(seen, [false, true, false])
  sc.dispose()
  assert_eq(graph.live_subscriptions(), baseline)
  f.responsive_frame(399.0)
  assert_eq(seen, [false, true, false])
}

///|
test "responsive_stack changes axis in place and keeps the focused button" {
  let f = fx()
  let scene = f.scene()
  let sc = f.scope.child()
  let gap = 12.0F
  let mut direction : @engine.FlexDirection = Column
  let stack = f.ui.responsive_stack(
    sc,
    f.root,
    key=10UL,
    breakpoint=400.0,
    gap~,
    layout=style => {
      direction = style.direction
      style.with_w(Pt(240.0))
    },
  )
  let first = f.ui.button(sc, stack, 11UL, () => "A", () => ())
  let second = f.ui.button(sc, stack, 12UL, () => "B", () => ())
  let stack_id = stack.id()
  let children = [first.id(), second.id()]
  fn check(expected : @engine.FlexDirection) -> Unit raise {
    assert_true(direction == expected)
    assert_true(scene.find_unique_by_key(10UL) == stack_id)
    assert_true(scene.children_ids(stack_id) == children)
    assert_true(f.focused() == children[1])
    assert_eq(scene.abs_rect(stack_id).unwrap().w, 240.0)
    let a = scene.abs_rect(children[0]).unwrap()
    let b = scene.abs_rect(children[1]).unwrap()
    match expected {
      Row => {
        assert_eq(b.x, a.x + a.w + gap)
        assert_eq(b.y, a.y)
      }
      Column => {
        assert_eq(b.y, a.y + a.h + gap)
        assert_eq(b.x, a.x)
      }
    }
  }
  f.responsive_frame(480.0)
  f.click(second)
  f.responsive_frame(480.0)
  check(Row)
  f.responsive_frame(320.0)
  check(Column)
  f.responsive_frame(400.0)
  check(Row)
}

///|
test "responsive_stack passes zero for invalid gaps and releases its viewport binding" {
  let f = fx()
  let graph = f.driver.graph()
  let baseline = graph.live_subscriptions()
  let gaps : Array[Float] = [-5.0, 0.0 / 0.0, 1.0 / 0.0, -1.0 / 0.0]
  for gap in gaps {
    let sc = f.scope.child()
    let mut actual = -1.0F
    let stack = f.ui.responsive_stack(sc, f.root, breakpoint=400.0, gap~, layout=style => {
      actual = style.gap
      style
    })
    f.responsive_frame(480.0)
    assert_eq(actual, 0.0)
    assert_true(f.scene().is_valid(stack.id()))
    assert_true(graph.live_subscriptions() > baseline)
    sc.dispose()
    assert_false(f.scene().is_valid(stack.id()))
    assert_eq(graph.live_subscriptions(), baseline)
  }
}

///|
test "adaptive_column_count charges only the gaps between columns" {
  assert_eq(@widgets.adaptive_column_count(320.0, min_width=100.0, gap=10.0), 3)
  assert_eq(@widgets.adaptive_column_count(319.5, min_width=100.0, gap=10.0), 2)
  assert_eq(@widgets.adaptive_column_count(300.0, min_width=100.0, gap=0.0), 3)
  assert_eq(@widgets.adaptive_column_count(300.0, min_width=100.0, gap=10.0), 2)
}

///|
test "adaptive_column_count clamps narrow or invalid inputs and respects the cap" {
  let widths : Array[Float] = [99.0, 0.0, -1.0, 0.0 / 0.0]
  for width in widths {
    assert_eq(@widgets.adaptive_column_count(width, min_width=100.0), 1)
  }
  for min_width in [0.0F, -1.0F] {
    assert_eq(@widgets.adaptive_column_count(500.0, min_width~), 1)
  }
  for (max_columns, expected) in [(3, 3), (0, 1), (-1, 1)] {
    assert_eq(
      @widgets.adaptive_column_count(500.0, min_width=100.0, max_columns~),
      expected,
    )
  }
}

///|
test "adaptive_columns publishes viewport count changes once in the resize frame" {
  let f = fx()
  f.responsive_frame(320.0)
  let graph = f.driver.graph()
  let baseline = graph.live_subscriptions()
  let sc = f.scope.child()
  let columns = f.ui.adaptive_columns(sc, min_width=100.0, gap=10.0)
  let seen : Array[Int32] = []
  sc.effect(() => seen.push(columns.get()))
  assert_eq(seen, [3])
  assert_true(graph.live_subscriptions() > baseline)
  f.responsive_frame(360.0)
  assert_eq(seen, [3])
  f.responsive_frame(200.0)
  assert_eq(seen, [3, 1])
  f.responsive_frame(320.0)
  assert_eq(seen, [3, 1, 3])
  sc.dispose()
  assert_eq(graph.live_subscriptions(), baseline)
  f.responsive_frame(200.0)
  assert_eq(seen, [3, 1, 3])
}

///|
test "adaptive_columns with an explicit pane width ignores viewport changes" {
  let f = fx()
  f.responsive_frame(480.0)
  let pane_w = f.scope.signal(320.0F)
  let graph = f.driver.graph()
  let baseline = graph.live_subscriptions()
  let sc = f.scope.child()
  let columns = f.ui.adaptive_columns(sc, min_width=100.0, gap=10.0, width=() => {
    pane_w.get()
  })
  let seen : Array[Int32] = []
  sc.effect(() => seen.push(columns.get()))
  assert_eq(seen, [3])
  pane_w.set(200.0)
  f.responsive_frame(480.0)
  assert_eq(seen, [3, 1])
  pane_w.set(210.0)
  f.responsive_frame(480.0)
  assert_eq(seen, [3, 1, 2])
  pane_w.set(320.0)
  f.responsive_frame(480.0)
  assert_eq(seen, [3, 1, 2, 3])
  let before = columns.computations()
  f.responsive_frame(180.0)
  assert_eq(columns.computations(), before)
  assert_eq(seen, [3, 1, 2, 3])
  sc.dispose()
  assert_eq(graph.live_subscriptions(), baseline)
  pane_w.set(200.0)
  f.responsive_frame(480.0)
  assert_eq(seen, [3, 1, 2, 3])
}
