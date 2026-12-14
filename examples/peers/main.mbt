///|
priv struct Counter {
  left : Bool
  received : Int32
  pending : Int32
}

///|
priv enum Msg {
  Send
  Sent
  Receive(Int32)
}

///|
fn update(state : Counter, msg : Msg) -> Counter {
  match msg {
    Send => { ..state, pending: state.pending + 1, }
    Sent => { ..state, pending: 0, }
    Receive(n) => { ..state, received: state.received + n, }
  }
}

///|
fn view(state : Counter) -> @element.Element[Msg] {
  let theme = if state.left {
    @base.Theme::light()
  } else {
    @base.Theme::dark()
  }
  let label = if state.left { "Send +1 to B" } else { "Send +1 to A" }
  @element.div()
  .w(Pct(100.0))
  .h(Pct(100.0))
  .bg(theme.bg_surface)
  .align_items(Center)
  .justify_content(Center)
  .gap(12.0)
  .child(@element.text("RECEIVED", size_pt=12.0, color=theme.text_muted))
  .child(
    @element.text(
      state.received.to_string(),
      size_pt=52.0,
      color=theme.text_primary,
    ),
  )
  .child(@base.button(label, Send, theme, 1UL, primary=true))
}

///|
fn open_counter(
  manager : @host.WindowManager[Counter, Msg],
  left : Bool,
) -> UInt32 raise {
  manager.open(
    { left, received: 0, pending: 0, },
    title=if left { "Counter A" } else { "Counter B" },
    width=if left { 500 } else { 320 },
    height=if left { 320 } else { 240 },
  )
}

///|
fn route(manager : @host.WindowManager[Counter, Msg]) -> Unit raise {
  for id in manager.ids() {
    guard manager.state(id) is Some(state) && state.pending > 0 else {
      continue
    }
    let other = match manager.ids().filter(other => other != id).last() {
      Some(peer) => peer
      None => open_counter(manager, !state.left)
    }
    if manager.post(other, Receive(state.pending)) {
      ignore(manager.post(id, Sent))
    }
  }
}

///|
fn main {
  let app : @element.App[Counter, Msg] = { update, view, on_host: _ => None, }
  let smoke = @env.args().contains("--smoke")
  @host.run_windows(
    app,
    fn(manager) raise {
      let a = open_counter(manager, true)
      let b = open_counter(manager, false)
      if smoke {
        assert_true(manager.post(a, Send))
        route(manager)
        assert_eq(manager.state(b).unwrap().received, 1)
        assert_true(manager.close(a))
        assert_true(manager.post(b, Send))
        route(manager)
        let c = manager.ids().last().unwrap()
        assert_true(c != a && c != b)
        assert_eq(manager.state(c).unwrap().received, 1)
        assert_false(manager.post(a, Send))
        assert_true(manager.close(b))
        assert_true(manager.close(c))
      }
    },
    on_turn=route,
  ) catch {
    err => {
      println(@debug.to_string(err))
      @env.exit(1)
    }
  }
  if smoke {
    println("NATIVEBIT_PEERS_PASS")
  }
}
