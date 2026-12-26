///|
/// What an app may rely on in one turn: the effects of a write have all run before anything reads
/// the tree, a mistake costs only itself, and what the window has not shown is not there for a
/// click, a key or a screen reader.
///
/// A window with a focusable 80×40 button in the corner that counts its clicks.
fn contract_window() -> (
  @signal.SceneDriver,
  @signal.NodeHandle,
  @signal.NodeHandle,
  Ref[Int32],
) raise {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=300.0,
    viewport_h=300.0,
  )
  let root = driver
    .mount_layered_root(1UL, layout=canvas_box(300.0, 300.0))
    .unwrap()
  let clicks = Ref(0)
  let button = @signal.NodeHandle::box(
    root.scope().child(),
    driver.scene(),
    2UL,
    layout={ ..canvas_box(80.0, 40.0), flex_shrink: 0.0, },
  )
  assert_true(root.append(button))
  assert_true(driver.on_action(button, () => clicks.val += 1))
  (driver, root, button, clicks)
}

///|
fn show(
  driver : @signal.SceneDriver,
  submit~ : (FixedArray[Byte]) -> @engine.SubmitResult = _ => Accepted,
) -> @signal.FrameOutcome {
  driver.frame_ext(@engine.DeterministicMetricsShaper::new(), submit~)
}

///|
/// The codes heard so far; the list starts again.
fn heard(faults : Array[@signal.Fault]) -> Array[@signal.FaultCode] {
  let codes = faults.map(f => f.code)
  faults.clear()
  codes
}

///|
/// `n` signals in a row, each written by an effect that reads the one before, straight or through
/// a memo.
fn effect_chain(
  sc : @signal.Scope,
  n : Int32,
  memos~ : Bool = false,
) -> Array[@signal.Signal[Int32]] {
  let line = Array::makei(n + 1, _ => sc.signal(0))
  for i in 0..<n {
    if memos {
      let before = sc.memo(() => line[i].get())
      sc.effect(() => line[i + 1].set(before.get()))
    } else {
      sc.effect(() => line[i + 1].set(line[i].get()))
    }
  }
  line
}

///|
test "a flush asked for inside a build waits for the build" {
  for batched in [false, true] {
    let (driver, root, _, _) = contract_window()
    let sc = root.scope()
    let graph = driver.graph()
    let list = @signal.NodeHandle::box(sc, driver.scene(), 3UL)
    assert_true(root.append(list))
    let keys = sc.signal([1UL])
    let built : Array[UInt64] = []
    @signal.for_each_in(sc, list, () => keys.get(), (s, k) => {
      built.push(k)
      if k == 1UL {
        if batched {
          graph.batch(() => keys.set([2UL]))
        } else {
          keys.set([2UL])
          graph.flush() |> ignore
        }
      }
      @signal.NodeHandle::text(s, driver.scene(), k, "row \{k}")
    })
    let shown = () => {
      driver
      .scene()
      .children_ids(list.id())
      .filter_map(id => driver.scene().text_of(id).map(t => t.0))
    }
    assert_eq(shown(), ["row 2"])
    keys.set([2UL, 3UL])
    graph.flush() |> ignore
    assert_eq(shown(), ["row 2", "row 3"])
    assert_eq(built, [1UL, 2, 3])
  }
}

///|
test "a chain of any length reaches the button before the click does" {
  for memos in [false, true] {
    let (driver, root, button, clicks) = contract_window()
    let faults = driver.record_faults()
    let line = effect_chain(root.scope(), 514, memos~)
    button.bind_control_flags(() => {
      if line[514].get() == 1 {
        @engine.ctrl_disabled
      } else {
        0U
      }
    })
    assert_true(show(driver) is Staged(Accepted))
    driver.push_pointer(5.0, 5.0, Down) |> ignore
    line[0].set(1)
    driver.push_pointer(5.0, 5.0, Up) |> ignore
    assert_eq(clicks.val, 0)
    assert_eq(heard(faults), [])
  }
}

///|
test "an effect that only reads sees the end of a chain, however often it ran" {
  let (driver, root, _, _) = contract_window()
  let faults = driver.record_faults()
  let line = effect_chain(root.scope(), 200)
  let mut runs = 0
  let mut sum = 0
  root
  .scope()
  .effect(() => {
    runs += 1
    sum = line.fold(init=0, (sum, s) => sum + s.get())
  })
  line[0].set(1)
  driver.graph().flush() |> ignore
  assert_eq(sum, 201)
  assert_true(runs > 64)
  assert_eq(heard(faults), [])
}

