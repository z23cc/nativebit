///|
fn space_key() -> @signal.KeyInput {
  @signal.KeyInput::key(@engine.vk_space, chars=" ")
}

///|
/// A focusable box for native key bindings.
fn key_box(
  d : @signal.SceneDriver,
  parent : @signal.NodeHandle,
  key : UInt64,
) -> @signal.NodeHandle raise {
  let box = @signal.NodeHandle::box(
    parent.scope(),
    d.scene(),
    key,
    layout=@engine.LayoutStyle::default().with_w(Pt(40.0)).with_h(Pt(20.0)),
  )
  assert_true(parent.append(box))
  d.scene().set_control_flags(box.id(), @engine.ctrl_focusable) |> ignore
  box
}

///|
fn at_frame(d : @signal.SceneDriver, now_ms : UInt64) -> Unit {
  d.set_frame_time(now_ms)
  lframe(d) |> ignore
}

///|
/// The page waits for a second key and a modal opens over it before any frame shows it.
fn wait_then_open() -> (ModalFixture, Array[UInt32]) raise {
  let f = press_fixture()
  lclick(f.d, f.main_btn)
  assert_eq(invoked(f.d), [10])
  let received = []
  f.d.continue_keys(f.d.root_scope(), chord => received.push(chord))
  f.d.invoke_app(() => f.open.set(true))
  assert_true(f.inner.val is Some(_))
  (f, received)
}

///|
test "no background continuation before the modal is shown" {
  let (f, received) = wait_then_open()
  assert_eq(received, [0U])
  assert_false(f.d.waiting_for_key())
  assert_eq(f.d.push_key(space_key()), L0)
  assert_eq((received, invoked(f.d)), ([0U], []))
}

///|
test "escape reaches the unpublished modal after a pending chord" {
  let (f, received) = wait_then_open()
  assert_eq(f.d.push_key(esc()), L3)
  assert_eq(received, [0U])
  assert_eq(f.dismissed, [Cancel])
}

///|
test "a wait the page started never comes back with it" {
  let (f, received) = wait_then_open()
  let d = f.d
  at_frame(d, 1UL)
  d.push_key(esc()) |> ignore
  at_frame(d, 2UL)
  assert_eq(d.push_key(space_key()), L2_5)
  for now in [500UL, 1_500UL, 3_000UL] {
    at_frame(d, now)
  }
  assert_eq((received, invoked(d)), ([0U], [10]))
}

///|
test "the second key of a wait in an open modal still arrives" {
  let f = press_fixture()
  let d = f.d
  f.open.set(true)
  at_frame(d, 1UL)
  let inner = f.inner.val.unwrap()
  let received = []
  let first = @engine.chord_char(@engine.mod_ctrl, 'k')
  assert_true(
    d.on_keys(d.root().unwrap(), () => [(first, () => received.push(0U))]),
  )
  // The host owns the button, so the binding is on a box in it.
  let wrap = key_box(d, inner, 0x502UL)
  assert_true(
    d.on_keys(wrap, () => {
      [(first, () => d.continue_keys(d.root_scope(), c => received.push(c)))]
    }),
  )
  at_frame(d, 2UL)
  assert_true(d.focus_id(wrap.id()))
  assert_eq(d.push_key(@signal.KeyInput::chord(@engine.mod_ctrl, 'k')), L3)
  assert_true(d.waiting_for_key())
  at_frame(d, 3UL)
  assert_eq(d.push_key(@signal.KeyInput::chord(0U, 'x')), L3)
  assert_eq(received, [@engine.chord_char(0U, 'x')])
  // And one that ends with the modal is told so, once.
  assert_eq(d.push_key(@signal.KeyInput::chord(@engine.mod_ctrl, 'k')), L3)
  d.invoke_app(() => f.open.set(false))
  assert_eq(received, [@engine.chord_char(0U, 'x'), 0U])
  assert_false(d.waiting_for_key())
}

