///|
test "panic SceneDriver::new rejects a Graph that already has a driver" {
  let graph = @signal.Graph::new()
  let _first = @signal.SceneDriver::new(graph)
  let _second = @signal.SceneDriver::new(graph)
}

///|
test "panic frame rejects a driver with a FrameExtHook installed" {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=200.0,
    viewport_h=100.0,
  )
  ignore(driver.mount_root(1UL).unwrap())
  assert_true(driver.set_frame_ext(Some(@signal.FrameExtHook::new())))
  let shaper = @engine.DeterministicMetricsShaper::new()
  ignore(driver.frame(shaper))
}

///|
test "hiding during submit preserves the last accepted actions and exposure restages" {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=200.0,
    viewport_h=100.0,
  )
  let root = driver.mount_root(1UL).unwrap()
  let buffer = @signal.TextBuffer::new(root.scope(), initial="")
  let _ = driver
    .mount_text_field(
      root.scope(),
      root,
      10UL,
      buffer,
      layout=@engine.LayoutStyle::default().with_w(Pt(160.0)).with_h(Pt(30.0)),
    )
    .unwrap()
  let shaper = @engine.DeterministicMetricsShaper::new()

  // Frame 1 accepted; focus the text field.
  assert_true(driver.frame(shaper) is Staged(Accepted))
  assert_eq(driver.accepted_frames(), 1)
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  assert_true(driver.frame(shaper) is Staged(Accepted))
  assert_eq(driver.accepted_frames(), 2)

  // A button first seen in the refused packet must not become clickable.
  let clicked = Ref(0)
  let child = root.scope().child()
  let doomed = @signal.NodeHandle::text(child, driver.scene(), 21UL, "doomed")
  ignore(root.append(doomed))
  let btn = @signal.NodeHandle::box(
    root.scope(),
    driver.scene(),
    20UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(40.0)).with_h(Pt(20.0)),
  )
  ignore(root.append(btn))
  assert_true(driver.register_action(btn, 77))
  let result = driver.frame(shaper, submit=bytes => {
    try! assert_true(driver.is_in_frame())
    try! assert_eq(driver.staged_packet(), Some(bytes))
    driver.push_host_key(
      Window,
      0U,
      0U,
      session=driver.ime_session(),
      seq=1UL,
      chars="a",
      interps=[InsertText(-1, 0, "a")],
    )
    try! assert_eq(driver.pending_input(), 1)
    try! assert_eq(buffer.text(), "")
    driver.set_occluded(true)
    Retry
  })
  assert_true(result is Staged(Retry))
  assert_false(driver.is_in_frame())
  child.dispose()
  assert_eq(driver.accepted_frames(), 2)
  let dropped = driver.staged_packet() is None
  assert_false(driver.scene().is_valid(doomed.id()))
  assert_eq(driver.pending_input(), 0)
  assert_eq(buffer.text(), "a")

  // The unaccepted action from frame 3 was NOT promoted into accepted actions.
  let rect = driver.scene().abs_rect(btn.id()).unwrap()
  driver.push_pointer(rect.x + 5.0, rect.y + 5.0, Down, now_ns=10UL)
  driver.push_pointer(rect.x + 5.0, rect.y + 5.0, Up, now_ns=11UL)
  for a in driver.take_actions() {
    if a is Invoke(77, _, _) {
      clicked.val += 1
    }
  }
  assert_eq(clicked.val, 0)

  // While hidden, no packet is staged.
  assert_eq(driver.frame(shaper), Unchanged)
  let hidden_empty = driver.staged_packet() is None

  // Exposure owes a fresh frame.
  driver.set_occluded(false)
  assert_true(driver.needs_frame())
  assert_true(driver.frame(shaper) is Staged(Accepted))
  assert_eq(driver.staged_frames(), 4)
  assert_eq(driver.accepted_frames(), 3)
  assert_false(driver.is_in_frame())
  assert_true(dropped && hidden_empty)
}