///|
test "an effect that keeps triggering itself stops alone and costs no input and no frames" {
  let (driver, root, _, clicks) = contract_window()
  let faults = driver.record_faults()
  let sc = root.scope()
  let n = sc.signal(0)
  let other = sc.signal(0)
  let mut seen = 0
  let mut runs = 0
  sc.effect(() => {
    runs += 1
    n.set(n.get() + 1)
  })
  sc.effect(() => seen = other.get())
  show(driver) |> ignore
  assert_eq(heard(faults), [EffectNeverEnds])
  assert_false(driver.needs_frame())
  let after = runs
  assert_true(show(driver) is Unchanged)
  assert_eq(runs, after)
  other.set(7)
  lclick_at(driver, 5.0, 5.0)
  assert_eq((clicks.val, seen), (1, 7))
  assert_eq(runs, after)
  // A write from outside gives it another chance.
  n.set(0)
  show(driver) |> ignore
  assert_true(runs > after)
  assert_eq(heard(faults), [EffectNeverEnds])
}

///|
test "each circle is reported once, and one effect of it is stopped" {
  let (driver, root, _, _) = contract_window()
  let faults = driver.record_faults()
  let sc = root.scope()
  let on = sc.signal(false)
  // Two effects that write each other's input.
  let a = sc.signal(0)
  let b = sc.signal(0)
  sc.effect(() => if on.get() { b.set(a.get() + 1) })
  sc.effect(() => if on.get() { a.set(b.get() + 1) })
  // One through a memo.
  let c = sc.signal(0)
  let next = sc.memo(() => c.get() + 1)
  sc.effect(() => if on.get() { c.set(next.get()) })
  // An innocent chain that the circle feeds.
  let line = effect_chain(sc, 90)
  sc.effect(() => line[0].set(a.get()))
  on.set(true)
  driver.graph().flush() |> ignore
  assert_eq(heard(faults), [EffectNeverEnds, EffectNeverEnds])
  assert_eq(driver.graph().pending_effects(), 0)
  assert_eq(line[90].peek(), a.peek())
}

///|
test "a stopped effect hears the next change, also through a memo" {
  let (driver, root, _, _) = contract_window()
  let faults = driver.record_faults()
  let sc = root.scope()
  let n = sc.signal(0)
  let odd = sc.memo(() => n.get() * 2 + 1)
  let limit = sc.signal(1_000_000)
  let mut seen = 0
  sc.effect(() => {
    seen = odd.get()
    if seen < limit.get() {
      n.set(n.peek() + 1)
    }
  })
  driver.graph().flush() |> ignore
  assert_eq(heard(faults), [EffectNeverEnds])
  limit.set(0)
  n.set(500)
  driver.graph().flush() |> ignore
  assert_eq(seen, 1001)
  n.set(501)
  driver.graph().flush() |> ignore
  assert_eq(seen, 1003)
  assert_eq(heard(faults), [])
}

///|
test "an effect that makes its own successor each time it runs is stopped" {
  let (driver, root, _, clicks) = contract_window()
  let faults = driver.record_faults()
  let sc = root.scope()
  let token = sc.signal(0)
  letrec add = () => {
    let mine = sc.child()
    let start = token.peek()
    mine.effect(() => {
      if token.get() != start {
        mine.dispose()
        add()
        token.set(token.peek() + 1)
      }
    })
  }
  add()
  token.set(1)
  driver.graph().flush() |> ignore
  assert_eq(heard(faults), [EffectNeverEnds])
  assert_eq(driver.graph().pending_effects(), 0)
  show(driver) |> ignore
  lclick_at(driver, 5.0, 5.0)
  assert_eq(clicks.val, 1)
}

///|
test "a line of boxes that follow each other is in place in one frame" {
  let (driver, root, _, _) = contract_window()
  let faults = driver.record_faults()
  let boxes = Array::makei(20, i => {
    let node = @signal.NodeHandle::box(
      root.scope(),
      driver.scene(),
      10UL + i.to_uint64(),
    )
    root.append(node) |> ignore
    node
  })
  let wide = root.scope().signal(80.0F)
  for i, node in boxes {
    let w = if i == 0 {
      () => wide.get()
    } else {
      let before = driver.watch_layout(boxes[i - 1])
      () => before().w
    }
    node.bind_layout(() => { ..canvas_box(w(), 4.0), flex_shrink: 0.0, })
  }
  let widths = () => {
    boxes.map(b => driver.scene().layout_rect(b.id()).unwrap().w)
  }
  assert_true(show(driver) is Staged(Accepted))
  assert_eq(widths(), Array::make(20, 80.0F))
  wide.set(50.0)
  assert_true(show(driver) is Staged(Accepted))
  assert_eq(widths(), Array::make(20, 50.0F))
  assert_eq(heard(faults), [])
  assert_false(driver.needs_frame())
}

