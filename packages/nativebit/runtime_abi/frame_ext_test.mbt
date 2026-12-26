///|
test "both flush paths use the latest viewport and reject nested flushes across Retry" {
  for extended in [false, true] {
    let (host, bundle) = fixture()
    defer host.close() |> ignore
    let widths : Array[Float] = []
    bundle.on_flush = h => {
      widths.push(h.driver().viewport().0)
      @runtime_abi.OK
    }
    assert_eq(host.load(bundle, task_templates), @runtime_abi.OK)
    assert_eq(host.mount(), @runtime_abi.OK)
    let shaper = @engine.DeterministicMetricsShaper::new()
    let packets : Array[FixedArray[Byte]] = []
    let nested : Array[@runtime_abi.FlushOutcome] = []
    fn submit(bytes : FixedArray[Byte]) -> @engine.SubmitResult {
      packets.push(bytes)
      nested.push(host.flush(shaper))
      if packets.length() == 1 {
        Retry
      } else {
        Accepted
      }
    }
    fn run(width : Float) -> @runtime_abi.FlushOutcome {
      if extended {
        host.flush_ext(shaper, viewport_w=width, submit~)
      } else {
        host.flush(shaper, viewport_w=width, submit~)
      }
    }
    assert_true(run(320.0) is Frame(Staged(Retry)))
    assert_eq(widths, [320.0])
    assert_eq(host.driver().viewport().0, 320.0)
    assert_eq(run(640.0), Frame(Staged(Accepted)))
    assert_eq(host.driver().viewport().0, 640.0)
    assert_eq(packets.length(), 2)
    assert_false(physical_equal(packets[0], packets[1]))
    assert_eq(widths, [320.0, 640.0])
    assert_true(run(800.0) is Frame(Staged(Accepted)))
    assert_eq(widths, [320.0, 640.0, 800.0])
    let refused = @runtime_abi.FlushOutcome::Refused(
      @runtime_abi.ERR_REENTRANCY,
    )
    assert_eq(nested, [refused, refused, refused])
  }
}

///|
test "RuntimeHost::flush_ext rebuilds the extended packet with current metrics after Retry" {
  let host = @runtime_abi.RuntimeHost::new(
    @signal.SceneDriver::new(
      @signal.Graph::new(),
      viewport_w=300.0,
      viewport_h=200.0,
    ),
    @runtime_abi.HostConfig::new(contract_version=contract_v, platform="macos"),
  )
  let bundle = MockBundle::new()
  bundle.host = Some(host)
  assert_eq(host.load(bundle, task_templates), 0)
  assert_eq(host.mount(), 0)

  let events : Array[String] = []
  let live_gen = Ref(7U)
  let base_bytes : FixedArray[Byte] = [b'N', b'B', b'F', b'P']
  let sidecar_bytes : FixedArray[Byte] = [b'E', b'X', b'T', b'1']
  let hook = @signal.FrameExtHook::new(
    before_layout=_ => events.push("before"),
    after_layout=_ => {
      events.push("after")
      false
    },
    encode=(_, _, _, _) => {
      events.push("encode")
      Some(
        @signal.StagedExtPacket::new(
          base_bytes,
          sidecar=sidecar_bytes,
          required_caps=0x3U,
          metrics_gen=live_gen.val,
        ),
      )
    },
    on_submit=res => {
      let tag = match res {
        Accepted => "Accepted"
        Retry => "Retry"
        _ => "Other"
      }
      events.push("submit:" + tag)
    },
  )
  assert_true(host.driver().set_frame_ext(Some(hook)))

  let shaper = @engine.DeterministicMetricsShaper::new()
  let submitted : Array[(FixedArray[Byte], FixedArray[Byte]?, UInt32, UInt32)] = []
  let out1 = host.flush_ext(shaper, submit=bytes => {
    let ext = host.driver().staged_ext_packet().unwrap()
    submitted.push((bytes, ext.sidecar, ext.required_caps, ext.metrics_gen))
    Retry
  })
  assert_true(out1 is Frame(Staged(Retry)))
  assert_eq(host.driver().staged_frames(), 1)
  assert_eq(events, ["before", "after", "encode", "submit:Retry"])
  assert_eq(submitted.length(), 1)
  assert_eq(submitted[0], (base_bytes, Some(sidecar_bytes), 0x3U, 7U))

  let discarded = (
    host.driver().staged_packet() is None,
    host.driver().staged_ext_packet() is None,
  )
  events.clear()
  live_gen.val = 99U
  let out2 = host.flush_ext(shaper, submit=bytes => {
    let ext = host.driver().staged_ext_packet().unwrap()
    submitted.push((bytes, ext.sidecar, ext.required_caps, ext.metrics_gen))
    Accepted
  })
  assert_true(out2 is Frame(Staged(Accepted)))
  assert_eq(events, ["before", "after", "encode", "submit:Accepted"])
  assert_eq(submitted.length(), 2)
  assert_eq(submitted[1], (base_bytes, Some(sidecar_bytes), 0x3U, 99U))
  assert_eq(host.close(), 0)
  assert_eq(discarded, (true, true))
}

///|
test "RuntimeHost::flush_ext returns EncodeFailed without submitting when FrameExtHook.encode raises PacketError" {
  let host = @runtime_abi.RuntimeHost::new(
    @signal.SceneDriver::new(
      @signal.Graph::new(),
      viewport_w=300.0,
      viewport_h=200.0,
    ),
    @runtime_abi.HostConfig::new(contract_version=contract_v, platform="macos"),
  )
  let bundle = MockBundle::new()
  bundle.host = Some(host)
  assert_eq(host.load(bundle, task_templates), 0)
  assert_eq(host.mount(), 0)

  let fail_encode = Ref(true)
  let base_bytes : FixedArray[Byte] = [b'N', b'B', b'F', b'P']
  assert_true(
    host
    .driver()
    .set_frame_ext(
      Some(
        @signal.FrameExtHook::new(encode=(_, _, _, c) => {
          if fail_encode.val {
            @engine.PacketEncoder::new(1U, 300, 200, 1.0, c).pop_clip()
            None
          } else {
            Some(@signal.StagedExtPacket::new(base_bytes))
          }
        }),
      ),
    ),
  )

  let shaper = @engine.DeterministicMetricsShaper::new()
  let submits = Ref(0)
  let out1 = host.flush_ext(shaper, submit=_ => {
    submits.val += 1
    Accepted
  })
  assert_eq(out1, Frame(EncodeFailed))
  assert_eq(submits.val, 0)
  assert_true(host.driver().staged_packet() is None)
  assert_true(host.driver().staged_ext_packet() is None)

  fail_encode.val = false
  host.driver().scene().mark_dirty(@engine.dirty_paint)
  let out2 = host.flush_ext(shaper, submit=_ => {
    submits.val += 1
    Accepted
  })
  assert_true(out2 is Frame(Staged(Accepted)))
  assert_eq(host.driver().staged_frames(), 1)
  assert_eq(submits.val, 1)
  assert_eq(host.close(), 0)
}
