///|
test "independent windows, reactive position and replacing behind a forward branch" {
  let g = @signal.Graph::new()
  let sc = @signal.Scope::root(g)
  let h = @history.memory(sc, initial="/orders/42?view=2#row")
  let peer = @history.memory(sc)
  let seen = []
  let flush = () => g.flush() |> ignore
  sc.effect(() => seen.push(h.current()))
  flush()
  h.back(parent="/orders")
  flush()
  assert_true(h.push("/items"))
  flush()
  h.back(parent="/orders")
  flush()
  assert_true(h.replace("/other"))
  flush()
  h.forward()
  flush()
  h.back()
  flush()
  assert_true(h.push("/new"))
  h.forward()
  flush()
  assert_eq(seen, [
    "/orders/42?view=2#row", "/orders", "/items", "/orders", "/other", "/items",
    "/other", "/new",
  ])
  assert_eq(peer.current(), "/")
  sc.dispose()
  assert_false(h.replace("/dead"))
  assert_false(h.push("/late"))
  h.back()
  assert_eq(seen.length(), 8)
}

///|
test "history rejects unsafe locations before dispatch" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  let h = @history.memory(sc, initial="file:///tmp/a")
  assert_true(h.push("/a:b?q=https://host#fragment"))
  for
    s in [
      "", "https://host/a", "//other", "/\\evil", "/a\\b", "javascript:alert(1)",
      "data:a", "/x\r", "/\u0000", "/a/../b", "/%2E./a", "relative",
    ] {
    assert_false(h.push(s))
    assert_false(h.replace(s))
    h.back(parent=s)
    assert_eq(h.current(), "/a:b?q=https://host#fragment")
  }
  h.back()
  assert_eq(h.current(), "/")
}

///|
test "a window keeps at most 1000 entries, including the current one" {
  let h = @history.memory(@signal.Scope::root(@signal.Graph::new()))
  for i in 1..<1003 {
    assert_true(h.push("/\{i}"))
  }
  for _ in 0..<1005 {
    h.back()
  }
  assert_eq(h.current(), "/3")
  h.forward()
  assert_eq(h.current(), "/4")
}

///|
test "protocol launch supersedes restored position, later events push, files still reach the app" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  let cold = @history.memory(sc, initial="/restored")
  let entries = ["uweb+notes:/new", "f/tmp/a"]
  let events = @launch.Source::new(
    () => if entries.is_empty() { "" } else { entries.remove(0) },
    ["web+notes"],
  )
  let log = []
  cold.launch(events.events(), a => {
    log.push(a)
    match a {
      Url(value) if value.has_prefix("web+notes:") =>
        Some(value[10:].to_owned())
      _ => None
    }
  })
  assert_eq(cold.current(), "/new")
  assert_true(log == [Url("web+notes:/new"), Files(["/tmp/a"])])
  cold.back()
  assert_eq(cold.current(), "/new")
  entries.push("uweb+notes:/late")
  events.drain()
  assert_eq(cold.current(), "/late")
  cold.back()
  assert_eq(cold.current(), "/new")
  let peer = @history.memory(sc, initial="/restored")
  peer.launch(@launch.absent(), e => {
    log.push(e)
    None
  })
  assert_true(log.last() is Some(Url("/restored")))
  sc.dispose()
  entries.push("uweb+notes:/dead")
  events.drain()
  assert_eq(log.length(), 4)
}

///|
test "close and quit only ask while dirty" {
  let mut dirty = false
  let mut calls = 0
  let leave = @history.Leave::new(() => dirty, () => {
    calls += 1
    calls > 1
  })
  assert_true(leave.allow())
  dirty = true
  assert_false(leave.allow())
  assert_true(leave.allow())
  dirty = false
  assert_true(leave.allow())
  assert_eq(calls, 2)
}

///|
test "nav_stack goes to the parent of a cold link, preserves the root and can move forward after back" {
  let d = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=400,
    viewport_h=400,
  )
  let root = d
    .mount_layered_root(
      1UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(400)).with_h(Pt(400)),
    )
    .unwrap()
  let sc = root.scope()
  let ui = @widgets.Ui::new(d, sc)
  let h = @history.memory(sc, initial="/orders/42")
  let disposed = []
  ui.nav_stack(
    sc,
    root,
    3UL,
    () => if h.current() == "/orders" { [1UL] } else { [1UL, 2UL] },
    _ => h.back(parent="/orders"),
    id => "Page \{id}",
    (s, node, id) => {
      s.on_cleanup(() => disposed.push(id))
      ui.button(s, node, 100UL + id, () => "Action", () => ()) |> ignore
    },
  )
  |> ignore
  let shaper = @engine.DeterministicMetricsShaper::new()
  let frame = () => d.frame(shaper) |> ignore
  for i in 0..<2 {
    frame()
    assert_true(d.focus_id(d.scene().find_unique_by_key(102UL)))
    frame()
    d.push_key(@signal.KeyInput::key(@engine.vk_left, mods=@engine.mod_alt))
    |> ignore
    frame()
    assert_eq(h.current(), "/orders")
    if i == 0 {
      assert_true(h.push("/orders/42"))
    }
  }
  assert_eq(disposed, [2UL, 2UL])
  h.forward()
  frame()
  assert_eq(h.current(), "/orders/42")
  assert_true(d.focus_id(d.scene().find_unique_by_key(102UL)))
}