///|
test "a refused frame is dropped, and the next one shows the newest state" {
  let (driver, root, port) = canvas_window()
  let sc = driver.root_scope()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(port)))
  let shows = [sc.signal(false), sc.signal(false)]
  let mut draws = 0
  let buttons = []
  for i in 0..<2 {
    @signal.show_in(sc, root, () => shows[i].get(), s => {
      let button = @signal.NodeHandle::box(
        s,
        driver.scene(),
        30UL + i.to_uint64(),
        layout=canvas_box(80.0, 24.0),
      )
      driver.register_action(button, 20 + i) |> ignore
      buttons.push(button)
      button
    })
  }
  assert_true(
    root.append(
      driver.canvas(
        sc,
        2UL,
        size => {
          draws += 1
          size.buffer()
        },
        layout=canvas_box(40.0, 20.0),
      ),
    ),
  )
  assert_true(canvas_frame(driver) is Staged(_))
  assert_eq((draws, port.upload_count()), (1, 1))
  let ax = driver.encode_ax_packet_v7(1U)
  shows[0].set(true)
  assert_true(canvas_frame(driver, answer=Retry) is Staged(_))
  assert_true(driver.staged_packet() is None)
  assert_true(driver.staged_ext_packet() is None)
  // Refused: neither a click nor a screen reader finds the new button.
  lclick(driver, buttons[0])
  assert_eq(invoked(driver), [])
  // No accepted tree to describe: the window keeps the one it has.
  assert_true(driver.encode_ax_packet_v7(1U) is None)
  // Refused twice with nothing written in between: it is staged again each time.
  assert_true(driver.needs_frame())
  assert_true(canvas_frame(driver, answer=Retry) is Staged(_))
  assert_true(driver.needs_frame())
  shows[1].set(true)
  assert_true(canvas_frame(driver) is Staged(_))
  buttons.each(button => lclick(driver, button))
  assert_eq(invoked(driver), [20, 21])
  canvas_frame(driver) |> ignore
  assert_true(driver.encode_ax_packet_v7(1U) is Some(next) && Some(next) != ax)
  assert_false(driver.needs_frame())
  assert_eq((draws, port.upload_count()), (1, 1))
}

///|
test "input, app code and signal writes that arrive inside submit land in order after it" {
  let (driver, root, _, clicks) = contract_window()
  let faults = driver.record_faults()
  let sc = root.scope()
  let value = sc.signal(0)
  let mut view = 0
  sc.effect(() => view = value.get())
  show(driver) |> ignore
  let events = []
  driver.scene().mark_dirty(@engine.dirty_paint)
  let outcome = show(driver, submit=_ => {
    value.set(1)
    lclick_at(driver, 5.0, 5.0)
    driver.push_app_input(sc, () => events.push("input saw \{view}")) |> ignore
    driver.invoke_app(() => {
      value.set(2)
      events.push("app saw \{view}")
    })
    events.push("submit saw \{view}, \{clicks.val} clicks")
    Accepted
  })
  assert_true(outcome is Staged(Accepted))
  assert_eq(events, ["submit saw 0, 0 clicks", "input saw 1", "app saw 1"])
  assert_eq((clicks.val, view), (1, 2))
  assert_eq(heard(faults), [])
}

///|
/// What a click, a key and a screen reader find must stay what the window shows when `change`
/// changes the tree directly inside `submit`.
fn check_change_in_submit(
  change : (@signal.SceneDriver, @signal.NodeHandle, @signal.NodeHandle) -> Unit,
) -> Unit raise {
  let (driver, root, button, _) = contract_window()
  let faults = driver.record_faults()
  let text = @signal.NodeHandle::text(
    button.scope(),
    driver.scene(),
    7UL,
    "Save",
  )
  assert_true(button.append(text))
  let chord = @engine.chord_char(@engine.mod_ctrl, 'k')
  root.bind_keymap(() => ([chord], [42U]), action=(3, 7)) |> ignore
  assert_true(show(driver) is Staged(Accepted))
  let first = driver.accepted_frames()
  let spoken = driver.encode_ax_packet_v7(1U)
  assert_true(spoken is Some(_))
  driver.scene().mark_dirty(@engine.dirty_paint)
  let outcome = show(driver, submit=_ => {
    change(driver, root, text)
    Accepted
  })
  assert_eq(outcome, Staged(NeedFull))
  assert_eq(heard(faults), [ChangedInSubmit])
  assert_eq(driver.accepted_frames(), first)
  let ax = driver.encode_ax_packet_v7(1U)
  assert_true(ax is None || ax == spoken)
  driver.push_key(@signal.KeyInput::chord(@engine.mod_ctrl, 'k')) |> ignore
  assert_eq(driver.take_actions(), [Command(42U, 3, 7)])
  // The change was made late, not lost.
  assert_true(driver.needs_frame())
  assert_true(show(driver) is Staged(Accepted))
  assert_eq(heard(faults), [])
  assert_false(driver.needs_frame())
}

