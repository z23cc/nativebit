///|
#derive(Eq, Debug)
enum CounterMsg {
  Increment
  ToggleDark(Bool)
}

///|
#derive(Eq, Debug)
struct CounterState {
  count : Int32
  dark : Bool
}

///|
fn counter_app() -> @element.App[CounterState, CounterMsg] {
  {
    update: fn(s, msg) {
      match msg {
        Increment => { ..s, count: s.count + 1, }
        ToggleDark(dark) => { ..s, dark, }
      }
    },
    view: fn(s) {
      let bg = if s.dark {
        @nb.Color::rgb(20, 24, 34)
      } else {
        @nb.Color::rgb(245, 247, 250)
      }
      @element.div()
      .key_str("root")
      .w_pt(800.0)
      .h_pt(500.0)
      .padding(16.0)
      .gap(12.0)
      .bg(bg)
      .child(
        @element.div()
        .key_str("btn-inc")
        .w_pt(160.0)
        .h_pt(40.0)
        .radius(8.0)
        .border(1.0, @nb.Color::rgb(59, 130, 246))
        .on_click(Increment)
        .child(@element.text("Count: \{s.count}")),
      )
    },
    on_host: fn(sig) {
      match sig {
        AppearanceChanged(dark) => Some(ToggleDark(dark))
        CloseRequested
        | WindowOccluded
        | WindowExposed
        | ViewportChanged(_, _, _)
        | WindowFocusChanged(_) => None
      }
    },
  }
}

///|
test "end-to-end App::render -> lower -> reconcile -> dispatch_click -> dump_tree determinism" {
  let app = counter_app()
  let arena = @engine.FrameArena::new()
  let scene = @engine.Scene::new()
  let mut state : CounterState = { count: 0, dark: true, }

  // App::render seals immediately upon returning from view (S1)
  let tree0 = app.render(state)
  assert_true(tree0.is_sealed())

  let actions0 = @element.lower(tree0, arena)
  assert_eq(arena.node_count(), 3)
  assert_eq(actions0.length(), 1)
  scene.reconcile(arena)

  let dump_a = scene.dump_tree()
  let btn_id = scene.children_ids(scene.root_id())[0]
  guard scene.action_ref(btn_id) is Some((scope, slot)) else {
    abort("expected action ref on button")
  }
  assert_eq(actions0.dispatch_click(scope, slot), Some(Increment))
  state = (app.update)(state, Increment)
  assert_eq(state.count, 1)

  guard (app.on_host)(AppearanceChanged(false)) is Some(msg) else {
    abort("expected ToggleDark message")
  }
  state = (app.update)(state, msg)
  assert_false(state.dark)

  let arena_b = @engine.FrameArena::new()
  let scene_b = @engine.Scene::new()
  let _ = @element.lower(app.render({ count: 0, dark: true, }), arena_b)
  scene_b.reconcile(arena_b)
  assert_eq(dump_a, scene_b.dump_tree())
}

///|
test "sealed element can be safely shared across multiple parents (S1/S3)" {
  let badge : @element.Element[CounterMsg] = @element.div()
    .key_str("badge")
    .w_pt(24.0)
    .h_pt(24.0)
  let root = @element.div().child(badge).child(badge)
  assert_true(badge.is_sealed())
  let arena = @engine.FrameArena::new()
  let _ = @element.lower(root, arena)
  assert_eq(arena.node_count(), 3)
}

///|
// Note: MoonBit panic tests execute on wasm / wasm-gc / js (reported as `unsupported` on native).
test "panic mutating a sealed element aborts (S2)" {
  let child : @element.Element[CounterMsg] = @element.div().w_pt(10.0)
  let _ = @element.div().child(child)
  let _ = child.w_pt(99.0)
}

///|
test "panic attaching an element to itself aborts (cycle prevention)" {
  let node : @element.Element[CounterMsg] = @element.div()
  let _ = node.child(node)
}

///|
test "panic attaching an element to itself via children aborts (cycle prevention)" {
  let node : @element.Element[CounterMsg] = @element.div()
  let _ = node.children([node])
}

///|
test "Element::map transforms Msg and seals source subtree" {
  let raw : @element.Element[Int32] = @element.div().on_click(41)
  let mapped : @element.Element[CounterMsg] = raw.map(fn(_n) { Increment })
  assert_true(raw.is_sealed())
  assert_false(mapped.is_sealed())
  let arena = @engine.FrameArena::new()
  let actions = @element.lower(mapped, arena)
  assert_eq(actions.dispatch_click(0, 0), Some(Increment))
}