///|
test "FrameExtHook lifecycle: order, after_layout cap, needs_frame, re-encode, on_submit timing, hide and teardown" {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=240.0,
    viewport_h=120.0,
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  let events : Array[String] = []
  let need = Ref(true)

  // Before root is mounted, ext_needs_frame is false even when hook asks for a frame.
  let hook0 = @signal.FrameExtHook::new(needs_frame=() => need.val, teardown=() => {
    events.push("teardown:0")
  })
  assert_true(driver.set_frame_ext(Some(hook0)))
  assert_true(driver.frame_ext_hook() is Some(_))
  assert_false(driver.ext_needs_frame())

  let root = driver.mount_root(1UL).unwrap()
  assert_true(driver.ext_needs_frame())

  // Replacing a hook while Idle tears down the previous hook first.
  let after_mode = Ref(0) // 0 = false, 1 = rerun once with signal write, 2 = always true (cap at 2)
  let after_calls = Ref(0)
  let encode_calls = Ref(0)
  let use_ext_encode = Ref(true)
  let live_gen = Ref(10U)
  let sig = root.scope().signal("init")
  let effect_seen : Array[String] = []
  root.scope().effect(() => effect_seen.push(sig.get()))

  let buffer = @signal.TextBuffer::new(root.scope(), initial="")
  let _ = driver
    .mount_text_field(
      root.scope(),
      root,
      30UL,
      buffer,
      layout=@engine.LayoutStyle::default().with_w(Pt(180.0)).with_h(Pt(30.0)),
    )
    .unwrap()

  let on_submit_snapshots : Array[(String, Int32, Bool, Int32, String)] = []
  let custom_base : FixedArray[Byte] = [b'B', b'A', b'S', b'E']
  let custom_sidecar : FixedArray[Byte] = [b'S', b'I', b'D', b'E']

  let hook1 = @signal.FrameExtHook::new(
    before_layout=_ => events.push("before_layout"),
    after_layout=_ => {
      after_calls.val += 1
      events.push("after_layout")
      if after_mode.val == 1 {
        if after_calls.val == 1 {
          sig.set("from_after_layout")
          true
        } else {
          // Effect queued by the 1st after_layout already flushed before the 2nd call.
          events.push(
            "after_layout_saw:" + effect_seen[effect_seen.length() - 1],
          )
          false
        }
      } else if after_mode.val == 2 {
        true
      } else {
        false
      }
    },
    needs_frame=() => need.val,
    encode=(w, h, scale, clear) => {
      encode_calls.val += 1
      events.push("encode")
      if use_ext_encode.val {
        let base = driver.scene().encode(w, h, scale, clear) catch {
            _ => custom_base
          }
        Some(
          @signal.StagedExtPacket::new(
            base,
            sidecar=custom_sidecar,
            required_caps=0x5U,
            metrics_gen=live_gen.val,
          ),
        )
      } else {
        None
      }
    },
    on_submit=res => {
      let tag = match res {
        Accepted => "Accepted"
        Retry => "Retry"
        NeedFull => "NeedFull"
        NeedReshape => "NeedReshape"
        NeedIconRefresh => "NeedIconRefresh"
        UnsupportedFeature => "UnsupportedFeature"
      }
      events.push("on_submit:" + tag)
      on_submit_snapshots.push(
        (
          tag,
          driver.accepted_frames(),
          driver.is_in_frame(),
          driver.pending_input(),
          buffer.text(),
        ),
      )
    },
    teardown=() => events.push("teardown:1"),
  )

  assert_true(driver.set_frame_ext(Some(hook1)))
  assert_eq(events, ["teardown:0"])
  events.clear()

  // 1. frame_ext runs before_layout -> after_layout (with rerun) -> encode -> on_submit(Accepted).
  after_mode.val = 1
  after_calls.val = 0
  assert_true(driver.frame_ext(shaper) is Staged(Accepted))
  assert_eq(events, [
    "before_layout", "after_layout", "after_layout", "after_layout_saw:from_after_layout",
    "encode", "on_submit:Accepted",
  ])
  assert_eq(after_calls.val, 2)
  assert_eq(encode_calls.val, 1)
  guard driver.staged_ext_packet() is Some(p1) else {
    fail("expected StagedExtPacket")
  }
  assert_eq(driver.staged_packet(), Some(p1.base))
  assert_true(p1.base.length() > 0)
  assert_eq(p1.sidecar, Some(custom_sidecar))
  assert_eq(p1.required_caps, 0x5U)
  assert_eq(p1.metrics_gen, 10U)

  // Focus the field so on_submit can observe input before replay.
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  after_mode.val = 0
  need.val = false
  assert_true(driver.frame_ext(shaper) is Staged(Accepted))

  // 2. Clean scene with needs_frame=false skips as Unchanged; needs_frame=true stages.
  assert_false(driver.ext_needs_frame())
  assert_eq(driver.frame_ext(shaper), Unchanged)
  need.val = true
  assert_true(driver.ext_needs_frame())

  // 3. after_layout always returning true is capped at 2 calls per pass.
  after_mode.val = 2
  after_calls.val = 0
  live_gen.val = 42U
  let encode_before = encode_calls.val
  on_submit_snapshots.clear()
  let refused = driver.frame_ext(shaper, submit=bytes => {
    try! assert_eq(after_calls.val, 2)
    try! assert_eq(encode_calls.val, encode_before + 1)
    let packet = driver.staged_ext_packet().unwrap()
    try! assert_eq(packet.base, bytes)
    try! assert_eq(packet.metrics_gen, 42U)
    try! assert_eq(packet.sidecar, Some(custom_sidecar))
    // The answer belongs to the hook that encoded the packet.
    events.clear()
    try! assert_false(driver.set_frame_ext(None))
    try! assert_true(driver.frame_ext_hook() is Some(_))
    try! assert_eq(events, [])
    Retry
  })
  assert_true(refused is Staged(Retry))
  assert_eq(events, ["on_submit:Retry"])
  assert_eq(on_submit_snapshots, [("Retry", 2, true, 0, "")])
  let dropped = driver.staged_ext_packet() is None &&
    driver.staged_packet() is None

  // A new encode samples current metrics. Promotion precedes on_submit and replay follows it.
  live_gen.val = 99U
  on_submit_snapshots.clear()
  let accepted = driver.frame_ext(shaper, submit=_ => {
    try! assert_eq(encode_calls.val, encode_before + 2)
    let packet = driver.staged_ext_packet().unwrap()
    try! assert_eq(packet.metrics_gen, 99U)
    try! assert_eq(packet.sidecar, Some(custom_sidecar))
    driver.push_host_key(
      Window,
      0U,
      0U,
      session=driver.ime_session(),
      seq=1UL,
      chars="z",
      interps=[InsertText(-1, 0, "z")],
    )
    try! assert_eq(driver.pending_input(), 1)
    Accepted
  })
  assert_true(accepted is Staged(Accepted))
  assert_eq(on_submit_snapshots, [("Accepted", 3, true, 1, "")])
  assert_false(driver.is_in_frame())
  assert_eq(driver.pending_input(), 0)
  assert_eq(buffer.text(), "z")

  // A base fallback still delivers the window's answer once when hidden.
  after_mode.val = 0
  use_ext_encode.val = false
  let hidden = driver.frame_ext(shaper, submit=_ => {
    try! assert_true(driver.staged_packet() is Some(_))
    try! assert_true(driver.staged_ext_packet() is None)
    events.clear()
    driver.set_occluded(true)
    try! assert_eq(events, [])
    NeedFull
  })
  assert_true(hidden is Staged(NeedFull))
  assert_eq(driver.staged_frames(), 5)
  assert_eq(events, ["on_submit:NeedFull"])
  assert_true(driver.frame_ext_hook() is Some(_))
  assert_true(driver.staged_ext_packet() is None)
  assert_false(driver.ext_needs_frame())

  // Removing the hook tears it down once.
  events.clear()
  assert_true(driver.set_frame_ext(None))
  assert_eq(events, ["teardown:1"])
  assert_true(driver.frame_ext_hook() is None)
  assert_true(dropped)
  assert_false(driver.ext_needs_frame())
}

