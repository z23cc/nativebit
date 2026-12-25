///|
test "settings before show, display removal, signal title and native readback" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let second = Ref(true)
  let title = Ref("")
  let reads = Ref(0)
  let tabs = []
  let materials = []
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
        14 => return v[0] == 25
        19 => return text == "Docs"
        20 => tabs.push(v[0].to_int())
        22 => materials.push((v[0], v[1], v[2], v[3], v[4], v[7]))
        15 => return v[0] == 0
        16 => state[11] = v[0]
        18 => {
          state[10] = v[0]
          state[11] = v[1]
          state[12] = v[2]
        }
        _ => return false
      }
      true
    },
  )
  defer group.finish()
  group.turn(m => {
    let id = m.open(one_text, settings=[
      OnDisplay(75U),
      TabGroup(Some("Docs")),
      Limits(min=Some(@nb.Size::new(320, 180)), max=None, aspect=Some(16.0 / 9)),
      Resizable(true),
      Zoomed(true),
    ])
    m.perform_menu_role(id, Standard(Copy))
    let unsupported = try {
      m.perform_menu_role(id, Standard(Services))
      false
    } catch {
      Unsupported => true
      e => raise e
    }
    assert_true(unsupported)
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
    m.configure(id, Taskbar(false))
    m.tab(id, MergeAll)
    m.tab(id, MoveToNewWindow)
    m.tab(id, Next)
    m.tab(id, Previous)
    assert_eq(tabs, [1, 2, 3, 4])
    let surface = @nb.Color::rgb(15, 23, 42)
    let rect = @nb.Rect::new(3, 4, 120, 300)
    let backdrop : @signal_desktop.WindowMaterial = {
      mac: Sidebar,
      windows: MicaAlt,
      dark: false,
      surface,
      region: Some(rect),
    }
    for
      bad in [
        @nb.Rect::new(0, 0, 0, 3),
        @nb.Rect::new(0, 0, 3, 0.0 / 0.0),
        @nb.Rect::new(1.0 / 0.0, 0, 3, 1),
      ] {
      let refused = try {
        m.configure(id, Material(Some({ ..backdrop, region: Some(bad), })))
        false
      } catch {
        InvalidSetting => true
        e => raise e
      }
      assert_true(refused)
    }
    let palette = scope.signal(false)
    let enabled = scope.signal(true)
    let active = m.bind_material(id, scope, () => {
      if enabled.get() {
        Some({ ..backdrop, dark: palette.get(), })
      } else {
        None
      }
    })
    graph.flush() |> ignore
    assert_true(active())
    palette.set(true)
    graph.flush() |> ignore
    enabled.set(false)
    graph.flush() |> ignore
    assert_false(active())
    assert_eq(materials, [
      (1, 4, 0, 0xff2a170fU.to_double(), 3, 300),
      (1, 4, 1, 0xff2a170fU.to_double(), 3, 300),
      (0, 0, 0, 0, 0, 0),
    ])
    m.configure(id, ExcludeFromCapture(true))
    assert_eq(state[11], 1.0)
    m.configure(id, ExcludeFromCapture(false))
    assert_eq(state[11], 0.0)
    m.configure(id, TrafficLightPosition(Some((14.0F, 12.0F))))
    assert_eq(state[10], 1.0)
    assert_eq(state[11], 14.0)
    assert_eq(state[12], 12.0)
    m.configure(id, TrafficLightPosition(None))
    assert_eq(state[10], 0.0)
    // The second screen is left of the primary. Anchor inside its work area.
    for icon in [@nb.Rect::new(-30, 0, 20, 20), @nb.Rect::new(-30, 780, 20, 20)] {
      let screen = m.displays().filter(d => d.bounds.intersect(icon) is Some(_))[0]
      let y = if icon.y < screen.work.y {
        icon.y + icon.h
      } else {
        icon.y - 250
      }
      m.configure(id, Restore(@nb.Rect::new(icon.x - 180, y, 360, 250)))
      assert_true(
        state[0] == -360 &&
        state[1] == y.to_double() &&
        state[2] == 360 &&
        state[3] == 250,
      )
    }
    m.configure(id, Restore(window().bounds))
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

///|
test "a service hold survives the last close, allows reopening and releases exactly once" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let arrivals = []
  let launch = @launch.Source::new(() => arrivals.pop().unwrap_or(""), [])
  let reopen = Ref(false)
  let stop = (launch.events().listen)(event => {
    if event is Reopen(false) {
      reopen.val = true
    }
  })
  defer stop()
  let waits = []
  let release = Ref(() => ())
  let polls = Ref(0)
  @signal_desktop.drive(
    m => {
      let audio = m.hold()
      release.val = m.hold()
      audio()
      audio()
      let id = m.open(one_text, primary=true)
      assert_true(m.close(id))
    },
    create=req => backend.create(req),
    cancel_quit=_ => (),
    ack=_ => (),
    poll=(ms, _) => {
      waits.push(ms)
      polls.val += 1
      assert_true(polls.val <= 3)
      if polls.val == 1 {
        arrivals.push("r")
      }
      batch([])
    },
    on_turn=m => {
      launch.drain()
      match polls.val {
        1 => {
          assert_true(reopen.val && m.ids().is_empty())
          m.open(one_text) |> ignore
        }
        2 => {
          assert_eq(m.ids(), [2U])
          assert_true(m.close(2U))
        }
        _ => (release.val)()
      }
    },
  )
  assert_eq(waits.length(), 3)
  assert_eq(waits[0], -1)
  assert_eq(waits[2], -1)
}

///|
test "explicit quit and native quit both win over outstanding holds" {
  for native in [false, true] {
    let backend = @signal_desktop.HeadlessWindows::new()
    let confirmed = []
    let polls = Ref(0)
    @signal_desktop.drive(
      m => m.hold() |> ignore,
      create=req => backend.create(req),
      cancel_quit=_ => (),
      ack=_ => (),
      confirm_quit=t => confirmed.push(t),
      poll=(_, _) => {
        polls.val += 1
        assert_eq(polls.val, 1)
        if native {
          batch([Command(AppQuitRequested(1UL))])
        } else {
          batch([])
        }
      },
      on_turn=m => {
        assert_false(native)
        assert_true(m.request_quit())
      },
    )
    assert_eq(confirmed, if native { [1UL] } else { [] })
  }
}

///|
test "front order comes from the host and quiet show precedes visibility" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let quiet = []
  let supported = Ref(true)
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=_ => (),
    window_port=(id, op, v, _) => {
      match op {
        30 => v[0] = 10 - id.to_double()
        31 => quiet.push(id)
        32 => v[0] = 1
        _ => return false
      }
      supported.val
    },
  )
  defer group.finish()
  group.turn(m => {
    let a = m.open(one_text)
    let b = m.open(one_text, activate=false)
    assert_eq(quiet, [b])
    assert_eq(m.front_to_back(), [b, a])
    assert_eq(m.caps_lock(), Some(true))
    supported.val = false
    assert_eq(m.caps_lock(), None)
    let unsupported = try {
      m.front_to_back() |> ignore
      false
    } catch {
      Unsupported => true
      e => raise e
    }
    assert_true(unsupported)
  })
}

