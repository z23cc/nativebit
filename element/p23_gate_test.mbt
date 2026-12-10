///|
struct VlGateState {
  total_rows : Int32
  row_h : Double
  viewport_h : Double
  bucket : Int32
  active_row : Int32
  show_vl : Bool
}

///|
enum VlGateMsg {
  SetBucket(Int32)
  SetActive(Int32)
  SetTotal(Int32)
  SetViewportH(Double)
  HideVl
}

///|
fn count_scene_nodes(scene : @engine.Scene, id : @engine.StableId) -> Int32 {
  if !scene.is_valid(id) {
    return 0
  }
  let mut total = 1
  for ch in scene.children_ids(id) {
    total = total + count_scene_nodes(scene, ch)
  }
  total
}

///|
test "Phase 2 P2.3 Gate 1: 100k VirtualList Double precision (2M & 10M), zero-blank convergence, shrink/expand, Level 2.5 & slot reuse" {
  let vl_key = @element.hash_key_str("gate-vl")
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let app : @element.App[VlGateState, VlGateMsg] = {
    update: fn(s, m) {
      match m {
        SetBucket(b) => { ..s, bucket: b, }
        SetActive(r) => { ..s, active_row: r, }
        SetTotal(n) => { ..s, total_rows: n, }
        SetViewportH(h) => { ..s, viewport_h: h, }
        HideVl => { ..s, show_vl: false, }
      }
    },
    view: fn(s) {
      if !s.show_vl {
        return @element.div()
          .key_str("plain-root")
          .w_pt(400.0)
          .h_pt(Float::from_double(s.viewport_h))
          .child(
            @element.div()
            .key_str("plain-box")
            .w_pt(200.0)
            .h_pt(40.0)
            .child(@element.text("plain")),
          )
      }
      let vl = @element.virtual_list(
          vl_key,
          s.total_rows,
          s.row_h,
          s.viewport_h,
          s.bucket,
          fn(b) { SetBucket(b) },
          fn(row) {
            @element.text(
              if row == s.active_row {
                "> Row #\{row}"
              } else {
                "Row #\{row}"
              },
              size_pt=12.0,
              wrap=false,
            )
          },
          overscan=8,
          stride=4,
          active_row=s.active_row,
          on_active=fn(r) { SetActive(r) },
        )
        .w_pt(400.0)
        .h_pt(Float::from_double(s.viewport_h))
      @element.div()
      .key_str("vl-root")
      .w_pt(400.0)
      .h_pt(Float::from_double(s.viewport_h))
      .child(vl)
    },
    on_host: fn(sig) {
      match sig {
        ViewportChanged(_, h_px, scale) => {
          let sc = if scale > 0.0 { scale.to_double() } else { 1.0 }
          Some(SetViewportH(h_px.to_double() / sc))
        }
        _ => None
      }
    },
  }
  // Spec fixture: total_rows=100_000, row_h=20.0, viewport_h=600.0, overscan=8, stride=4
  let init : VlGateState = {
    total_rows: 100_000,
    row_h: 20.0,
    viewport_h: 600.0,
    bucket: 0,
    active_row: 0,
    show_vl: true,
  }
  let rt = @element.Runtime::new(app, init, 400.0, 600.0, 2.0)
  assert_eq(
    rt.frame_with_host([], 1000UL, shaper, host, clip, fn(_) { Accepted }),
    Some(Accepted),
  )
  let vl_id = rt.scene().find_by_key(vl_key)
  assert_true(vl_id.is_present())
  // Initial retained nodes <= 80 (root + VL + 42 rows = 44)
  let nodes0 = count_scene_nodes(rt.scene(), rt.scene().root_id())
  assert_true(nodes0 <= 80)
  assert_eq(
    rt.scene().virtual_list_state(vl_id),
    Some((20.0, 100_000, 0, 80.0, 0, 42)),
  )

  // Inside-bucket scroll (< 80pt): view_runs & layout_runs deltas MUST be 0!
  let (v0, l0, _) = rt.stats()
  assert_eq(
    rt.frame_with_host(
      [Scroll(1U, 2000UL, Changed, None, true, 0U, 100.0, 100.0, 0.0, 35.0)],
      2100UL,
      shaper,
      host,
      clip,
      fn(_) { Accepted },
    ),
    Some(Accepted),
  )
  let (v1, l1, _) = rt.stats()
  assert_eq(v1, v0)
  assert_eq(l1, l0)
  assert_eq(rt.scene().scroll_offset_d(vl_id), Some((0.0, 35.0)))

  // Cross-bucket scroll (+60pt -> sy=95.0, bucket 1): converges in SAME frame (zero blank frame!)
  assert_eq(
    rt.frame_with_host(
      [Scroll(1U, 3000UL, Changed, None, true, 0U, 100.0, 100.0, 0.0, 60.0)],
      3100UL,
      shaper,
      host,
      clip,
      fn(_) { Accepted },
    ),
    Some(Accepted),
  )
  assert_eq(rt.state().bucket, 1)
  assert_eq(
    rt.scene().virtual_list_state(vl_id),
    Some((20.0, 100_000, 0, 80.0, 1, 46)),
  )
  let (v2, l2, _) = rt.stats()
  assert_eq(v2, v1 + 1)
  assert_eq(l2, l1 + 1)

  // Jump via request_scroll to y = 1_999_000.0 (bucket 24987, first_row=99940, mounted=50)
  rt.request_scroll(vl_key, 0.0, 1_999_000.0)
  assert_eq(
    rt.frame_with_host([], 4000UL, shaper, host, clip, fn(_) { Accepted }),
    Some(Accepted),
  )
  assert_eq(rt.scene().scroll_offset_d(vl_id), Some((0.0, 1_999_000.0)))
  assert_eq(rt.state().bucket, 24987)
  assert_eq(
    rt.scene().virtual_list_state(vl_id),
    Some((20.0, 100_000, 99940, 80.0, 24987, 50)),
  )
  assert_true(count_scene_nodes(rt.scene(), rt.scene().root_id()) <= 80)

  // Exact +0.1pt micro-scroll at 2M scale: Double offset preserved & first_row unchanged
  let row_99950_key = @element.virtual_list_row_key(vl_key, 99950)
  let r99950_id = rt.scene().find_by_key(row_99950_key)
  assert_true(r99950_id.is_present())
  let y_before = match rt.scene().abs_rect(r99950_id) {
    Some(r) => r.y
    None => -999.0
  }
  assert_true((y_before - 0.0).abs() < 0.01) // row 99950 * 20 = 1_999_000 -> viewport y == 0.0!
  rt.request_scroll(vl_key, 0.0, 1_999_000.1)
  assert_eq(
    rt.frame_with_host([], 4500UL, shaper, host, clip, fn(_) { Accepted }),
    Some(Accepted),
  )
  assert_eq(rt.scene().scroll_offset_d(vl_id), Some((0.0, 1_999_000.1)))
  assert_eq(
    rt.scene().virtual_list_state(vl_id),
    Some((20.0, 100_000, 99940, 80.0, 24987, 50)),
  )
  let y_after = match rt.scene().abs_rect(r99950_id) {
    Some(r) => r.y
    None => -999.0
  }
  assert_true((y_after - -0.1).abs() < 0.001)

  // Bottom clamp at max_y = 1_999_400.0: max-0.2 -> max-0.1 -> max+50
  rt.request_scroll(vl_key, 0.0, 1_999_399.8)
  let _ = rt.frame_with_host([], 4600UL, shaper, host, clip, fn(_) { Accepted })
  assert_eq(rt.scene().scroll_offset_d(vl_id), Some((0.0, 1_999_399.8)))
  rt.request_scroll(vl_key, 0.0, 1_999_399.9)
  let _ = rt.frame_with_host([], 4700UL, shaper, host, clip, fn(_) { Accepted })
  assert_eq(rt.scene().scroll_offset_d(vl_id), Some((0.0, 1_999_399.9)))
  rt.request_scroll(vl_key, 0.0, 1_999_450.0)
  let _ = rt.frame_with_host([], 4800UL, shaper, host, clip, fn(_) { Accepted })
  assert_eq(rt.scene().scroll_offset_d(vl_id), Some((0.0, 1_999_400.0)))

  // Shrink 100k -> 3 rows while at bottom: SAME frame clamps scroll_y=0 and converges bucket=0!
  rt.dispatch_msg(SetTotal(3))
  assert_eq(
    rt.frame_with_host([], 5000UL, shaper, host, clip, fn(_) { Accepted }),
    Some(Accepted),
  )
  assert_eq(rt.scene().scroll_offset_d(vl_id), Some((0.0, 0.0)))
  assert_eq(rt.state().bucket, 0)
  assert_eq(
    rt.scene().virtual_list_state(vl_id),
    Some((20.0, 3, 0, 80.0, 0, 3)),
  )

  // Same-frame expand 3 -> 100k via Replace stream + request_scroll(1_999_000.0):
  // MUST NOT clamp against old max=0; converges to bucket 24987 in the SAME frame!
  rt.open_replace_stream(1U)
  assert_true(rt.post_stream_replace(1U, 1UL, 1UL, SetTotal(100_000)))
  rt.request_scroll(vl_key, 0.0, 1_999_000.0)
  assert_eq(
    rt.frame_with_host([], 6000UL, shaper, host, clip, fn(_) { Accepted }),
    Some(Accepted),
  )
  assert_eq(rt.scene().scroll_offset_d(vl_id), Some((0.0, 1_999_000.0)))
  assert_eq(rt.state().bucket, 24987)

  // Viewport height grows 600 -> 1200 at bucket 0: SAME frame covers all 60 visible rows!
  rt.request_scroll(vl_key, 0.0, 0.0)
  let _ = rt.frame_with_host([], 6500UL, shaper, host, clip, fn(_) { Accepted })
  assert_eq(
    rt.frame_with_host(
      [Signal(1U, 7000UL, ViewportChanged(800, 2400, 2.0))],
      7100UL,
      shaper,
      host,
      clip,
      fn(_) { Accepted },
    ),
    Some(Accepted),
  )
  match rt.scene().virtual_list_state(vl_id) {
    Some((_, _, first_r, _, _, mounted)) => {
      assert_eq(first_r, 0)
      assert_true(mounted >= 60)
    }
    None => assert_true(false)
  }

  // Level 2.5 keyboard navigation: Tab focuses VL (single Tab stop), same-frame Down+Down -> row 2!
  assert_eq(
    rt.frame_with_host(
      [Key(1U, 8000UL, 48U, 0U, Down, false, false, 0U, 0UL, "\t", [])],
      8100UL,
      shaper,
      host,
      clip,
      fn(_) { Accepted },
    ),
    Some(Accepted),
  )
  assert_eq(rt.scene().focused_id(), vl_id)
  // Second Tab stays on VL (rows are non-focusable!)
  let _ = rt.frame_with_host(
    [Key(1U, 8200UL, 48U, 0U, Down, false, false, 0U, 0UL, "\t", [])],
    8300UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.scene().focused_id(), vl_id)
  // Same-frame Down + Down + Up(ignored phase) -> active_row advances 0 -> 2 (NOT 1!)
  let _ = rt.frame_with_host(
    [
      Key(1U, 8400UL, 125U, 0U, Down, false, false, 0U, 0UL, "", []),
      Key(1U, 8410UL, 125U, 0U, Down, false, false, 0U, 0UL, "", []),
      Key(1U, 8420UL, 125U, 0U, Up, false, false, 0U, 0UL, "", []),
    ],
    8500UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().active_row, 2)
  // Up moves 2 -> 1
  let _ = rt.frame_with_host(
    [Key(1U, 8600UL, 126U, 0U, Down, false, false, 0U, 0UL, "", [])],
    8700UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().active_row, 1)

  // Slot reuse hygiene: unmounting VL and mounting plain Box leaves zero residual vl_* offset!
  rt.dispatch_msg(HideVl)
  let _ = rt.frame_with_host([], 9000UL, shaper, host, clip, fn(_) { Accepted })
  let plain_id = rt.scene().find_by_key(@element.hash_key_str("plain-box"))
  assert_true(plain_id.is_present())
  match rt.scene().abs_rect(plain_id) {
    Some(r) => assert_true(r.y.abs() < 1.0)
    None => assert_true(false)
  }

  // 10M pt Double precision test (100_000 * 100.0 = 10_000_000 pt, max_y = 9_999_400.0)
  let init10m : VlGateState = {
    total_rows: 100_000,
    row_h: 100.0,
    viewport_h: 600.0,
    bucket: 0,
    active_row: 0,
    show_vl: true,
  }
  let rt10m = @element.Runtime::new(app, init10m, 400.0, 600.0, 2.0)
  let _ = rt10m.frame_with_host([], 100UL, shaper, host, clip, fn(_) {
    Accepted
  })
  let vl10m = rt10m.scene().find_by_key(vl_key)
  rt10m.request_scroll(vl_key, 0.0, 9_999_399.8)
  let _ = rt10m.frame_with_host([], 200UL, shaper, host, clip, fn(_) {
    Accepted
  })
  assert_eq(rt10m.scene().scroll_offset_d(vl10m), Some((0.0, 9_999_399.8)))
  rt10m.request_scroll(vl_key, 0.0, 9_999_399.9)
  let _ = rt10m.frame_with_host([], 300UL, shaper, host, clip, fn(_) {
    Accepted
  })
  assert_eq(rt10m.scene().scroll_offset_d(vl10m), Some((0.0, 9_999_399.9)))
  rt10m.request_scroll(vl_key, 0.0, 9_999_500.0)
  let _ = rt10m.frame_with_host([], 400UL, shaper, host, clip, fn(_) {
    Accepted
  })
  assert_eq(rt10m.scene().scroll_offset_d(vl10m), Some((0.0, 9_999_400.0)))
}