///|
test "halted driver suppresses ext_needs_frame and ExtSlot frame demand until woken by input" {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=200.0,
    viewport_h=100.0,
  )
  ignore(driver.mount_root(1UL).unwrap())
  let shaper = @engine.DeterministicMetricsShaper::new()
  let encode_calls = Ref(0)
  let base_bytes : FixedArray[Byte] = [b'B', b'A', b'S', b'E']
  assert_true(
    driver.set_frame_ext(
      Some(
        @signal.FrameExtHook::new(needs_frame=() => true, encode=(_, _, _, _) => {
          encode_calls.val += 1
          Some(@signal.StagedExtPacket::new(base_bytes))
        }),
      ),
    ),
  )
  assert_true(driver.ext_needs_frame())
  assert_true(
    driver.frame_ext(shaper, submit=_ => UnsupportedFeature)
    is Staged(UnsupportedFeature),
  )
  assert_eq(encode_calls.val, 1)
  assert_false(driver.ext_needs_frame())
  assert_false(driver.needs_frame())
  assert_eq(driver.frame_ext(shaper), Unchanged)
  assert_eq(encode_calls.val, 1)
  // Input wakes the driver, restoring ext_needs_frame and staging the next frame.
  driver.push_pointer(10.0, 10.0, Move, now_ns=1UL)
  assert_true(driver.ext_needs_frame())
  assert_true(driver.frame_ext(shaper) is Staged(Accepted))
  assert_eq(encode_calls.val, 2)
}

