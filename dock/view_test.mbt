///|
priv struct DockHarness {
  runtime : @element.Runtime[@dock.DockState, @dock.DockEvent]
  shaper : @engine.DeterministicMetricsShaper
  bounds : @nb.Rect
  mut time : UInt64
}

///|
fn DockHarness::new() -> DockHarness raise {
  let bounds = @nb.Rect::new(0.0, 0.0, 480.0, 240.0)
  let initial = @dock.DockLayout::new(
    Split(
      "main",
      Horizontal,
      0.5,
      Tabs("left", ["one", "two"], Some("two")),
      Tabs("right", ["three"], Some("three")),
    ),
  )
  let app : @element.App[@dock.DockState, @dock.DockEvent] = {
    update: (state, event) => state.update(event),
    view: state => {
      @dock.dock_view(
        state,
        event => event,
        bounds,
        @base.Theme::dark(),
        1UL,
        tab => tab,
        tab => @element.div().flex_grow(1.0).ax(role=Group, label="body \{tab}"),
      )
    },
    on_host: _ => None,
  }
  let runtime = @element.Runtime::new(
    app,
    @dock.DockState::new(initial),
    bounds.w,
    bounds.h,
    1.0,
  )
  runtime.set_host_caps(@engine.host_cap_all)
  runtime.set_ax_capture(true)
  let harness = {
    runtime,
    shaper: @engine.DeterministicMetricsShaper::new(),
    bounds,
    time: 1000UL,
  }
  harness.frame([])
  harness
}

///|
fn DockHarness::frame(
  self : DockHarness,
  events : Array[@engine.HostEvent],
) -> Unit raise {
  let result = self.runtime.frame(events, self.time, self.shaper, _ => Accepted)
  assert_true(result is None || result is Some(Accepted))
  self.time += 1000UL
}

///|
fn DockHarness::ax(
  self : DockHarness,
  label : String,
  role : @element.AxRole,
) -> @element.AxSnapshotNode raise {
  let nodes = self.runtime.capture_ax_snapshot().unwrap().nodes
  let matching = nodes.filter(node => node.label == label && node.role == role)
  assert_eq(matching.length(), 1, msg=label)
  matching[0]
}

///|
fn DockHarness::pointer(
  self : DockHarness,
  phase : @engine.PointerPhase,
  x : Float,
  y : Float,
) -> @engine.HostEvent {
  Pointer(1U, self.time, 1U, phase, Primary, 0U, x, y)
}

///|
fn DockHarness::key(self : DockHarness, key : UInt32) -> @engine.HostEvent {
  Key(1U, self.time, key, 0U, Down, false, false, 0U, 0UL, "", [])
}

///|
fn DockHarness::ratio(self : DockHarness) -> Double raise {
  guard self.runtime.state().layout().root()
    is Split("main", Horizontal, ratio, _, _) else {
    fail("expected the main split")
  }
  ratio
}

///|
test "dock pointer drop moves the tab before its target and updates both active panels" {
  let h = DockHarness::new()
  let original = h.runtime.state().layout().root()
  let source = h.ax("two", Tab(true)).rect
  let target = h.ax("three", Tab(true)).rect
  let source_x = source.x + source.w / 2.0
  let source_y = source.y + source.h / 2.0
  let target_x = target.x + target.w / 4.0
  let target_y = target.y + target.h / 2.0
  h.frame([h.pointer(Down, source_x, source_y)])
  h.frame([h.pointer(Move, target_x, target_y)])
  assert_eq(h.runtime.state().layout().root(), original)
  h.frame([h.pointer(Up, target_x, target_y)])
  assert_eq(
    h.runtime.state().layout().root(),
    Split(
      "main",
      Horizontal,
      0.5,
      Tabs("left", ["one"], Some("one")),
      Tabs("right", ["two", "three"], Some("two")),
    ),
  )
  assert_true(h.ax("one", Tab(true)).rect.x < h.ax("two", Tab(true)).rect.x)
  assert_true(h.ax("two", Tab(true)).rect.x < h.ax("three", Tab(false)).rect.x)
  let state = h.runtime.state()
  assert_eq(
    state.content_bounds("one", h.bounds),
    Some(h.ax("body one", Group).rect),
  )
  assert_eq(
    state.content_bounds("two", h.bounds),
    Some(h.ax("body two", Group).rect),
  )
  assert_eq(state.content_bounds("three", h.bounds), None)
  assert_eq(state.content_bounds("missing", h.bounds), None)
}

///|
test "dock divider is focusable and keyboard and accessibility actions resize the split" {
  let h = DockHarness::new()
  let grip = h.ax("main pane divider, 50 percent", Group)
  assert_true(h.runtime.apply_ax_action(Focus(grip.packed_id)))
  h.frame([h.key(@engine.vk_right)])
  assert_eq(h.ratio(), 0.55)
  assert_true(h.ax("main pane divider, 55 percent", Group).focused)

  let shrink = h.ax("Shrink first pane, main pane divider", Button)
  assert_true(shrink.enabled && shrink.pressable)
  assert_true(h.runtime.apply_ax_action(Press(shrink.packed_id)))
  h.frame([])
  assert_eq(h.ratio(), 0.5)

  h.frame([h.key(@engine.vk_end)])
  assert_eq(h.ratio(), 0.9)
  let grow = h.ax("Grow first pane, main pane divider", Button)
  assert_false(grow.enabled)
  assert_false(h.runtime.apply_ax_action(Press(grow.packed_id)))
}

///|
test "escaping a live divider drag restores its original ratio and ignores release" {
  let h = DockHarness::new()
  let grip = h.ax("main pane divider, 50 percent", Group).rect
  let x = grip.x + grip.w / 2.0
  let y = grip.y + grip.h / 2.0
  h.frame([h.pointer(Down, x, y)])
  h.frame([h.pointer(Move, x + 50.0, y)])
  assert_true(h.ratio() > 0.5)
  h.frame([h.key(@engine.vk_escape)])
  assert_eq(h.ratio(), 0.5)
  h.frame([h.pointer(Up, x + 50.0, y)])
  assert_eq(h.ratio(), 0.5)
  assert_eq(h.ax("main pane divider, 50 percent", Group).rect, grip)
}