///|
struct WrapBundle {
  driver : @signal.SceneDriver
  text : @signal.Signal[String]
}

///|
impl @runtime_abi.BundlePort for WrapBundle with fn load(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for WrapBundle with fn mount(self, _, _) {
  let d = self.driver
  let root = d
    .mount_root(1UL, layout={
      ..@engine.LayoutStyle::default(),
      direction: Column,
      pad_t: 10.0,
      pad_b: 10.0,
      pad_l: 10.0,
      pad_r: 10.0,
    })
    .unwrap()
  let t = @signal.NodeHandle::text(
    d.root_scope(),
    d.scene(),
    2UL,
    self.text.get(),
    style={ ..@engine.TextStyle::default(), wrap: true, font_size_pt: 14.0, },
  )
  root.append(t) |> ignore
  t.bind_text(() => self.text.get())
  0
}

///|
impl @runtime_abi.BundlePort for WrapBundle with fn dispatch(_, _, _, _) {
  0
}

///|
impl @runtime_abi.BundlePort for WrapBundle with fn flush(_) {
  0
}

///|
impl @runtime_abi.BundlePort for WrapBundle with fn drain(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for WrapBundle with fn dispose(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for WrapBundle with fn close(_) {
  0
}

///|
test "size_to_content fits wrapping text without looping and yields to user resize" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let resizes : Array[(Int32, Int32)] = []
  let state = FixedArray::make(14, 0.0)
  state[2] = 900
  state[3] = 600
  let mut pending_vp : (Int32, Int32)? = None
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=_ => (),
    window_port=(id, op, v, _) => {
      match op {
        0 => {
          if id > 0U {
            return false
          }
          v[2] = 1000
          v[3] = 800
          v[6] = 1000
          v[7] = 760
          v[8] = 1
          v[9] = 1
          v[10] = 1
        }
        1 =>
          for i in 0..<14 {
            v[i] = state[i]
          }
        6 =>
          for i in 0..<5 {
            state[i + 4] = v[i]
          }
        17 => {
          let w = v[0].to_int()
          let h = v[1].to_int()
          resizes.push((w, h))
          state[2] = v[0]
          state[3] = v[1]
          pending_vp = Some((w, h))
        }
        _ => return false
      }
      true
    },
  )
  defer group.finish()
  let text_sig : Ref[@signal.Signal[String]?] = Ref(None)
  let make_host = () => {
    let driver = @signal.SceneDriver::new(@signal.Graph::new())
    let s = driver.root_scope().signal("hi")
    text_sig.val = Some(s)
    let rt = @runtime_abi.RuntimeHost::new(
      driver,
      @runtime_abi.HostConfig::new(contract_version="t@1", platform="test"),
    )
    assert_eq(rt.load_static(WrapBundle::{ driver, text: s, }), 0)
    rt
  }
  fn deliver_vp(id : UInt32, w : Int32, h : Int32) -> Unit {
    group.dispatch(
      batch([Events(id, [Signal(0U, 0UL, ViewportChanged(w, h, 1.0F))])]),
      _ => (),
    )
  }
  group.turn(m => {
    let id = m.open(make_host, settings=[
      Limits(
        min=Some(@nb.Size::new(120, 60)),
        max=Some(@nb.Size::new(240, 300)),
        aspect=None,
      ),
      SizeToContent(true),
    ])
    // Short text at open is clamped to min (120, 60).
    assert_eq(resizes.length(), 1)
    assert_eq(resizes[0], (120, 60))
    if pending_vp is Some((w, h)) {
      pending_vp = None
      deliver_vp(id, w, h)
    }
    group.step_all()
    assert_eq(resizes.length(), 1)
    // Long wrapping paragraph grows within max_w=240 and settles in one resize.
    text_sig.val
    .unwrap()
    .set(
      "alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu nu xi omicron pi rho sigma tau",
    )
    group.step_all()
    assert_eq(resizes.length(), 2)
    let (w2, h2) = resizes[1]
    assert_true(w2 >= 120 && w2 <= 240 && h2 > 60 && h2 <= 300)
    if pending_vp is Some((w, h)) {
      pending_vp = None
      deliver_vp(id, w, h)
    }
    // Stepping repeatedly with wrapping text must not oscillate or resize again.
    for _ in 0..<4 {
      group.step_all()
    }
    assert_eq(resizes.length(), 2)
    // User resize wins from then on.
    deliver_vp(id, 320, 180)
    group.step_all()
    text_sig.val.unwrap().set("short again")
    group.step_all()
    assert_eq(resizes.length(), 2)
  })
}

///|
test "size_to_content ends wait when OS clamps response, then yields to user resize" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let resizes : Array[(Int32, Int32)] = []
  let state = FixedArray::make(14, 0.0)
  state[2] = 900
  state[3] = 600
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=_ => (),
    window_port=(id, op, v, _) => {
      match op {
        0 => {
          if id > 0U {
            return false
          }
          v[2] = 1000
          v[3] = 800
          v[6] = 1000
          v[7] = 760
          v[8] = 1
          v[9] = 1
          v[10] = 1
        }
        1 =>
          for i in 0..<14 {
            v[i] = state[i]
          }
        6 =>
          for i in 0..<5 {
            state[i + 4] = v[i]
          }
        17 => {
          resizes.push((v[0].to_int(), v[1].to_int()))
          state[2] = 100
          state[3] = 50
        }
        _ => return false
      }
      true
    },
  )
  defer group.finish()
  let text_sig : Ref[@signal.Signal[String]?] = Ref(None)
  let make_host = () => {
    let driver = @signal.SceneDriver::new(@signal.Graph::new())
    let s = driver.root_scope().signal("hi")
    text_sig.val = Some(s)
    let rt = @runtime_abi.RuntimeHost::new(
      driver,
      @runtime_abi.HostConfig::new(contract_version="t@1", platform="test"),
    )
    assert_eq(rt.load_static(WrapBundle::{ driver, text: s, }), 0)
    rt
  }
  fn deliver_vp(id : UInt32, w : Int32, h : Int32) -> Unit {
    group.dispatch(
      batch([Events(id, [Signal(0U, 0UL, ViewportChanged(w, h, 1.0F))])]),
      _ => (),
    )
  }
  group.turn(m => {
    let id = m.open(make_host, settings=[
      Limits(
        min=Some(@nb.Size::new(120, 60)),
        max=Some(@nb.Size::new(240, 300)),
        aspect=None,
      ),
      SizeToContent(true),
    ])
    assert_eq(resizes, [(120, 60)])
    // System answers with a smaller clamped size (100, 50) than requested.
    deliver_vp(id, 100, 50)
    group.step_all()
    assert_eq(resizes.length(), 1)
    // User then resizes to (320, 180): must end SizeToContent.
    deliver_vp(id, 320, 180)
    group.step_all()
    // Content change after user resize must not move the window.
    text_sig.val
    .unwrap()
    .set(
      "alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu nu xi",
    )
    group.step_all()
    assert_eq(resizes.length(), 1)
  })
}