///|
test "a timer that opens a modal in the frame of the timeout cancels, not finishes, the wait" {
  let f = press_fixture()
  let d = f.d
  let heard = []
  let first = @engine.chord_char(@engine.mod_ctrl, 'k')
  let box = key_box(d, d.root().unwrap(), 0x30UL)
  assert_true(
    d.on_keys(box, () => {
      [
        (
          first,
          () => {
            d.match_keys(d.root_scope(), first, (keys, settled) => {
              heard.push((keys.length(), settled))
              if settled {
                Some(keys.length())
              } else {
                None
              }
            })
          },
        ),
      ]
    }),
  )
  at_frame(d, 1UL)
  // First in line, so that it runs before the timeout of the wait.
  let opener = d.timer(d.root_scope(), () => f.open.set(true))
  assert_true(d.focus_id(box.id()))
  assert_eq(d.push_key(@signal.KeyInput::chord(@engine.mod_ctrl, 'k')), L3)
  assert_eq(heard, [(1, false)])
  opener.start(1000)
  at_frame(d, 2UL)
  at_frame(d, 1_100UL)
  assert_true(f.inner.val is Some(_))
  assert_eq(heard, [(1, false), (0, true)])
  // Without a modal the time is up as before.
  let g = press_fixture()
  let received = []
  g.d.continue_keys(g.d.root_scope(), c => received.push(c))
  at_frame(g.d, 1UL)
  at_frame(g.d, 1_100UL)
  assert_eq(received, [0U])
  assert_false(g.d.waiting_for_key())
}

///|
test "what a matched prefix opens keeps the rest of the keys from the page" {
  for opens in [false, true] {
    let f = press_fixture()
    let d = f.d
    let main = d.root().unwrap()
    let first = @engine.chord_char(@engine.mod_ctrl, 'k')
    let x = @engine.chord_char(0U, 'x')
    let mut page = 0
    assert_true(
      d.on_keys(main, () => {
        [
          (
            first,
            () => {
              d.match_keys(d.root_scope(), first, (keys, _) => {
                if keys.length() < 2 {
                  None
                } else {
                  // The first key is a command of its own.
                  if opens {
                    f.open.set(true)
                  }
                  Some(1)
                }
              })
            },
          ),
          (x, () => page += 1),
        ]
      }),
    )
    at_frame(d, 1UL)
    assert_eq(d.push_key(@signal.KeyInput::chord(@engine.mod_ctrl, 'k')), L3)
    assert_eq(d.push_key(@signal.KeyInput::chord(0U, 'x')), L3)
    assert_eq(page, if opens { 0 } else { 1 })
    assert_eq(d.pending_input(), 0)
  }
}

///|
test "a wait that its own cancellation starts is not lost with the old one" {
  let f = press_fixture()
  let d = f.d
  let heard : Array[String] = []
  d.continue_keys(d.root_scope(), _ => {
    heard.push("old")
    d.continue_keys(d.root_scope(), c => heard.push("again \{c == 0U}"))
  })
  // Taken over from outside: the old one hears it once and starts anew.
  d.push_window_focus(false)
  d.push_window_focus(true)
  assert_eq(heard, ["old"])
  assert_true(d.waiting_for_key())
  // The timeout of the one that ended does not reach the one that waits.
  d.push_key(@signal.KeyInput::chord(0U, 'x')) |> ignore
  assert_eq(heard, ["old", "again false"])
  assert_false(d.waiting_for_key())
  at_frame(d, 1UL)
  at_frame(d, 1_500UL)
  assert_eq(heard, ["old", "again false"])
}

///|
test "a wait that starts over under a modal ends without a turn that never ends" {
  let f = press_fixture()
  let d = f.d
  let faults = d.record_faults()
  let mut heard = 0
  let again : Ref[() -> Unit] = Ref(() => ())
  again.val = () => {
    d.continue_keys(d.root_scope(), _ => {
      heard += 1
      (again.val)()
    })
  }
  (again.val)()
  d.invoke_app(() => f.open.set(true))
  assert_eq(d.push_key(space_key()), L0)
  assert_eq(d.push_key(esc()), L3)
  assert_eq(f.dismissed, [Cancel])
  assert_true(heard >= 1 && heard < 10)
  assert_eq(faults.length(), 0)
}

///|
test "a wait of a root that was replaced ends and is told so once" {
  let f = press_fixture()
  let d = f.d
  let received = []
  d.continue_keys(d.root_scope(), c => received.push(c))
  let main = d.mount_layered_root_in(d.root_scope().child(), 9UL).unwrap()
  let mut page = 0
  let x = @engine.chord_char(0U, 'x')
  assert_true(d.on_keys(main, () => [(x, () => page += 1)]))
  at_frame(d, 1UL)
  assert_eq(received, [0U])
  assert_eq(d.push_key(@signal.KeyInput::chord(0U, 'x')), L3)
  assert_eq((page, received), (1, [0U]))
  at_frame(d, 1_500UL)
  assert_eq(received, [0U])
}
