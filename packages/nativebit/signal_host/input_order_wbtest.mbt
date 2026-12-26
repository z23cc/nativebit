///|
test "H: a cut and paste during submit share a batch and flush the cut on Retry" {
  let (mac, win, field, first, _) = mac_two_fields()
  let session = focus_first(mac, win, first)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let driver = mac.host().driver()
  let cmd = key => mac_key(session, key, mods=@engine.mod_meta)
  mac.handle_events([typed(session, 1UL, "X")])
  win.answer = Retry
  retry_with_input(mac, win.during, shaper, () => {
    win.clipboard = "OLD"
    mac.handle_events([cmd("a"), cmd("x"), cmd("v")])
    assert_true(driver.pending_input() > 0)
    assert_eq(win.clipboard, "OLD")
  })
  assert_eq((field.text(), win.clipboard), ("X", "X"))
  win.answer = Accepted
  assert_eq(mac.step(shaper), 0)
  assert_eq((field.text(), win.clipboard), ("X", "X"))
  assert_false(driver.has_pending_action(a => a is ClipboardWrite(_)))
  win.clipboard = "NEW"
  mac.handle_events([cmd("v")])
  assert_eq(mac.step(shaper), 0)
  assert_eq((field.text(), win.clipboard), ("XNEW", "NEW"))
}

///|
test "H: a queued cut stays local to its batch once a newer batch has read the clipboard" {
  let (mac, win, field, first, _) = mac_two_fields()
  let session = focus_first(mac, win, first)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let driver = mac.host().driver()
  let cmd = key => mac_key(session, key, mods=@engine.mod_meta)
  mac.handle_events([typed(session, 1UL, "X")])
  win.answer = Retry
  retry_with_input(mac, win.during, shaper, () => {
    win.clipboard = "OLD"
    mac.handle_events([cmd("a"), cmd("x"), cmd("v")])
    win.clipboard = "1"
    mac.handle_events([cmd("v")])
    win.clipboard = "2"
    mac.handle_events([cmd("v")])
    assert_eq(field.text(), "X")
    // The clipboard can change again before the queued events run.
    win.clipboard = "NEW"
  })
  assert_eq((field.text(), win.clipboard), ("X12", "NEW"))
  win.answer = Accepted
  assert_eq(mac.step(shaper), 0)
  assert_eq((field.text(), win.clipboard), ("X12", "NEW"))
  assert_false(driver.has_pending_action(a => a is ClipboardWrite(_)))
}

///|
test "H: Tab routes the next unmodified shortcut to the button in the same poll" {
  let (sig, win, field, button, shaper) = ime_fixture()
  let driver = sig.host().driver()
  let targets = []
  assert_true(
    driver.on_keys(driver.root().unwrap(), () => {
      [
        (
          @engine.chord_char(0U, 'g'),
          () => targets.push(driver.scene().focused_id()),
        ),
      ]
    }),
  )
  settle_ime(sig, shaper)
  let session = win.models.last().unwrap().1
  sig.handle_events([
    Key(1U, 0UL, @engine.vk_tab, 0U, Down, false, false, session, 0UL, "", [
      Selector(@engine.sel_insert_tab),
    ]),
    mac_key(session, "g"),
  ])
  settle_ime(sig, shaper)
  assert_eq(targets, [button.id()])
  assert_eq(field.text(), "")
  sig.handle_events([mac_key(0U, "g")])
  settle_ime(sig, shaper)
  assert_eq(targets, [button.id(), button.id()])
  assert_eq(field.text(), "")
}

///|
test "H: a stamped bare key names a field shortcut while the unstamped key types" {
  let (sig, win, field, _, shaper) = ime_fixture()
  let driver = sig.host().driver()
  let mut hits = 0
  assert_true(
    driver.on_keys(driver.root().unwrap(), () => {
      [(@engine.chord_char(0U, 'g'), () => hits += 1)]
    }),
  )
  settle_ime(sig, shaper)
  let session = win.models.last().unwrap().1
  assert_true(session > 0U)
  sig.handle_events([mac_key(session, "x"), mac_key(session, "g")])
  settle_ime(sig, shaper)
  assert_eq((hits, field.text()), (1, ""))
  sig.handle_events([mac_key(0U, "g")])
  settle_ime(sig, shaper)
  assert_eq((hits, field.text()), (1, "g"))
}

///|
test "H: repeated queued edits advance the window's confirmed sequence only on delivery" {
  let (sig, win, field, _, shaper) = ime_fixture()
  let session = win.models.last().unwrap().1
  sig.handle_events([typed(session, 1UL, "A")])
  settle_ime(sig, shaper)
  assert_eq(win.models.last().unwrap(), (true, session, 1UL, "A", 1))
  win.answer = Retry
  sig.handle_events([typed(session, 2UL, "B")])
  retry_with_input(sig, win.during, shaper, () => {
    sig.handle_events([typed(session, 3UL, "C")])
    sig.handle_events([typed(session, 3UL, "C")])
    assert_eq(field.text(), "AB")
    for model in win.models {
      assert_true(model.2 < 3UL)
    }
  })
  assert_eq(field.text(), "ABC")
  win.answer = Accepted
  assert_eq(sig.step(shaper), 0)
  settle_ime(sig, shaper)
  assert_eq(field.text(), "ABC")
  assert_eq(win.models.last().unwrap(), (true, session, 3UL, "ABC", 3))
}