///|
test "FrameExtHook.encode raising PacketError returns EncodeFailed without base fallback and recovers" {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=200.0,
    viewport_h=100.0,
  )
  ignore(driver.mount_root(1UL).unwrap())
  let shaper = @engine.DeterministicMetricsShaper::new()
  let mode = Ref(0) // 0 = raise PacketError, 1 = return None (base fallback), 2 = return Some(ext)
  let submits : Array[@engine.SubmitResult] = []
  let sidecar : FixedArray[Byte] = [b'E', b'X', b'T']
  assert_true(
    driver.set_frame_ext(
      Some(
        @signal.FrameExtHook::new(
          encode=(w, h, s, c) => {
            if mode.val == 0 {
              @engine.PacketEncoder::new(1U, 200, 100, 1.0, c).pop_clip()
              None
            } else if mode.val == 1 {
              None
            } else {
              let base = driver.scene().encode(w, h, s, c)
              Some(
                @signal.StagedExtPacket::new(
                  base,
                  sidecar~,
                  required_caps=1U,
                  metrics_gen=3U,
                ),
              )
            }
          },
          on_submit=r => submits.push(r),
        ),
      ),
    ),
  )

  // Raising PacketError fails encoding instead of falling back to Scene::encode.
  assert_eq(driver.frame_ext(shaper), EncodeFailed)
  assert_true(driver.staged_packet() is None)
  assert_true(driver.staged_ext_packet() is None)
  assert_false(driver.is_in_frame())
  assert_eq(driver.staged_frames(), 0)
  assert_eq(submits, [])

  // Returning None still falls back to Scene::encode for the base packet.
  mode.val = 1
  driver.scene().mark_dirty(@engine.dirty_paint)
  assert_true(driver.frame_ext(shaper) is Staged(Accepted))
  assert_true(driver.staged_packet() is Some(_))
  assert_true(driver.staged_ext_packet() is None)
  assert_eq(submits, [Accepted])

  // Returning Some(StagedExtPacket) stages cleanly on the next frame.
  mode.val = 2
  driver.scene().mark_dirty(@engine.dirty_paint)
  assert_true(driver.frame_ext(shaper) is Staged(Accepted))
  assert_true(driver.staged_packet() is Some(_))
  assert_true(driver.staged_ext_packet() is Some(_))
  assert_eq(submits, [Accepted, Accepted])
}