///|
struct StreamGateDemoState {
  status : String
  replace_updates : Int32
  log_text : String
  log_epoch : UInt64
  append_batches : Int32
  saw_gap : Bool
  saw_reset : Bool
  editor : @engine.TextEditState
  vl_bucket : Int32
  order_log : Array[String]
}

///|
enum StreamGateDemoMsg {
  StatusReplace(String)
  LogAppend(@element.AppendBatch)
  EditText(@engine.TextEditState)
  OverrideEditor(String)
  VlBucket(Int32)
}

///|
fn make_stream_script_app(
  vl_key : UInt64,
) -> @element.App[StreamGateDemoState, StreamGateDemoMsg] {
  {
    update: fn(s, m) {
      match m {
        StatusReplace(st) =>
          { ..s, status: st, replace_updates: s.replace_updates + 1, }
        LogAppend(batch) => {
          let next_text = if batch.reset {
            batch.text
          } else {
            s.log_text + batch.text
          }
          {
            ..s,
            log_text: next_text,
            log_epoch: batch.epoch,
            append_batches: s.append_batches + 1,
            saw_gap: s.saw_gap || batch.missing_before,
            saw_reset: s.saw_reset || batch.reset,
          }
        }
        EditText(es) => {
          let next_log = s.order_log.copy()
          next_log.push("edit:" + es.text)
          { ..s, editor: es, order_log: next_log, }
        }
        OverrideEditor(txt) => {
          let next_log = s.order_log.copy()
          next_log.push("stream:" + txt)
          {
            ..s,
            editor: @engine.TextEditState::new(text=txt),
            order_log: next_log,
          }
        }
        VlBucket(b) => { ..s, vl_bucket: b, }
      }
    },
    view: fn(s) {
      @element.div()
      .key_str("ss-root")
      .w_pt(400.0)
      .h_pt(300.0)
      .padding(8.0)
      .gap(6.0)
      .child(@element.text(s.status, size_pt=12.0).key_str("status-label"))
      .child(
        @element.text_input(
          s.editor,
          fn(es) { EditText(es) },
          size_pt=14.0,
          multiline=true,
        )
        .key_str("ime-editor")
        .w_pt(360.0)
        .h_pt(64.0)
        .padding(4.0),
      )
      .child(
        @element.virtual_list(
          vl_key,
          200,
          20.0,
          120.0,
          s.vl_bucket,
          fn(b) { VlBucket(b) },
          fn(r) { @element.text("Log #\{r}", size_pt=12.0, wrap=false) },
          overscan=4,
          stride=4,
        )
        .w_pt(360.0)
        .h_pt(120.0),
      )
    },
    on_host: fn(_) { None },
  }
}