///|
test "size_to_content ends wait when OS refuses to grow (same size), then yields to user resize" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let resizes : Array[(Int32, Int32)] = []
  let state = FixedArray::make(14, 0.0)
  state[2] = 120
  state[3] = 60
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=_ => (),
    window_port=(id, op, v, _) => {
      match op {
        0 => {
          if id > 0U {
            return false
          }
          v[2] = 1000
          v[3] = 800
          v[6] = 1000
          v[7] = 760
          v[8] = 1
          v[9] = 1
          v[10] = 1
        }
        1 =>
          for i in 0..<14 {
            v[i] = state[i]
          }
        6 =>
          for i in 0..<5 {
            state[i + 4] = v[i]
          }
        17 => resizes.push((v[0].to_int(), v[1].to_int()))
        _ => return false
      }
      true
    },
  )
  defer group.finish()
  let text_sig : Ref[@signal.Signal[String]?] = Ref(None)
  let make_host = () => {
    let driver = @signal.SceneDriver::new(@signal.Graph::new())
    let s = driver.root_scope().signal("hi")
    text_sig.val = Some(s)
    let rt = @runtime_abi.RuntimeHost::new(
      driver,
      @runtime_abi.HostConfig::new(contract_version="t@1", platform="test"),
    )
    assert_eq(rt.load_static(WrapBundle::{ driver, text: s, }), 0)
    rt
  }
  fn deliver_vp(id : UInt32, w : Int32, h : Int32) -> Unit {
    group.dispatch(
      batch([Events(id, [Signal(0U, 0UL, ViewportChanged(w, h, 1.0F))])]),
      _ => (),
    )
  }
  group.turn(m => {
    let id = m.open(make_host, width=120, height=60, settings=[
      Limits(
        min=Some(@nb.Size::new(120, 60)),
        max=Some(@nb.Size::new(240, 300)),
        aspect=None,
      ),
      SizeToContent(true),
    ])
    assert_eq(resizes.length(), 0)
    // Content grows -> requests larger size, but OS refuses and reports the same (120, 60).
    text_sig.val
    .unwrap()
    .set(
      "alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu nu xi",
    )
    group.step_all()
    assert_eq(resizes.length(), 1)
    deliver_vp(id, 120, 60)
    group.step_all()
    assert_eq(resizes.length(), 1)
    // User then resizes to (320, 180): wait must have ended so user resize wins.
    deliver_vp(id, 320, 180)
    group.step_all()
    text_sig.val.unwrap().set("short")
    group.step_all()
    assert_eq(resizes.length(), 1)
  })
}