///|
test "hiding without layers settles queued teardown before the next click" {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=200.0,
    viewport_h=100.0,
  )
  let root = driver.mount_root(1UL).unwrap()
  let child = root.scope().child()
  let doomed = @signal.NodeHandle::text(child, driver.scene(), 21UL, "doomed")
  ignore(root.append(doomed))
  let btn = @signal.NodeHandle::box(
    root.scope(),
    driver.scene(),
    22UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(60.0)).with_h(Pt(30.0)),
  )
  ignore(root.append(btn))
  let shaper = @engine.DeterministicMetricsShaper::new()
  let seen_valid_during_input = Ref(true)
  let cleanups = Ref(0)
  child.on_cleanup(() => cleanups.val += 1)
  let clicked = Ref(0)
  assert_true(
    driver.on_action(btn, () => {
      clicked.val += 1
      seen_valid_during_input.val = driver.scene().is_valid(doomed.id())
      try! assert_eq(cleanups.val, 1)
    }),
  )
  assert_true(driver.frame(shaper) is Staged(Accepted))
  let rect = driver.scene().abs_rect(btn.id()).unwrap()

  driver.scene().mark_dirty(@engine.dirty_paint)
  let result = driver.frame(shaper, submit=_ => {
    driver.invoke_app(() => child.dispose())
    try! assert_true(driver.scene().is_valid(doomed.id()))
    driver.push_pointer(rect.x + 5.0, rect.y + 5.0, Down, now_ns=10UL)
    driver.push_pointer(rect.x + 5.0, rect.y + 5.0, Up, now_ns=11UL)
    driver.set_occluded(true)
    try! assert_eq(clicked.val, 0)
    Retry
  })
  assert_true(result is Staged(Retry))
  assert_eq(clicked.val, 1)
  assert_false(seen_valid_during_input.val)
  assert_eq(cleanups.val, 1)
  assert_false(driver.scene().is_valid(doomed.id()))
}

///|
test "a refusal settles teardown, effects and key input only after the answer" {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=200.0,
    viewport_h=100.0,
  )
  let root = driver.mount_root(1UL).unwrap()
  let buf = @signal.TextBuffer::new(root.scope(), initial="")
  let field = driver
    .mount_text_field(
      root.scope(),
      root,
      30UL,
      buf,
      layout=@engine.LayoutStyle::default().with_w(Pt(160.0)).with_h(Pt(30.0)),
    )
    .unwrap()
  let child = root.scope().child()
  let doomed = @signal.NodeHandle::text(child, driver.scene(), 31UL, "doomed")
  ignore(root.append(doomed))
  let sig = root.scope().signal(0)
  let effect_runs : Array[Int32] = []
  root.scope().effect(() => effect_runs.push(sig.get()))
  let submits : Array[@engine.SubmitResult] = []
  assert_true(
    driver.set_frame_ext(
      Some(@signal.FrameExtHook::new(on_submit=r => submits.push(r))),
    ),
  )

  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame_ext(shaper) is Staged(Accepted))
  assert_true(driver.focus_id(field.id()))
  assert_true(driver.frame_ext(shaper) is Staged(Accepted))
  effect_runs.clear()
  submits.clear()

  driver.scene().mark_dirty(@engine.dirty_paint)
  let result = driver.frame_ext(shaper, submit=_ => {
    driver.invoke_app(() => {
      child.dispose()
      sig.set(99)
    })
    driver.push_host_key(
      Window,
      0U,
      0U,
      session=driver.ime_session(),
      seq=1UL,
      chars="x",
      interps=[InsertText(-1, 0, "x")],
    )
    try! assert_eq(driver.pending_input(), 2)
    try! assert_eq(effect_runs, [])
    try! assert_eq(buf.text(), "")
    try! assert_true(driver.scene().is_valid(doomed.id()))
    NeedFull
  })
  assert_true(result is Staged(NeedFull))
  assert_eq(submits, [NeedFull])
  assert_false(driver.is_in_frame())
  assert_false(driver.scene().is_valid(doomed.id()))
  assert_eq(buf.text(), "x")
  assert_eq(driver.pending_input(), 0)
  assert_eq(effect_runs, [99])
  assert_true(driver.frame_ext(shaper) is Staged(Accepted))
  assert_eq(submits, [NeedFull, Accepted])
  assert_eq(effect_runs, [99])
  assert_eq(buf.text(), "x")
}
