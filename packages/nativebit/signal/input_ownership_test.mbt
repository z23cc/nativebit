///|
test "a reactive engine keymap alone publishes a new command" {
  let (_, d) = sig_driver()
  let main = d.mount_root(1UL).unwrap()
  let sc = main.scope()
  let cmd = sc.signal(1U)
  let chord = @engine.chord_char(@engine.mod_meta, 'k')
  assert_true(d.scene().set_action(main.id(), 0, 147))
  sc.effect(() => {
    d.scene().set_keymap(main.id(), [chord], [cmd.get()]) |> ignore
  })
  lframe(d) |> ignore
  let before = d.scene().resolve_keymap_dispatch(chord) is Command(_, _, _, 1U)
  cmd.set(2U)
  let owed = d.needs_frame()
  let skip = lframe(d) is Unchanged
  let old = d.scene().resolve_keymap_dispatch(chord) is Command(_, _, _, 1U)
  let new_cmd = d.scene().resolve_keymap_dispatch(chord) is Command(_, _, _, 2U)
  d.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'k')) |> ignore
  let actions = d.take_actions()
  assert_eq((before, owed), (true, true))
  assert_eq(
    (skip, old, new_cmd, actions == [Command(2U, 0, 147)]),
    (false, false, true, true),
  )
}

///|
test "a root mounted during layer release prevents the old build from running again" {
  let (d, main) = layered()
  let s = d.root_scope()
  let want = s.signal(true)
  let mut builds = 0
  let mut stale = false
  let mut mutated = false
  assert_true(
    d.show_layer(
      s,
      () => want.get(),
      @signal.LayerSpec::new(20UL, exit_phase=true),
      (i, _) => {
        builds += 1
        if builds == 1 {
          i.on_cleanup(() => d.mount_root(99UL) |> ignore)
        } else {
          stale = i.is_disposed()
          mutated = d.show_layer(s, () => true, @signal.LayerSpec::new(100UL), (
            _,
            _,
          ) => ())
        }
      },
    ),
  )
  lframe(d) |> ignore
  d.invoke_app(() => want.set(false))
  d.invoke_app(() => want.set(true))
  lframe(d) |> ignore
  let key = d.root().unwrap().key()
  let added = d.scene().find_by_key(100UL).is_present()
  assert_eq((main.is_alive(), key), (false, 99UL))
  assert_eq((builds, stale, mutated, added), (1, false, false, false))
}

///|
test "a drag control gets active only inside" {
  let (d, main) = layered()
  let btn = lbtn(d, main.scope(), main, 10UL, 10)
  assert_true(d.on_drag(btn, _ => ()))
  lframe(d) |> ignore
  d.push_pointer(5.0, 5.0, Down, seq_id=2U)
  let @engine.StateMask(m1) = d.scene().node_state_mask(btn.id())
  let hover = d.scene().hovered_id()
  d.push_pointer(300.0, 200.0, Move, seq_id=2U)
  assert_eq(d.scene().hovered_id(), hover)
  assert_eq(d.scene().captured_pointer(), btn.id())
  let @engine.StateMask(m2) = d.scene().node_state_mask(btn.id())
  d.push_pointer(5.0, 5.0, Move, seq_id=2U)
  let @engine.StateMask(back) = d.scene().node_state_mask(btn.id())
  assert_true((back & @engine.state_active) != 0U)
  d.push_pointer(300.0, 200.0, Up, seq_id=2U)
  assert_eq(
    ((m1 & @engine.state_active) != 0U, (m2 & @engine.state_active) != 0U),
    (true, false),
  )
  assert_false(d.scene().captured_pointer().is_present())
}

///|
test "a wait owned by main is cancelled once before its scope goes" {
  let (_, d) = sig_driver()
  let main = d.mount_root(1UL).unwrap()
  d.set_frame_time(1UL)
  lframe(d) |> ignore
  let mut heard = 0
  d.continue_keys(main.scope(), c => if c == 0U { heard += 1 })
  let waiting = d.waiting_for_key()
  d.set_frame_time(2UL)
  lframe(d) |> ignore
  d.mount_root(2UL) |> ignore
  let heard_now = heard
  d.set_frame_time(2001UL)
  lframe(d) |> ignore
  assert_true(waiting)
  assert_eq((heard_now, heard), (1, 1))
}