///|
test "size_to_content survives fullscreen toggle and keeps Pct(50) wrapping text wrapped" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let resizes : Array[(Int32, Int32)] = []
  let state = FixedArray::make(14, 0.0)
  state[2] = 300
  state[3] = 200
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=_ => (),
    window_port=(id, op, v, _) => {
      match op {
        0 => {
          if id > 0U {
            return false
          }
          v[2] = 1000
          v[3] = 800
          v[6] = 1000
          v[7] = 760
          v[8] = 1
          v[9] = 1
          v[10] = 1
        }
        1 =>
          for i in 0..<14 {
            v[i] = state[i]
          }
        6 =>
          for i in 0..<5 {
            state[i + 4] = v[i]
          }
        17 => resizes.push((v[0].to_int(), v[1].to_int()))
        _ => return false
      }
      true
    },
  )
  defer group.finish()
  let text_sig : Ref[@signal.Signal[String]?] = Ref(None)
  let text_id : Ref[@engine.StableId?] = Ref(None)
  let make_host = () => {
    let driver = @signal.SceneDriver::new(@signal.Graph::new())
    let s = driver
      .root_scope()
      .signal("one two three four five six seven eight nine ten")
    text_sig.val = Some(s)
    let rt = @runtime_abi.RuntimeHost::new(
      driver,
      @runtime_abi.HostConfig::new(contract_version="t@1", platform="test"),
    )
    assert_eq(rt.load_static(PctWrapBundle::{ driver, text: s, text_id, }), 0)
    rt
  }
  fn deliver_vp(id : UInt32, w : Int32, h : Int32) -> Unit {
    group.dispatch(
      batch([Events(id, [Signal(0U, 0UL, ViewportChanged(w, h, 1.0F))])]),
      _ => (),
    )
  }
  group.turn(m => {
    let id = m.open(make_host, width=300, height=200, settings=[
      Limits(
        min=Some(@nb.Size::new(120, 60)),
        max=Some(@nb.Size::new(1000, 760)),
        aspect=None,
      ),
      SizeToContent(true),
    ])
    deliver_vp(id, 300, 200)
    group.step_all()
    group.step_all()
    let scene = m.host(id).unwrap().host().driver().scene()
    let shaped = scene.shaped_paragraph(text_id.val.unwrap()).unwrap()
    // Text must stay wrapped across multiple lines (~294.7 x 33.6), not unwrapped (~371.7 x 16.8).
    assert_true(shaped.width_pt <= 300.0F && shaped.height_pt > 20.0F)
    // Enter full screen (1000x800) and return to 300x200: must not disable SizeToContent.
    let before = resizes.length()
    state[10] = 1
    deliver_vp(id, 1000, 800)
    group.step_all()
    state[10] = 0
    deliver_vp(id, 300, 200)
    group.step_all()
    text_sig.val.unwrap().set("short")
    group.step_all()
    assert_true(resizes.length() > before)
  })
}