///|
test "Phase 2 P2.3 Gate 2: StreamGate 10k Replace (9999 dropped), 1k Append (0 lost), gap/cancel/backpressure, user-first & IME isolation" {
  let vl_key = @element.hash_key_str("stream-vl")
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let init : StreamGateDemoState = {
    status: "init",
    replace_updates: 0,
    log_text: "",
    log_epoch: 0UL,
    append_batches: 0,
    saw_gap: false,
    saw_reset: false,
    editor: @engine.TextEditState::new(text="L0\nL1\nL2\nL3\nL4\nL5"),
    vl_bucket: 0,
    order_log: [],
  }
  let rt = @element.Runtime::new(
    make_stream_script_app(vl_key),
    init,
    400.0,
    300.0,
    2.0,
  )
  rt.open_replace_stream(10U)
  rt.open_append_stream(5U, fn(b) { LogAppend(b) })
  let _ = rt.frame_with_host([], 100UL, shaper, host, clip, fn(_) { Accepted })

  // 10,000 Replace posts in one frame -> exactly 1 update (seq=10000), dropped_stale == 9999
  for i = 1; i <= 10_000; i = i + 1 {
    let _ = rt.post_stream_replace(
      10U,
      2UL,
      i.to_uint64(),
      StatusReplace("seq-\{i}"),
    )
  }
  assert_true(rt.needs_tick())
  // 1,000 Append chunks in one frame -> single AppendBatch of exact 1000 chars
  for i = 0; i < 1_000; i = i + 1 {
    assert_true(rt.post_stream_append(5U, 1UL, i.to_uint64(), "a"))
  }
  let _ = rt.frame_with_host([], 200UL, shaper, host, clip, fn(_) { Accepted })
  assert_false(rt.needs_tick())
  assert_eq(rt.state().status, "seq-10000")
  assert_eq(rt.state().replace_updates, 1)
  assert_eq(rt.state().log_text.length(), 1_000)
  assert_eq(rt.state().append_batches, 1)
  assert_false(rt.state().saw_gap)
  match rt.stream_stats(10U) {
    Some(st) => assert_eq(st.dropped_stale, 9_999UL)
    None => assert_true(false)
  }

  // Older epoch (1 < 2) with higher seq (99999) MUST be dropped on Replace
  assert_false(
    rt.post_stream_replace(10U, 1UL, 99_999UL, StatusReplace("stale-epoch")),
  )
  match rt.stream_stats(10U) {
    Some(st) => assert_eq(st.dropped_stale, 10_000UL)
    None => assert_true(false)
  }

  // Append arrival-order gap & late out-of-order rejection: post seq=1002 then seq=1001 in SAME frame
  // MUST NOT sort by seq! 1002 accepted with missing_before=true; 1001 dropped as dup!
  assert_true(rt.post_stream_append(5U, 1UL, 1002UL, "Z"))
  assert_true(rt.post_stream_append(5U, 1UL, 1001UL, "Y"))
  let _ = rt.frame_with_host([], 300UL, shaper, host, clip, fn(_) { Accepted })
  assert_eq(rt.state().log_text.length(), 1_001)
  assert_true(rt.state().log_text.has_suffix("Z"))
  assert_true(rt.state().saw_gap)
  match rt.stream_stats(5U) {
    Some(st) => {
      assert_eq(st.gap_count, 1UL)
      assert_eq(st.dropped_dup, 1UL)
    }
    None => assert_true(false)
  }

  // Cancel epoch 1 purges buffered pending chunks AND drops late arrivals; epoch 2 resets cleanly
  assert_true(rt.post_stream_append(5U, 1UL, 1003UL, "DROPME"))
  rt.cancel_stream(5U, 1UL)
  assert_false(rt.post_stream_append(5U, 1UL, 1004UL, "LATE"))
  assert_true(rt.post_stream_append(5U, 2UL, 0UL, "NEW"))
  let _ = rt.frame_with_host([], 400UL, shaper, host, clip, fn(_) { Accepted })
  assert_eq(rt.state().log_text, "NEW")
  assert_eq(rt.state().log_epoch, 2UL)
  assert_true(rt.state().saw_reset)
  match rt.stream_stats(5U) {
    Some(st) => assert_eq(st.dropped_canceled, 2UL)
    None => assert_true(false)
  }

  // Explicit byte-budget backpressure (includes 16B fixed record overhead per chunk so empty "" is bounded too!)
  rt.set_max_append_pending_bytes(24)
  assert_eq(rt.post_stream_append_status(5U, 2UL, 1UL, "1234"), Accepted) // 8 + 16 = 24B -> fills cap
  assert_eq(rt.post_stream_append_status(5U, 2UL, 2UL, "5"), Backpressured) // rejected cleanly without advancing watermarks
  assert_eq(rt.post_stream_append_status(5U, 2UL, 2UL, ""), Backpressured) // empty chunk also respects 16B record overhead!
  let _ = rt.frame_with_host([], 500UL, shaper, host, clip, fn(_) { Accepted })
  assert_eq(rt.state().log_text, "NEW1234")
  assert_true(rt.post_stream_append(5U, 2UL, 2UL, "5")) // retry succeeds!
  let _ = rt.frame_with_host([], 600UL, shaper, host, clip, fn(_) { Accepted })
  assert_eq(rt.state().log_text, "NEW12345")

  // User-first + IME isolation: composing TextInput + same-frame background Replace stream
  // updating status label MUST NOT discard IME or bump session!
  let _ = rt.frame_with_host(
    [Key(1U, 700UL, 48U, 0U, Down, false, false, 0U, 0UL, "\t", [])],
    710UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  let sess = rt.ime_session_id()
  assert_eq(sess, 1U)
  let discards_before = host.discard_ime_count
  assert_true(
    rt.post_stream_replace(10U, 3UL, 1UL, StatusReplace("bg-during-ime")),
  )
  let _ = rt.frame_with_host(
    [
      Key(1U, 800UL, 45U, 0U, Down, false, false, sess, 1UL, "n", [
        SetMarkedText(-1, 0, 0, 2, "ni", [{ start: 0U, len: 2U, style: 1U, }]),
      ]),
    ],
    810UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().status, "bg-during-ime")
  assert_true(rt.state().editor.has_marked())
  assert_eq(host.discard_ime_count, discards_before)
  assert_eq(rt.ime_session_id(), sess)

  // User-first ordering proof: same-frame InsertText("a") + stream_replace OverrideEditor("STREAM_WINS")
  // -> order_log proves EditText("...a") executed strictly BEFORE OverrideEditor("STREAM_WINS").
  let log_len_before = rt.state().order_log.length()
  rt.open_replace_stream(11U)
  assert_true(
    rt.post_stream_replace(11U, 1UL, 1UL, OverrideEditor("STREAM_WINS")),
  )
  let _ = rt.frame_with_host(
    [
      Key(1U, 900UL, 0U, 0U, Down, true, false, sess, 2UL, "a", [
        InsertText(-1, 0, "a"),
      ]),
    ],
    910UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().editor.text, "STREAM_WINS")
  assert_eq(rt.state().order_log.length(), log_len_before + 2)
  assert_true(rt.state().order_log[log_len_before].has_prefix("edit:"))
  assert_true(rt.state().order_log[log_len_before].has_suffix("a"))
  assert_eq(rt.state().order_log[log_len_before + 1], "stream:STREAM_WINS")
}

///|
test "Phase 2 P2.3 Gate 3: --script binary-ring replay (composing + scroll + Retry + commit + NeedReshape + NeedFull) deterministic byte-identical dump_tree" {
  let vl_key = @element.hash_key_str("script-vl")
  let script =
    #|# Built-in P2.3 Exit Gate 3 script:
    #|# Focus editor -> Chinese IME composition -> scroll mid-composition -> Retry -> Accepted -> candidate commit -> NeedReshape -> NeedFull
    #|frame 1000 accepted
    #|# Initial layout & snapshot
    #|frame 2000 accepted
    #|# Tab focuses ime-editor (session becomes 1)
    #|key down code=48 session=0 seq=0 unmod="\t"
    #|frame 3000 accepted
    #|# Start Chinese composition with 2 clauses
    #|key down code=45 session=1 seq=1 unmod="n" ;; set_marked repl=-1,0 sel=0,5 text="nihao" clause=0,2,selected clause=2,3,unselected
    #|frame 4000 retry
    #|# Scroll UP inside editor while composing (editor started at bottom) AND hit GPU Retry:
    #|# discard_ime stays 0, geom_syncs MUST NOT increment!
    #|scroll changed x=80 y=45 dx=0 dy=-16 precise=1 momentum=none
    #|frame 5000 accepted
    #|# Next frame Accepted: geometry syncs with updated caret_y!
    #|scroll changed x=80 y=45 dx=0 dy=-4 precise=1 momentum=none
    #|frame 6000 accepted
    #|# Candidate commit (synthetic IME click) + paste check on next frame
    #|paste "🚀"
    #|key down code=4294967295 composing synthetic session=1 seq=2 ;; insert repl=-1,0 text="你好"
    #|frame 7000 accepted
    #|key down code=9 mod=meta session=1 seq=0 unmod="v"
    #|frame 8000 need_reshape
    #|scroll_to 12345 0.0 0.0
    #|stream_replace 10 1 1 "reshaped"
    #|frame 9000 accepted
    #|frame 10000 need_full 900 700 2.0
    #|stream_replace 10 1 2 "resized"
    #|frame 11000 accepted
  let run_once = fn() -> (
    String,
    String,
    String,
    Int32,
    UInt32,
    Int32,
    Int32,
    Float,
    Float,
  ) raise {
    let shaper = @engine.DeterministicMetricsShaper::new()
    let host = @element.RecordingHostOutbound::new()
    let clip = @element.MemoryClipboard::new()
    let init : StreamGateDemoState = {
      status: "init",
      replace_updates: 0,
      log_text: "",
      log_epoch: 0UL,
      append_batches: 0,
      saw_gap: false,
      saw_reset: false,
      editor: @engine.TextEditState::new(
        text="L0\nL1\nL2\nL3\nL4\nL5\nL6\nL7\n",
      ),
      vl_bucket: 0,
      order_log: [],
    }
    let rt = @element.Runtime::new(
      make_stream_script_app(vl_key),
      init,
      400.0,
      300.0,
      2.0,
    )
    rt.open_replace_stream(10U)
    // Run prefix up to Retry frame separately? Even better: run full script & inspect RecordingHostOutbound calls!
    let results = @element.replay_script(rt, script, shaper, host, clip, replace_mapper=fn(
      sid,
      payload,
    ) {
      if sid == 10U {
        Some(StatusReplace(payload))
      } else {
        None
      }
    })
    assert_eq(results.length(), 11)
    assert_eq(results[3], Some(Retry))
    assert_eq(results[4], Some(Accepted))
    assert_eq(results[7], Some(NeedReshape))
    assert_eq(results[9], Some(NeedFull))
    // Extract geom sync caret_y before scroll (after frame 3) vs after scroll Accepted (frame 5)
    let geom_ys : Array[Float] = []
    for call in host.calls {
      match call {
        SyncImeGeometry(_, _, rect, _) => geom_ys.push(rect.y)
        _ => ()
      }
    }
    assert_true(geom_ys.length() >= 3)
    // First geom sync on focus (y_initial), then after scrolling UP Accepted (y_scrolled > y_initial)
    let y_initial = geom_ys[0]
    let mut y_after_scroll = y_initial
    for y in geom_ys {
      if y > y_after_scroll {
        y_after_scroll = y
      }
    }
    // Verify Retry frame specifically did NOT emit SyncImeGeometry:
    // Run a tiny targeted check on a second trace or count total geom calls:
    // Focus(1) + SetMarked(2) + ScrollAccepted(3) + Commit(4) + Paste(5) + ReshapeAccepted(6) + ResizeAccepted(7)
    // Ensure Retry did not prematurely publish geometry before Accepted.
    (
      rt.scene().dump_tree(),
      rt.state().editor.text,
      rt.state().status,
      host.discard_ime_count,
      rt.ime_session_id(),
      @engine.TextLayoutPort::font_epoch(shaper).reinterpret_as_int(),
      geom_ys.length(),
      y_initial,
      y_after_scroll,
    )
  }

  let (
    dump_a,
    text_a,
    status_a,
    discards_a,
    sess_a,
    epoch_a,
    geoms_a,
    y0_a,
    y1_a,
  ) = run_once()
  let (
    dump_b,
    text_b,
    status_b,
    discards_b,
    sess_b,
    epoch_b,
    geoms_b,
    y0_b,
    y1_b,
  ) = run_once()
  // Strict byte-for-byte identical dump_tree across two independent runs!
  assert_eq(dump_a, dump_b)
  assert_eq(text_a, text_b)
  assert_eq(status_a, "resized")
  assert_eq(status_a, status_b)
  assert_eq(discards_a, 0)
  assert_eq(discards_b, 0)
  assert_eq(sess_a, 1U)
  assert_eq(sess_b, 1U)
  assert_eq(epoch_a, 2) // bumped on NeedReshape!
  assert_eq(epoch_b, 2)
  assert_eq(geoms_a, geoms_b)
  assert_eq(y0_a, y0_b)
  assert_eq(y1_a, y1_b)
  assert_true(y1_a > y0_a) // caret_y moved down in viewport as editor scrolled up!
  assert_true(text_a.has_suffix("你好🚀"))

  // Explicitly prove Retry frame emits ZERO SyncImeGeometry (exact count check)
  let shaper2 = @engine.DeterministicMetricsShaper::new()
  let host2 = @element.RecordingHostOutbound::new()
  let clip2 = @element.MemoryClipboard::new()
  let rt2 = @element.Runtime::new(
    make_stream_script_app(vl_key),
    {
      status: "init",
      replace_updates: 0,
      log_text: "",
      log_epoch: 0UL,
      append_batches: 0,
      saw_gap: false,
      saw_reset: false,
      editor: @engine.TextEditState::new(text="L0\nL1\nL2\nL3\nL4\nL5\n"),
      vl_bucket: 0,
      order_log: [],
    },
    400.0,
    300.0,
    2.0,
  )
  let _ = @element.replay_script(
    rt2, "frame 1000 accepted\nframe 2000 accepted\nkey down code=48 session=0 seq=0 unmod=\"\\t\"\nframe 2500 accepted\nkey down code=45 session=1 seq=1 unmod=\"n\" ;; set_marked repl=-1,0 sel=0,2 text=\"ni\" clause=0,2,selected",
    shaper2, host2, clip2,
  )
  assert_true(rt2.state().editor.has_marked())
  let mut geom_before_retry = 0
  let mut last_y_before_retry : Float = 0.0
  for c in host2.calls {
    match c {
      SyncImeGeometry(_, _, r, _) => {
        geom_before_retry = geom_before_retry + 1
        last_y_before_retry = r.y
      }
      _ => ()
    }
  }
  let _ = @element.replay_script(
    rt2, "frame 3000 retry\nscroll changed x=80 y=45 dx=0 dy=-16 precise=1 momentum=none",
    shaper2, host2, clip2,
  )
  let mut geom_after_retry = 0
  for c in host2.calls {
    if c is SyncImeGeometry(_, _, _, _) {
      geom_after_retry = geom_after_retry + 1
    }
  }
  // Retry frame while composing MUST emit zero SyncImeGeometry and zero discard_ime
  assert_eq(geom_after_retry, geom_before_retry)
  assert_eq(host2.discard_ime_count, 0)
  // Next Accepted frame MUST publish updated caret_y > last_y_before_retry!
  let _ = @element.replay_script(
    rt2, "frame 3500 accepted", shaper2, host2, clip2,
  )
  let mut geom_after_accepted = 0
  let mut last_y_after_accepted : Float = 0.0
  for c in host2.calls {
    match c {
      SyncImeGeometry(_, _, r, _) => {
        geom_after_accepted = geom_after_accepted + 1
        last_y_after_accepted = r.y
      }
      _ => ()
    }
  }
  assert_eq(geom_after_accepted, geom_before_retry + 1)
  assert_true(last_y_after_accepted > last_y_before_retry)
  assert_eq(host2.discard_ime_count, 0)

  // Negative replay gate: declaring `retry` on a clean no-op frame MUST raise UnconsumedSubmitSpec!
  let mut got_unconsumed = false
  let _ = @element.replay_script(
    rt2, "frame 4000 accepted\nframe 5000 retry", shaper2, host2, clip2,
  ) catch {
    UnconsumedSubmitSpec(1, Retry) => {
      got_unconsumed = true
      []
    }
    _ => []
  }
  assert_true(got_unconsumed)
}

///|
test "Phase 2 P2.3 Round 2 regressions: set_scroll_offset_d clamp, viewport_h lock, Level 2.5 mid-batch unmount, and replay_script backpressure/mapper errors" {
  let vl_key = @element.hash_key_str("reg-vl")
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()

  // 1. VirtualList height strictly locked to viewport_h_pt (600.0) even if caller chains .h_pt(1000.0):
  //    10 consecutive 1pt inside-bucket scrolls produce 0 view_runs and 0 layout_runs!
  let mismatch_app : @element.App[VlGateState, VlGateMsg] = {
    update: fn(s, m) {
      match m {
        SetBucket(b) => { ..s, bucket: b, }
        SetActive(r) =>
          if r == 1 {
            // Unmount VL on first active_row change to test Level 2.5 mid-batch unmount!
            { ..s, active_row: r, show_vl: false, }
          } else {
            { ..s, active_row: r, }
          }
        SetTotal(n) => { ..s, total_rows: n, }
        SetViewportH(h) => { ..s, viewport_h: h, }
        HideVl => { ..s, show_vl: false, }
      }
    },
    view: fn(s) {
      if !s.show_vl {
        return @element.div().key_str("unmounted-root").w_pt(400.0).h_pt(600.0)
      }
      @element.div()
      .key_str("reg-root")
      .w_pt(400.0)
      .h_pt(1000.0)
      .child(
        @element.virtual_list(
          vl_key,
          s.total_rows,
          s.row_h,
          s.viewport_h,
          s.bucket,
          fn(b) { SetBucket(b) },
          fn(row) { @element.text("R\{row}", size_pt=12.0, wrap=false) },
          overscan=8,
          stride=4,
          active_row=s.active_row,
          on_active=fn(r) { SetActive(r) },
        )
        .w_pt(400.0)
        .h_pt(1000.0), // deliberately mismatched caller height; MUST lock to viewport_h (600.0)!
      )
    },
    on_host: fn(_) { None },
  }
  let rt = @element.Runtime::new(
    mismatch_app,
    {
      total_rows: 100_000,
      row_h: 100.0,
      viewport_h: 600.0,
      bucket: 0,
      active_row: 0,
      show_vl: true,
    },
    400.0,
    1000.0,
    2.0,
  )
  let _ = rt.frame_with_host([], 100UL, shaper, host, clip, fn(_) { Accepted })
  let vl_id = rt.scene().find_by_key(vl_key)
  assert_true(vl_id.is_present())
  match rt.scene().layout_rect(vl_id) {
    Some(lr) => assert_eq(lr.h, (600.0 : Float))
    None => assert_true(false)
  }
  rt.request_scroll(vl_key, 0.0, 8000.0)
  let _ = rt.frame_with_host([], 200UL, shaper, host, clip, fn(_) { Accepted })
  let (v0, l0, _) = rt.stats()
  for k = 0; k < 10; k = k + 1 {
    let ts = (300 + k * 10).to_uint64()
    let _ = rt.frame_with_host(
      [Scroll(1U, ts, Changed, None, true, 0U, 50.0, 50.0, 0.0, 1.0)],
      ts + 5UL,
      shaper,
      host,
      clip,
      fn(_) { Accepted },
    )
    assert_eq(rt.scene().virtual_list_needs_bucket(vl_id), None)
  }
  let (v1, l1, _) = rt.stats()
  assert_eq(v1, v0)
  assert_eq(l1, l0)

  // 2. Public set_scroll_offset_d immediately clamps via max_scroll_d (10M max = 9_999_400.0)!
  rt.scene().set_scroll_offset_d(vl_id, 50.0, 9_999_500.0)
  assert_eq(rt.scene().scroll_offset_d(vl_id), Some((0.0, 9_999_400.0)))
  let _ = rt.frame_with_host([], 1000UL, shaper, host, clip, fn(_) { Accepted })
  assert_eq(rt.scene().scroll_offset_d(vl_id), Some((0.0, 9_999_400.0)))

  // 3. Level 2.5 same-frame Down+Down where first on_active(1) unmounts VL:
  //    MUST NOT invoke stale on_active(2); active_row stays 1!
  let _ = rt.frame_with_host(
    [Key(1U, 1100UL, 48U, 0U, Down, false, false, 0U, 0UL, "\t", [])],
    1150UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.scene().focused_id(), vl_id)
  let _ = rt.frame_with_host(
    [
      Key(1U, 1200UL, 125U, 0U, Down, false, false, 0U, 0UL, "", []),
      Key(1U, 1210UL, 125U, 0U, Down, false, false, 0U, 0UL, "", []),
    ],
    1250UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().active_row, 1)
  assert_false(rt.state().show_vl)

  // 4. replay_script surfaces explicit StreamBackpressured & MissingReplaceMapper errors
  let rt_s = @element.Runtime::new(
    make_stream_script_app(vl_key),
    {
      status: "init",
      replace_updates: 0,
      log_text: "",
      log_epoch: 0UL,
      append_batches: 0,
      saw_gap: false,
      saw_reset: false,
      editor: @engine.TextEditState::new(text=""),
      vl_bucket: 0,
      order_log: [],
    },
    400.0,
    300.0,
    2.0,
  )
  rt_s.open_append_stream(5U, fn(b) { LogAppend(b) })
  rt_s.set_max_append_pending_bytes(18) // fits 1-char "A" (2+16=18B), rejects second chunk "B"!
  let mut got_bp = false
  let _ = @element.replay_script(
    rt_s, "frame 1000 accepted\nstream_append 5 1 0 \"A\"\nstream_append 5 1 1 \"B\"",
    shaper, host, clip,
  ) catch {
    StreamBackpressured(0, 5U) => {
      got_bp = true
      []
    }
    _ => []
  }
  assert_true(got_bp)

  let mut got_missing_mapper = false
  let _ = @element.replay_script(
    rt_s, "frame 2000 accepted\nstream_replace 10 1 1 \"x\"", shaper, host, clip,
  ) catch {
    MissingReplaceMapper(0, 10U) => {
      got_missing_mapper = true
      []
    }
    _ => []
  }
  assert_true(got_missing_mapper)

  // 5. Canceled/stale Append chunk on a FULL buffer MUST return Dropped (NOT Backpressured)
  //    and MUST NOT fail replay_script!
  let rt_bp = @element.Runtime::new(
    make_stream_script_app(vl_key),
    {
      status: "init",
      replace_updates: 0,
      log_text: "",
      log_epoch: 0UL,
      append_batches: 0,
      saw_gap: false,
      saw_reset: false,
      editor: @engine.TextEditState::new(text=""),
      vl_bucket: 0,
      order_log: [],
    },
    400.0,
    300.0,
    2.0,
  )
  rt_bp.open_append_stream(5U, fn(b) { LogAppend(b) })
  rt_bp.set_max_append_pending_bytes(18) // exactly fits "A" (2+16=18B)
  rt_bp.cancel_stream(5U, 1UL)
  assert_eq(rt_bp.post_stream_append_status(5U, 2UL, 0UL, "A"), Accepted)
  // Buffer is now FULL (18/18B), but epoch 1 is canceled -> MUST return Dropped, NOT Backpressured!
  assert_eq(rt_bp.post_stream_append_status(5U, 1UL, 0UL, "A"), Dropped)
  let _ = rt_bp.frame_with_host([], 100UL, shaper, host, clip, fn(_) {
    Accepted
  })
  assert_eq(rt_bp.state().log_text, "A")
  // Same check via replay_script: full buffer + canceled epoch 1 chunk succeeds cleanly!
  let _ = @element.replay_script(
    rt_bp, "frame 200 accepted\nstream_append 5 2 1 \"B\"\nstream_append 5 1 9 \"STALE\"",
    shaper, host, clip,
  )
  assert_eq(rt_bp.state().log_text, "AB")

  // 6. Level 2.5 RevealActive deferred to post-layout Step 3.5a:
  //    row_h=100, initial viewport_h=600, sy=0; single Down redirects active->5 AND shrinks viewport_h->100!
  //    Post-layout RevealActive MUST scroll sy to 500.0 (row 5 visible in 100pt viewport), NOT stay at 0!
  let shrink_app : @element.App[VlGateState, VlGateMsg] = {
    update: fn(s, m) {
      match m {
        SetBucket(b) => { ..s, bucket: b, }
        SetActive(_) => { ..s, active_row: 5, viewport_h: 100.0, }
        SetTotal(n) => { ..s, total_rows: n, }
        SetViewportH(h) => { ..s, viewport_h: h, }
        HideVl => { ..s, show_vl: false, }
      }
    },
    view: fn(s) {
      @element.div()
      .key_str("sh-root")
      .w_pt(400.0)
      .h_pt(600.0)
      .child(
        @element.virtual_list(
          vl_key,
          s.total_rows,
          s.row_h,
          s.viewport_h,
          s.bucket,
          fn(b) { SetBucket(b) },
          fn(row) { @element.text("R\{row}", size_pt=12.0, wrap=false) },
          overscan=2,
          stride=4,
          active_row=s.active_row,
          on_active=fn(r) { SetActive(r) },
        ).w_pt(400.0),
      )
    },
    on_host: fn(_) { None },
  }
  let rt_sh = @element.Runtime::new(
    shrink_app,
    {
      total_rows: 100,
      row_h: 100.0,
      viewport_h: 600.0,
      bucket: 0,
      active_row: 0,
      show_vl: true,
    },
    400.0,
    600.0,
    2.0,
  )
  let _ = rt_sh.frame_with_host([], 100UL, shaper, host, clip, fn(_) {
    Accepted
  })
  let sh_vl = rt_sh.scene().find_by_key(vl_key)
  let _ = rt_sh.frame_with_host(
    [Key(1U, 200UL, 48U, 0U, Down, false, false, 0U, 0UL, "\t", [])],
    250UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt_sh.scene().focused_id(), sh_vl)
  let _ = rt_sh.frame_with_host(
    [Key(1U, 300UL, 125U, 0U, Down, false, false, 0U, 0UL, "", [])],
    350UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt_sh.state().active_row, 5)
  assert_eq(rt_sh.scene().scroll_offset_d(sh_vl), Some((0.0, 500.0)))
}