///|
test "a tree changed inside submit counts as refused until it is drawn" {
  check_change_in_submit((_, _, text) => text.bind_text(() => "Delete"))
  check_change_in_submit((_, root, _) => {
    let chord = @engine.chord_char(@engine.mod_ctrl, 'k')
    root.bind_keymap(() => ([chord], [99U]), action=(3, 7)) |> ignore
  })
  check_change_in_submit((_, _, text) => text.scope().dispose())
  check_change_in_submit((driver, root, _) => {
    lbtn(driver, root.scope(), root, 9UL, 5) |> ignore
  })
}

///|
test "the same change in app code waits for the frame, which stays accepted" {
  let (driver, root, button, _) = contract_window()
  let faults = driver.record_faults()
  let mut there = true
  let outcome = show(driver, submit=_ => {
    driver.invoke_app(() => button.scope().dispose())
    there = driver.scene().children_ids(root.id()).length() == 1
    Accepted
  })
  assert_eq(outcome, Staged(Accepted))
  assert_true(there)
  assert_eq(driver.scene().children_ids(root.id()).length(), 0)
  assert_true(driver.needs_frame())
  assert_eq(heard(faults), [])
}

///|
test "a first picture bound inside submit is drawn by the next frame" {
  let (driver, root, _, _) = contract_window()
  let faults = driver.record_faults()
  let port = @engine.MockPixelPort::new()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(port)))
  assert_true(driver.frame_ext_hook() is None)
  let outcome = show(driver, submit=_ => {
    driver.bind_canvas(root, size => size.buffer())
    Accepted
  })
  // A binding draws nothing yet, so the tree is as the window took it.
  assert_true(outcome is Staged(_))
  heard(faults) |> ignore
  assert_true(driver.needs_frame() || driver.ext_needs_frame())
  assert_true(show(driver) is Staged(Accepted))
  assert_eq(port.upload_count(), 1)
  assert_false(driver.needs_frame() || driver.ext_needs_frame())
}

///|
test "a picture that goes inside submit keeps its surface until the frame after" {
  let (driver, root, _, _) = contract_window()
  let port = @engine.MockPixelPort::new()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(port)))
  let sc = root.scope().child()
  assert_true(
    root.append(
      driver.canvas(
        sc,
        5UL,
        size => size.buffer(),
        layout=canvas_box(50.0, 50.0),
      ),
    ),
  )
  let mut live = -1
  show(driver, submit=_ => {
    driver.invoke_app(() => sc.dispose())
    live = port.live_count()
    Accepted
  })
  |> ignore
  assert_eq(live, 1)
  show(driver) |> ignore
  assert_eq(port.live_count(), 0)
}

///|
test "a frame asked for from what a frame lands first is refused too" {
  let (driver, root, _, _) = contract_window()
  let faults = driver.record_faults()
  let on = root.scope().signal(false)
  let inner = []
  let ask = () => inner.push(show(driver))
  root.scope().effect(() => if on.get() { ask() })
  on.set(true)
  assert_true(show(driver) is Staged(Accepted))
  driver.scene().mark_dirty(@engine.dirty_paint)
  let outcome = show(driver, submit=_ => {
    driver.invoke_app(ask)
    Accepted
  })
  assert_true(outcome is Staged(Accepted))
  assert_eq(inner, [Unchanged, Unchanged])
  assert_eq(heard(faults), [FrameInsideFrame, FrameInsideFrame])
  assert_eq(driver.accepted_frames(), 2)
}

///|
test "what a record key changes is in the frame that reads the key" {
  let (driver, root, button, _) = contract_window()
  let red = root.scope().signal(false)
  button.bind_paint(() => {
    let bg = if red.get() {
      @nb.Color::rgb(255, 0, 0)
    } else {
      @nb.Color::rgb(0, 255, 0)
    }
    Some({ ..@engine.PaintStyle::default(), bg, })
  })
  assert_true(
    driver.bind_record_key(button, () => {
      driver.invoke_app(() => red.set_if_changed(true) |> ignore)
      Some(1UL)
    }),
  )
  let mut reds = 0
  let outcome = show(driver, submit=bytes => {
    let quads = (try! @engine.decode_packet(bytes)).quads
    reds = quads.filter(q => q.fill == @nb.Color::rgb(255, 0, 0)).length()
    Accepted
  })
  assert_true(outcome is Staged(Accepted))
  assert_eq(reds, 1)
  assert_false(driver.needs_frame())
}
