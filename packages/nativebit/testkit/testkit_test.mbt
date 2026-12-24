///|
/// A small todo view, built the way an app author builds one, shared by
/// the tests below.
fn todo_view(
  ui : @widgets.Ui,
  sc : @signal.Scope,
  root : @signal.NodeHandle,
) -> Unit {
  let items : @signal.Signal[Array[String]] = sc.signal([])
  let buffer = @signal.TextBuffer::new(sc)
  let page = ui.surface(sc, root, layout={
    ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pct(100.0)),
    direction: Column,
    gap: 8.0,
    pad_t: 12.0,
    pad_l: 12.0,
    pad_r: 12.0,
  })
  let input = ui.text_input(sc, page, 10UL, buffer, label="New todo")
  ui.driver.set_test_name(input, "new-todo") |> ignore
  ui.button(sc, page, 11UL, () => "Add", () => {
    let text = buffer.text()
    if !text.is_empty() {
      items.update(xs => xs.copy()..push(text))
      buffer.set_text("") |> ignore
    }
  })
  |> ignore
  let list = ui.surface(sc, page, layout={
    ..@engine.LayoutStyle::default(),
    direction: Column,
    gap: 4.0,
  })
  @signal.for_each_in(
    sc,
    list,
    () => {
      let keys : Array[UInt64] = []
      for i in 0..<items.get().length() {
        keys.push(100UL + i.to_uint64())
      }
      keys
    },
    (s, key) => {
      let index = (key - 100UL).to_int()
      ui.text(
        s,
        list,
        () => items.peek()[index],
        size=13.0,
        color=p => p.text_muted,
        key~,
      )
    },
  )
  ui.text(sc, page, () => "\{items.get().length()} items", size=12.0, color=p => {
    p.text_muted
  })
  |> ignore
}

///|
test "adds a todo" {
  let app = @testkit.open(todo_view)
  app.type_into(Name("new-todo"), "Buy milk")
  assert_true(app.texts().contains("Buy milk"))
  app.press(Role(Button, "Add"))
  app.wait_for(Text("Buy milk"))
  assert_eq(app.text_of(Text("1 items")), "1 items")
  assert_eq(app.count(Text("Buy milk")), 1)
  assert_eq(app.value_of(Name("new-todo")), "")
  app.close()
}

///|
test "a step that finds nothing says what is on the screen" {
  let app = @testkit.open(todo_view)
  let mut message = ""
  app.press(Role(Button, "Missing")) catch {
    e => message = "\{e}"
  }
  assert_true(message.contains("expected exactly one match"))
  assert_true(message.contains("Add"))
  app.close()
}

///|
test "two matches fail the step and name the count" {
  let app = @testkit.open((ui, sc, root) => {
    let page = ui.surface(sc, root, layout={
      ..@engine.LayoutStyle::default().with_w(Pct(100.0)),
      direction: Column,
    })
    ui.button(sc, page, 20UL, () => "Same", () => ()) |> ignore
    ui.button(sc, page, 21UL, () => "Same", () => ()) |> ignore
  })
  let mut message = ""
  app.press(Role(Button, "Same")) catch {
    e => message = "\{e}"
  }
  assert_true(message.contains("found 2"))
  app.close()
}

///|
test "close disposes the app scopes" {
  let app = @testkit.open((ui, sc, root) => {
    ui.button(sc, root, 60UL, () => "Once", () => ()) |> ignore
  })
  let graph = app.driver().graph()
  let before = graph.live_scopes()
  app.close()
  assert_true(graph.live_scopes() < before)
}

///|
test "work counts move with a press and not with a read" {
  let app = @testkit.open(todo_view)
  let before = app.work()
  let again = app.work()
  assert_eq(again.frames, before.frames)
  app.press(Role(Button, "Add"))
  assert_true(app.work().frames > before.frames)
  assert_true(app.work().nodes > 0)
  app.close()
}

