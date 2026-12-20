///|
/// Regression tests for multi-window primary-close cascade voting:
/// closing the primary window must ask every guarded window's close guard (main, peers, and
/// AuxPanels) without short-circuiting; any single veto keeps every window open; unanimous
/// consent closes AuxPanels and peers together with the main window.

///|
test "main-close cascade vote asks every guarded window, any veto keeps all open, unanimous closes all" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let cancelled : Array[UInt64] = []
  let confirmed : Array[UInt64] = []
  let group = headless_group(backend, cancelled~, confirmed~)

  let asked : Array[String] = []
  let torn : Array[String] = []
  let main_ok = Ref(false)
  let main_aux_ok = Ref(true)
  let peer_ok = Ref(true)
  let peer_aux_ok = Ref(true)

  let mut main_id = 0U
  let mut main_aux_id = 0U
  let mut unguarded_aux_id = 0U
  let mut peer_id = 0U
  let mut peer_aux_id = 0U
  group.turn(m => {
    main_id = m.open(
      one_text,
      primary=true,
      on_close=() => {
        asked.push("main")
        main_ok.val
      },
      on_close_done=() => torn.push("main"),
    )
    main_aux_id = m.open(
      one_text,
      role=AuxPanel(main_id),
      on_close=() => {
        asked.push("main_aux")
        main_aux_ok.val
      },
      on_close_done=() => torn.push("main_aux"),
    )
    unguarded_aux_id = m.open(one_text, role=AuxPanel(main_id), on_close_done=() => {
      torn.push("unguarded_aux")
    })
    peer_id = m.open(
      one_text,
      role=Peer,
      on_close=() => {
        asked.push("peer")
        peer_ok.val
      },
      on_close_done=() => torn.push("peer"),
    )
    peer_aux_id = m.open(
      one_text,
      role=AuxPanel(peer_id),
      on_close=() => {
        asked.push("peer_aux")
        peer_aux_ok.val
      },
      on_close_done=() => torn.push("peer_aux"),
    )
  })
  let all_ids = [main_id, main_aux_id, unguarded_aux_id, peer_id, peer_aux_id]
  assert_eq(group.ids(), all_ids)

  let close_main = () => {
    group.dispatch(
      batch([Events(main_id, [Signal(main_id, 0UL, CloseRequested)])]),
      _ => (),
    )
  }

  // Round 1: main vetoes -> every guarded window is still asked (no short-circuit), all 5 stay open.
  close_main()
  assert_eq(asked, ["main", "main_aux", "peer", "peer_aux"])
  assert_eq(group.quit_state(), Idle)
  assert_eq(group.ids(), all_ids)
  assert_eq(torn, [])

  // Round 2: main's AuxPanel vetoes -> every guarded window asked, all 5 stay open.
  asked.clear()
  main_ok.val = true
  main_aux_ok.val = false
  close_main()
  assert_eq(asked, ["main", "main_aux", "peer", "peer_aux"])
  assert_eq(group.quit_state(), Idle)
  assert_eq(group.ids(), all_ids)
  assert_eq(torn, [])

  // Round 3: peer vetoes -> every guarded window asked, all 5 stay open.
  asked.clear()
  main_aux_ok.val = true
  peer_ok.val = false
  close_main()
  assert_eq(asked, ["main", "main_aux", "peer", "peer_aux"])
  assert_eq(group.quit_state(), Idle)
  assert_eq(group.ids(), all_ids)
  assert_eq(torn, [])

  // Round 4: peer's AuxPanel vetoes -> every guarded window asked, all 5 stay open.
  asked.clear()
  peer_ok.val = true
  peer_aux_ok.val = false
  close_main()
  assert_eq(asked, ["main", "main_aux", "peer", "peer_aux"])
  assert_eq(group.quit_state(), Idle)
  assert_eq(group.ids(), all_ids)
  assert_eq(torn, [])
  for wid in all_ids {
    assert_false(backend.window(wid).unwrap().destroyed())
  }

  // Round 5: unanimous consent -> all 4 guarded windows asked, all 5 windows (AuxPanels, peer,
  // and main) cascade-close together with panels torn down before their owners.
  asked.clear()
  peer_aux_ok.val = true
  close_main()
  assert_eq(asked, ["main", "main_aux", "peer", "peer_aux"])
  assert_eq(group.ids(), [])
  group.flush()
  for wid in all_ids {
    assert_true(backend.window(wid).unwrap().destroyed())
  }
  // Descending teardown: peer's AuxPanel before peer, main's AuxPanels before main.
  assert_eq(torn, ["peer_aux", "peer", "unguarded_aux", "main_aux", "main"])
  group.finish()
  assert_eq(cancelled, [])
  assert_eq(confirmed, [])
}

///|
test "main-close cascade vote waits for in-flight AuxPanel before voting, then respects veto and consent" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let group = headless_group(backend)
  let asked : Array[String] = []
  let aux_ok = Ref(false)

  let mut main_id = 0U
  let mut peer_id = 0U
  let mut aux_id = 0U
  group.turn(m => {
    main_id = m.open(one_text, primary=true, on_close=() => {
      asked.push("main")
      true
    })
    peer_id = m.open(one_text, role=Peer, on_close=() => {
      asked.push("peer")
      true
    })
    aux_id = m.open(one_text, role=AuxPanel(peer_id), on_close=() => {
      asked.push("aux")
      aux_ok.val
    })
  })

  // Hold aux_id in flight so primary CloseRequested enters a pending vote until aux settles.
  hold_frame(group, backend, aux_id)
  group.dispatch(
    batch([Events(main_id, [Signal(main_id, 0UL, CloseRequested)])]),
    _ => (),
  )
  assert_eq(group.quit_state(), Pending(0UL))
  assert_eq(asked, [])

  // Settle aux_id -> vote runs across all three; aux vetoes -> all windows stay open.
  backend.window(aux_id).unwrap().set_answer(Accepted)
  group.step_all()
  group.advance()
  assert_eq(asked, ["main", "peer", "aux"])
  assert_eq(group.quit_state(), Idle)
  assert_eq(group.ids(), [main_id, peer_id, aux_id])

  // Flip aux to consent and close main again -> unanimous consent closes all three.
  asked.clear()
  aux_ok.val = true
  group.dispatch(
    batch([Events(main_id, [Signal(main_id, 0UL, CloseRequested)])]),
    _ => (),
  )
  assert_eq(asked, ["main", "peer", "aux"])
  assert_eq(group.ids(), [])
  group.flush()
  assert_true(backend.window(main_id).unwrap().destroyed())
  assert_true(backend.window(peer_id).unwrap().destroyed())
  assert_true(backend.window(aux_id).unwrap().destroyed())
  group.finish()
}
