///|
test "settings before show, display removal, signal title and native readback" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let second = Ref(true)
  let title = Ref("")
  let reads = Ref(0)
  let state = FixedArray::make(13, 0.0)
  state[2] = 400
  state[3] = 300
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=_ => (),
    window_port=(id, op, v, text) => {
      match op {
        0 => {
          if id > 1U || (id == 1U && !second.val) {
            return false
          }
          let x = if id == 0U { 0.0 } else { -1000.0 }
          v[0] = x
          v[2] = 1000
          v[3] = 800
          v[4] = x
          v[5] = 20
          v[6] = 1000
          v[7] = 760
          v[8] = if id == 0U { 42 } else { 75 }
          v[9] = 2
          v[10] = if id == 0U { 1 } else { 0 }
        }
        1 => {
          reads.val += 1
          for i in 0..<13 {
            v[i] = state[i]
          }
        }
        2 => title.val = text
        5 =>
          for i in 0..<4 {
            state[i] = v[i]
          }
        6 =>
          for i in 0..<5 {
            state[i + 4] = v[i]
          }
        7..<=10 => state[op + 2] = v[0]
        _ => return false
      }
      true
    },
  )
  defer group.finish()
  group.turn(m => {
    let id = m.open(one_text, settings=[
      OnDisplay(75U),
      Limits(min=Some(@nb.Size::new(320, 180)), max=None, aspect=Some(16.0 / 9)),
      Resizable(true),
      Zoomed(true),
    ])
    let graph = @signal.Graph::new()
    let scope = @signal.Scope::root(graph)
    let displays = m.watch_displays(scope)
    let window = m.watch_window(id, scope)
    let doc = scope.signal("draft")
    scope.effect(() => m.configure(id, Title(doc.get())) catch { _ => () })
    graph.flush() |> ignore
    assert_eq(title.val, "draft")
    doc.set("你好.txt")
    graph.flush() |> ignore
    assert_eq(title.val, "你好.txt")
    assert_true(window().bounds == @nb.Rect::new(-700, 250, 400, 300))
    assert_true(window().min == Some(@nb.Size::new(320, 180)))
    assert_true(
      window().aspect == Some(16.0 / 9) && window().resizable && window().zoomed,
    )
    displays().clear()
    assert_eq(displays().length(), 2)
    second.val = false
    m.configure(id, Restore(window().bounds))
    state[12] = 0
    group.step_all()
    assert_eq(displays().length(), 1)
    assert_true(
      !window().zoomed && window().bounds == @nb.Rect::new(300, 250, 400, 300),
    )
    m.configure(id, Restore(@nb.Rect::new(900, 700, 2000, 500)))
    group.step_all()
    assert_true(window().bounds == @nb.Rect::new(0, 280, 1000, 500))
    for
      bad in [
        @signal_desktop.WindowSetting::Limits(
          min=None,
          max=None,
          aspect=Some(0.0 / 0.0),
        ),
        Limits(
          min=Some(@nb.Size::new(400, 300)),
          max=Some(@nb.Size::new(550, 400)),
          aspect=Some(2),
        ),
        Restore(@nb.Rect::new(1.0 / 0.0, 0, 10, 10)),
      ] {
      let invalid = try {
        m.configure(id, bad)
        false
      } catch {
        InvalidSetting => true
        _ => false
      }
      assert_true(invalid)
    }
    let missing = try {
      m.configure(id, OnDisplay(75U))
      false
    } catch {
      MissingDisplay => true
      _ => false
    }
    assert_true(missing)
    scope.dispose()
    let n = reads.val
    group.step_all()
    assert_eq(reads.val, n)
  })
}

///|
test "opening with an unsupported option releases the hidden native window" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let group = headless_group(backend)
  defer group.finish()
  group.turn(m => {
    let refused = try {
      m.open(one_text, settings=[Edited(true)]) |> ignore
      false
    } catch {
      @signal_desktop.Unsupported => true
      e => raise e
    }
    assert_true(refused)
    assert_eq(group.live_count(), 0)
    let w = backend.window(1U).unwrap()
    assert_true(!w.shown() && w.destroyed())
  })
}