///|
test "a keymap remains due after Retry, clears and ignores equivalent bindings" {
  let (d, main) = layered()
  let scene = d.scene()
  let id = main.id()
  let chord = @engine.chord_char(@engine.mod_meta, 'k')
  assert_true(scene.set_action(id, 0, 147))
  assert_true(scene.set_keymap(id, [chord], [1U]))
  assert_true(lframe(d) is Staged(Accepted))
  assert_true(scene.set_keymap(id, [chord], [2U]))
  assert_true(d.needs_frame())
  assert_true(lframe(d, submit=_ => Retry) is Staged(Retry))
  assert_true(scene.resolve_keymap_dispatch(chord) is Command(_, _, _, 1U))
  assert_true(d.needs_frame())
  assert_true(lframe(d) is Staged(Accepted))
  assert_true(scene.resolve_keymap_dispatch(chord) is Command(_, _, _, 2U))
  scene.set_keymap(id, [0U, chord], [99U, 2U]) |> ignore
  assert_false(d.needs_frame())
  assert_true(lframe(d) is Unchanged)
  assert_true(scene.set_keymap(id, [], []))
  assert_true(lframe(d) is Staged(Accepted))
  assert_false(scene.resolve_keymap_dispatch(chord) is Command(_, _, _, _))
}

///|
test "a cancelled sequence may replace main before the outer mount finishes" {
  let (d, main) = layered()
  lframe(d) |> ignore
  let mut cancelled = 0
  let mut live = false
  d.match_keys(main.scope(), 1U, (keys, done) => {
    if keys.is_empty() && done {
      cancelled += 1
      live = !main.scope().is_disposed()
      d.mount_root(3UL) |> ignore
    }
    None
  })
  let outer = d.mount_root(2UL)
  at_frame(d, 2001UL)
  assert_eq(
    (cancelled, live, outer is None, d.root().unwrap().key()),
    (1, true, true, 3UL),
  )
}

///|
test "refused keymap work sleeps until a new binding or scope change" {
  let (d, main) = layered()
  let scene = d.scene()
  let id = main.id()
  let chord = @engine.chord_char(@engine.mod_meta, 'k')
  assert_true(scene.set_action(id, 0, 147))
  assert_true(scene.set_keymap(id, [chord], [1U]))
  assert_true(lframe(d) is Staged(Accepted))
  scene.mark_dirty(@engine.dirty_paint)
  assert_true(scene.set_keymap(id, [chord], [2U]))
  assert_true(
    lframe(d, submit=_ => UnsupportedFeature) is Staged(UnsupportedFeature),
  )
  assert_false(d.needs_frame())
  assert_true(scene.set_keymap(id, [chord], [3U]))
  assert_true(d.needs_frame())
  assert_true(lframe(d) is Staged(Accepted))
  assert_true(scene.resolve_keymap_dispatch(chord) is Command(_, _, _, 3U))
  assert_true(scene.set_focus_scope(id, @engine.scope_dismissible))
  assert_true(d.needs_frame())
  assert_true(lframe(d) is Staged(Accepted))
  assert_false(d.needs_frame())
}

///|
test "the disposal of a wait owner runs no dead application code" {
  let (d, main) = layered()
  lframe(d) |> ignore
  let mut heard = false
  d.continue_keys(main.scope(), _ => heard = true)
  main.scope().dispose()
  assert_false(d.waiting_for_key())
  assert_false(heard)
}

///|
test "replacement in submit cancels while the owner is live" {
  let (d, main) = layered()
  let errors = d.record_faults()
  let received = []
  d.continue_keys(main.scope(), c => {
    received.push((c, main.scope().is_disposed()))
  })
  lframe(d, submit=_ => {
    d.mount_root(4UL) |> ignore
    Accepted
  })
  |> ignore
  at_frame(d, 2001UL)
  assert_eq(received, [(0U, false)])
  assert_true(!errors.is_empty())
}

///|
test "disposing main still cancels a wait owned by the driver" {
  let (d, main) = layered()
  let received = []
  d.continue_keys(d.root_scope(), c => received.push(c))
  main.scope().dispose()
  at_frame(d, 1UL)
  at_frame(d, 2001UL)
  assert_eq(received, [0U])
}

///|
test "replacement from a cancellation may start a fresh wait" {
  let (d, main) = layered()
  let btn = lbtn(d, main.scope(), main, 44UL, 44)
  at_frame(d, 1UL)
  assert_true(d.focus_id(btn.id()))
  let received = []
  d.continue_keys(main.scope(), c => {
    received.push(c)
    if d.mount_root(3UL) is Some(next) {
      d.continue_keys(next.scope(), key => received.push(key))
    }
  })
  assert_true(d.mount_root(2UL) is None)
  at_frame(d, 3UL)
  assert_true(d.waiting_for_key())
  d.push_pointer(20.0, 20.0, Move)
  assert_true(d.waiting_for_key())
  d.push_key(@signal.KeyInput::chord(0U, 'x')) |> ignore
  assert_eq(received, [0U, @engine.chord_char(0U, 'x')])
}