///|
test "run_for and wait_for move the manual clock, never real time" {
  let app = @testkit.open(todo_view)
  app.run_for(64)
  app.skip(1000)
  app.wait_gone(Text("Never there"), limit_ms=32)
  app.close()
}

///|
test "fake links record what the app asked to open" {
  let fake = @testkit.fake_links()
  let opened = fake.opened()
  assert_eq(opened.length(), 0)
}

///|
test "two live nodes with one name fail the step with found 2" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let root = driver.mount_layered_root(1UL).unwrap()
  let sc = root.scope()
  let ui = @widgets.Ui::new(driver, sc)
  let first = ui.button(sc, root, 70UL, () => "First", () => ())
  let second = ui.button(sc, root, 71UL, () => "Second", () => ())
  driver.set_test_name(first, "dup") |> ignore
  driver.set_test_name(second, "dup") |> ignore
  let app = @testkit.App::from_driver(driver)
  let mut message = ""
  app.press(Name("dup")) catch {
    e => message = "\{e}"
  }
  assert_true(message.contains("found 2"))
  app.close()
}

///|
test "set_dark fails for an app from a driver, with a message" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  driver.mount_layered_root(1UL).unwrap() |> ignore
  let app = @testkit.App::from_driver(driver)
  let mut message = ""
  app.set_dark(true) catch {
    e => message = "\{e}"
  }
  assert_true(message.contains("set_dark only works for apps opened with open"))
  app.close()
}

///|
test "fake http answers a route and records an unmatched request" {
  let fake = @testkit.fake_http([("GET", "https://x.test/todos", 200, "[]")])
  let port = fake.port()
  assert_true(
    port.start(1, @http.Call::new(@http.Method::get(), "https://x.test/todos"))
    is Ok(_),
  )
  assert_true(port.poll() is Some(_))
  port.ack(1)
  assert_true(port.poll() is Some(_))
  assert_true(
    port.start(2, @http.Call::new(@http.Method::get(), "https://x.test/nope"))
    is Ok(_),
  )
  assert_eq(fake.requests().length(), 2)
  let mut message = ""
  fake.assert_matched() catch {
    e => message = "\{e}"
  }
  assert_true(message.contains("without a route"))
}

///|
fn todos_view(
  ui : @widgets.Ui,
  sc : @signal.Scope,
  root : @signal.NodeHandle,
  port : @http.Port,
) -> Unit {
  let count = sc.signal(-1)
  let work = @signal_work.FrameWork::install(ui.driver).unwrap()
  let send = port.bind(work, sc).unwrap()
  let body : Ref[String] = Ref("")
  send(sc, @http.Call::new(@http.Method::get(), "https://x.test/todos"), update => {
    match update {
      Data(_, Chunk(bytes)) =>
        body.val = body.val + (@utf8.decode(bytes) catch { _ => "" })
      End(Ok(_)) => count.set(if body.val == "[]" { 0 } else { 1 })
      _ => ()
    }
  })
  |> ignore
  let page = ui.surface(sc, root, layout={
    ..@engine.LayoutStyle::default().with_w(Pct(100.0)),
    pad_t: 12.0,
    pad_l: 12.0,
  })
  ui.text(sc, page, () => "\{count.get()} items", size=13.0, color=p => {
    p.text_muted
  })
  |> ignore
}

///|
test "fake http answers an app through its port" {
  let fake = @testkit.fake_http([("GET", "https://x.test/todos", 200, "[]")])
  let app = @testkit.open((ui, sc, root) => {
    todos_view(ui, sc, root, fake.port())
  })
  app.wait_for(Text("0 items"))
  fake.assert_matched()
  app.close()
}

///|
test "fake http fails assert_matched when a route is missing" {
  let fake = @testkit.fake_http([])
  let app = @testkit.open((ui, sc, root) => {
    todos_view(ui, sc, root, fake.port())
  })
  app.run_for(64)
  let mut message = ""
  fake.assert_matched() catch {
    e => message = "\{e}"
  }
  assert_true(message.contains("without a route"), msg=message)
  app.close()
}
