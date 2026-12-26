///|
fn mounted_entry() -> SignalWebEntry[@runtime_abi.RuntimeHost] raise {
  let host = @runtime_abi.RuntimeHost::new(
    @signal.SceneDriver::new(@signal.Graph::new()),
    @runtime_abi.HostConfig::new(contract_version="c@1", platform="web"),
  )
  let templates =
    #|{"version":1,"contract_version":"c@1","templates":[{"id":"row","row_height_pt":20,"slots":[]}]}
  assert_eq(host.load(NoBundle::{ }, templates), 0)
  assert_eq(host.mount(), 0)
  let entry = SignalWebEntry::new((h : @runtime_abi.RuntimeHost) => h)
  entry.web = Some(SignalWebDriver::new(host))
  entry.app = Some(host)
  entry
}

///|
test "Signal entry requires the NBAX v7 capability before replacing a session" {
  let entry = mounted_entry()
  let host = entry.app().unwrap()
  let web = entry.web.unwrap()
  for index in -1..<=6 {
    let version = if index == 4 { 7 } else { @web.protocol_version(index) }
    assert_eq(entry.protocol_version(index), version)
  }
  let all = 65536
  // Calling init itself would link the browser's submit imports into moonrun.
  assert_eq(entry.check_init(all), 0)
  entry.in_init = true
  assert_eq(entry.check_init(all), -1)
  entry.in_init = false
  web.in_step = true
  assert_eq(entry.check_init(0), -1)
  web.in_step = false
  let incomplete = [
    0,
    2048,
    2048 | 4096,
    2048 | 4096 | 8192,
    2048 | 4096 | 8192 | 16384,
    63488,
  ]
  for caps in incomplete {
    assert_eq(entry.check_init(caps), 4)
    assert_true(physical_equal(entry.app().unwrap(), host))
    assert_true(physical_equal(entry.web.unwrap(), web))
    assert_true(host.state() is Mounted)
  }
  assert_eq(host.close(), 0)
}

///|
test "Signal entry reports Web stats and settles input on return from submit" {
  let entry = mounted_entry()
  let host = entry.app().unwrap()
  let web = entry.web.unwrap()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_false(web.driver().is_in_frame())
  let mut inside = false
  let mut handled = false
  assert_true(
    host.flush(shaper, submit=_ => {
      let driver = web.driver()
      driver.push_app_input(driver.root_scope(), () => handled = true) |> ignore
      inside = driver.is_in_frame() && !handled
      Retry
    })
    is Frame(Staged(Retry)),
  )
  assert_true(inside)
  assert_true(handled)
  assert_false(web.driver().is_in_frame())
  assert_true(host.flush(shaper) is Frame(Staged(Accepted)))
  assert_false(web.driver().is_in_frame())

  // Simulate the web driver's accepted count without a page submit import.
  web.accepted_frames = 7
  entry.font_ready()
  assert_true(web.shaper.apply_pending_font_bump(false))
  let scene = host.driver().scene()
  let packet = entry.encode_ax(host.driver()).unwrap()
  assert_eq(entry.stat(0), 7)
  assert_eq(entry.stat(1), 2)
  assert_eq(entry.stat(2), web.stat(2))
  assert_eq(entry.stat(3), packet.rev.reinterpret_as_int())
  assert_eq(entry.stat(11), packet.bytes.length())
  assert_eq(entry.stat(12), host.driver().ime_session().reinterpret_as_int())
  assert_eq(entry.stat(18), scene.live_node_count())
  assert_eq(entry.stat(19), scene.layout_count())
  assert_eq(entry.stat(21), scene.layout_work().0.to_int())
  assert_eq(entry.stat(22), scene.layout_work().1.to_int())
  assert_eq(entry.stat(23), 1)
  assert_eq(entry.stat(7), 0)
  assert_eq(entry.stat(999), 0)
  assert_eq(host.close(), 0)
}

///|
test "Signal entry translates pointer phases and routes AX by the published id" {
  let entry = mounted_entry()
  let host = entry.app().unwrap()
  let driver = host.driver()
  let root = driver.root().unwrap()
  let scope = root.scope()
  let layout = @engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(24.0))
  let button = @signal.NodeHandle::box(scope, driver.scene(), 41UL, layout~)
  assert_true(root.append(button))
  let mut presses = 0
  assert_true(driver.on_action(button, () => presses = presses + 1))
  assert_true(driver.set_ax_role(button, Some(Button)))
  let text = @signal.TextBuffer::new(scope)
  let _ = driver.mount_text_field(scope, root, 42UL, text, layout~).unwrap()
  entry.web.unwrap().clock = Some(() => 5.0)
  let times = []
  driver.on_drag(button, e => if e.phase is Down { times.push(e.press.time_ns) })
  |> ignore
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(host.flush(shaper) is Frame(Staged(Accepted)))

  entry.push_pointer(50.0, 10.0, 0, 0, 8, 17)
  assert_eq(presses, 0)
  entry.push_pointer(50.0, 10.0, 2, 0, 8, 17)
  assert_eq(presses, 1)
  // A press knows when it was made, for double clicks.
  assert_eq(times, [5_000_000UL])
  host.flush(shaper) |> ignore
  let packet = @host.decode_nbax_v7(driver.encode_ax_packet_v7(37U).unwrap()).unwrap()
  // A tree the page no longer shows names nothing.
  let button = packet.nodes.iter().find_first(n => n.role is Button).unwrap()
  entry.push_ax_action(
    1,
    38,
    button.packed_id.to_int(),
    (button.packed_id >> 32).to_int(),
    "",
  )
  assert_eq(presses, 1)
  for node in packet.nodes {
    let lo = node.packed_id.to_int()
    let hi = (node.packed_id >> 32).to_int()
    match node.role {
      Button => entry.push_ax_action(1, 37, lo, hi, "")
      TextField => entry.push_ax_action(3, 37, lo, hi, "Hello")
      _ => ()
    }
  }
  assert_eq(presses, 2)
  assert_eq(text.text(), "Hello")
  assert_eq(host.close(), 0)
}