///|
struct PctWrapBundle {
  driver : @signal.SceneDriver
  text : @signal.Signal[String]
  text_id : Ref[@engine.StableId?]
}

///|
impl @runtime_abi.BundlePort for PctWrapBundle with fn load(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for PctWrapBundle with fn mount(self, _, _) {
  let d = self.driver
  let st = @engine.LayoutStyle::default()
  let root = d.mount_root(1UL, layout={ ..st, align_items: Start, }).unwrap()
  let card = @signal.NodeHandle::box(
    d.root_scope(),
    d.scene(),
    2UL,
    layout=st.with_w(Pct(50.0)),
  )
  let t = @signal.NodeHandle::text(
    d.root_scope(),
    d.scene(),
    3UL,
    self.text.get(),
    style={ ..@engine.TextStyle::default(), wrap: true, },
  )
  self.text_id.val = Some(t.id())
  card.append(t) |> ignore
  root.append(card) |> ignore
  t.bind_text(() => self.text.get())
  0
}

///|
impl @runtime_abi.BundlePort for PctWrapBundle with fn dispatch(_, _, _, _) {
  0
}

///|
impl @runtime_abi.BundlePort for PctWrapBundle with fn flush(_) {
  0
}

///|
impl @runtime_abi.BundlePort for PctWrapBundle with fn drain(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for PctWrapBundle with fn dispose(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for PctWrapBundle with fn close(_) {
  0
}
