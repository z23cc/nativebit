///|
priv struct VarVlTestItem {
  id : UInt64
  height_pt : Float
  label : String
}

///|
priv struct VarVlTestState {
  items : Array[VarVlTestItem]
  win_s : Int32
  win_e : Int32
  edit_log : @engine.VarListEditLog
  active : Int32
  activated : Int32
  anchor_mode : @engine.VarListAnchorMode
  use_row_key : Bool
  initial_est_pt : Double
  overscan_pt : Double
  viewport_h_pt : Double
}

///|
priv enum VarVlTestMsg {
  SetWin(Int32, Int32)
  SetActive(Int32)
  Activate(Int32)
  Prepend(Array[VarVlTestItem], Int32) // (new_items, max_keep)
  AppendItems(Array[VarVlTestItem], Int32) // (new_items, max_keep)
  BurstPrependGap(Int32) // pushes > max_keep single edits to force sliding-window gap
  LoadItems(Array[VarVlTestItem])
}

///|
fn make_var_vl_items(
  start_id : Int32,
  count : Int32,
  height_fn : (Int32) -> Float,
) -> Array[VarVlTestItem] {
  let out : Array[VarVlTestItem] = Array(capacity=count)
  for i = 0; i < count; i = i + 1 {
    let id_n = start_id + i
    out.push({
      id: (id_n + 1).to_uint64() * 0x9E37_79B9UL,
      height_pt: height_fn(i),
      label: "row-\{id_n}",
    })
  }
  out
}

///|
fn var_vl_test_app(
  list_key : UInt64,
) -> @element.App[VarVlTestState, VarVlTestMsg] {
  {
    update: fn(st, msg) {
      match msg {
        SetWin(s, e) => { ..st, win_s: s, win_e: e, }
        SetActive(r) => { ..st, active: r, }
        Activate(r) => { ..st, active: r, activated: r, }
        Prepend(new_items, max_keep) => {
          let merged : Array[VarVlTestItem] = Array(
            capacity=new_items.length() + st.items.length(),
          )
          for it in new_items {
            merged.push(it)
          }
          for it in st.items {
            merged.push(it)
          }
          let next_log = st.edit_log.push(
            Splice(0, 0, new_items.length()),
            max_keep~,
          )
          { ..st, items: merged, edit_log: next_log, }
        }
        AppendItems(new_items, max_keep) => {
          let merged = st.items.copy()
          for it in new_items {
            merged.push(it)
          }
          let next_log = st.edit_log.push(Append(new_items.length()), max_keep~)
          { ..st, items: merged, edit_log: next_log, }
        }
        BurstPrependGap(n) => {
          let mut cur_items = st.items.copy()
          let mut cur_log = st.edit_log
          for k = 0; k < n; k = k + 1 {
            let next_items : Array[VarVlTestItem] = Array(
              capacity=cur_items.length() + 1,
            )
            next_items.push({
              id: (900_000 + k).to_uint64() * 0x9E37_79B9UL,
              height_pt: 60.0,
              label: "gap-\{k}",
            })
            for it in cur_items {
              next_items.push(it)
            }
            cur_items = next_items
            cur_log = cur_log.push(Splice(0, 0, 1), max_keep=2)
          }
          { ..st, items: cur_items, edit_log: cur_log, }
        }
        LoadItems(new_items) =>
          {
            ..st,
            items: new_items,
            win_s: 0,
            win_e: if new_items.length() > 20 {
              20
            } else {
              new_items.length()
            },
            edit_log: st.edit_log.push(Reset(new_items.length())),
          }
      }
    },
    view: fn(st) {
      let rk : ((Int32) -> UInt64)? = if st.use_row_key {
        Some(fn(r) {
          if r >= 0 && r < st.items.length() {
            st.items[r].id
          } else {
            0UL
          }
        })
      } else {
        None
      }
      @element.div()
      .key_str("var-vl-root")
      .w_pt(400.0)
      .h_pt(Float::from_double(st.viewport_h_pt))
      .child(
        @element.virtual_list_var(
          list_key,
          st.items.length(),
          st.viewport_h_pt,
          st.win_s,
          st.win_e,
          fn(s, e) { SetWin(s, e) },
          fn(r) {
            let it = st.items[r]
            @element.div()
            .w(Pct(100.0))
            .h_pt(it.height_pt)
            .padding(4.0)
            .bg(@nb.Color::rgb(28, 34, 46))
            .child(@element.text(it.label, size_pt=13.0))
          },
          edit_log=st.edit_log,
          initial_est_pt=st.initial_est_pt,
          overscan_pt=st.overscan_pt,
          anchor_mode=st.anchor_mode,
          row_key?=rk,
          active_row=st.active,
          on_active=fn(r) { SetActive(r) },
          on_activate=fn(r) { Activate(r) },
        ).w_pt(380.0),
      )
    },
    on_host: fn(_) { None },
  }
}

///|
fn abs_f_diff(a : Float, b : Float) -> Float {
  if a > b {
    a - b
  } else {
    b - a
  }
}

///|
fn abs_d_diff(a : Double, b : Double) -> Double {
  if a > b {
    a - b
  } else {
    b - a
  }
}

///|
test "p33b_prepend_50_rows_and_scroll_up_zero_px_anchor_drift" {
  let list_key : UInt64 = 0x5033_3362_0000_0001UL
  let init_items = make_var_vl_items(1, 200, fn(i) {
    Float::from_int(28 + i % 5 * 24) // 28, 52, 76, 100, 124 pt
  })
  let rt = @element.Runtime::new(
    var_vl_test_app(list_key),
    {
      items: init_items,
      win_s: 0,
      win_e: 16,
      edit_log: @engine.VarListEditLog::empty(),
      active: 0,
      activated: -1,
      anchor_mode: TopAnchor,
      use_row_key: true,
      initial_est_pt: 40.0,
      overscan_pt: 240.0,
      viewport_h_pt: 400.0,
    },
    400.0,
    400.0,
    1.0,
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.NoopHostOutbound::new()
  let clip = @element.MemoryClipboard::new()

  // Initial mount & settle
  let _ = rt.frame_with_host([], 0UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  // Scroll down into the middle of the list (~1200 pt) and settle
  rt.request_scroll(list_key, 0.0, 1200.0)
  let _ = rt.frame_with_host([], 1_000UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  let _ = rt.frame_with_host([], 2_000UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })

  let vl_id = rt.scene().find_unique_by_key(list_key)
  assert_true(vl_id.is_present())
  // Pick the first row whose screen Y >= 0 (visible inside viewport) before prepend
  let before_children = rt.scene().var_vl_child_heights(vl_id)
  let ws_before = rt.state().win_s
  let mut anchor_item_id = 0UL
  let mut anchor_screen_y : Float = 0.0
  let mut anchor_row_before = -1
  for i = 0; i < before_children.length(); i = i + 1 {
    let cid = before_children[i].0
    let ar = rt.scene().abs_rect(cid).unwrap()
    if ar.y >= 0.0 && ar.y < 400.0 {
      anchor_row_before = ws_before + i
      anchor_item_id = rt.state().items[anchor_row_before].id
      anchor_screen_y = ar.y
      break
    }
  }
  assert_true(anchor_row_before >= 0 && anchor_item_id != 0UL)

  // Prepend 50 brand-new tall rows (140pt each, wildly larger than est_pt!)
  let prepended = make_var_vl_items(10_000, 50, fn(_) { 140.0 })
  rt.dispatch_msg(Prepend(prepended, 64))
  let _ = rt.frame_with_host([], 3_000UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  let _ = rt.frame_with_host([], 4_000UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })

  // Find the EXACT same content item (now at anchor_row_before + 50) and verify 0.0 px drift!
  let after_children = rt.scene().var_vl_child_heights(vl_id)
  let ws_after = rt.state().win_s
  let expected_row = anchor_row_before + 50
  assert_eq(rt.state().items[expected_row].id, anchor_item_id)
  let rel_idx = expected_row - ws_after
  assert_true(rel_idx >= 0 && rel_idx < after_children.length())
  let after_rect = rt.scene().abs_rect(after_children[rel_idx].0).unwrap()
  assert_true(abs_f_diff(after_rect.y, anchor_screen_y) <= (0.05 : Float))

  // Audit MUST report 0 Hard and 0 Warn (mounted heights match Fenwick index within 0.5pt)
  let rep = rt.audit_last_accepted()
  assert_eq(rep.hard_count(), 0)
  assert_eq(rep.warn_count(), 0)

  // Scroll UP into the newly prepended unmeasured 140pt rows: anchor MUST stay stable (0 px jump)
  // across measurement compensation!
  let mut t_ns = 10_000UL
  for _s = 0; _s < 4; _s = _s + 1 {
    t_ns = t_ns + 16_000_000UL
    let _ = rt.frame_with_host(
      [
        @engine.HostEvent::Scroll(
          1U,
          t_ns,
          Changed,
          None,
          true,
          0U,
          100.0,
          100.0,
          0.0,
          -180.0,
        ),
      ],
      t_ns,
      shaper,
      host,
      clip,
      fn(_) { @engine.SubmitResult::Accepted },
    )
  }
  // Record first visible row after scrolling up, then run an idle settle frame -> 0 px drift!
  let up_children = rt.scene().var_vl_child_heights(vl_id)
  let ws_up = rt.state().win_s
  let mut up_anchor_row = -1
  let mut up_anchor_y : Float = 0.0
  for i = 0; i < up_children.length(); i = i + 1 {
    let ar = rt.scene().abs_rect(up_children[i].0).unwrap()
    if ar.y >= 0.0 && ar.y < 400.0 {
      up_anchor_row = ws_up + i
      up_anchor_y = ar.y
      break
    }
  }
  assert_true(up_anchor_row >= 0 && up_anchor_row < expected_row)
  let _ = rt.frame_with_host([], t_ns + 16_000_000UL, shaper, host, clip, fn(
    _,
  ) {
    @engine.SubmitResult::Accepted
  })
  let up_after = rt.scene().var_vl_child_heights(vl_id)
  let up_rel = up_anchor_row - rt.state().win_s
  assert_true(up_rel >= 0 && up_rel < up_after.length())
  let up_after_rect = rt.scene().abs_rect(up_after[up_rel].0).unwrap()
  assert_true(abs_f_diff(up_after_rect.y, up_anchor_y) <= (0.05 : Float))
  assert_eq(rt.audit_last_accepted().warn_count(), 0)
}

///|
test "p33b_k10_convergence_within_3_frames_and_4target_deterministic_dump" {
  // Exit gate: initial_est_pt = 10.0, actual row height = 100.0 (k=10), 10,000 rows!
  // MUST converge est_pt -> 100.0 and mounted rows <= 12 within <= 3 frames, 0 Hard / 0 Warn!
  let list_key : UInt64 = 0x5033_3362_0000_0002UL
  let items = make_var_vl_items(0, 10_000, fn(_) { 100.0 })
  let rt = @element.Runtime::new(
    var_vl_test_app(list_key),
    {
      items,
      win_s: 0,
      win_e: 64,
      edit_log: @engine.VarListEditLog::empty(),
      active: -1,
      activated: -1,
      anchor_mode: TopAnchor,
      use_row_key: false,
      initial_est_pt: 10.0,
      overscan_pt: 240.0,
      viewport_h_pt: 400.0,
    },
    400.0,
    400.0,
    1.0,
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.NoopHostOutbound::new()
  let clip = @element.MemoryClipboard::new()

  let mut frames_run = 0
  for f = 0; f < 3; f = f + 1 {
    frames_run = frames_run + 1
    let _ = rt.frame_with_host(
      [],
      (f * 16_000_000).to_uint64(),
      shaper,
      host,
      clip,
      fn(_) { @engine.SubmitResult::Accepted },
    )
    if !rt.needs_tick() {
      break
    }
  }
  assert_true(frames_run <= 3)
  assert_true(!rt.needs_tick())
  assert_eq(rt.var_vl_est_pt(list_key), Some(100.0))
  let mounted = rt.state().win_e - rt.state().win_s
  assert_true(mounted > 0 && mounted <= 12)
  let vl_id = rt.scene().find_unique_by_key(list_key)
  let (tot, first, origin_d, total_h_d, cnt) = rt
    .scene()
    .var_vl_state(vl_id)
    .unwrap()
  assert_eq(tot, 10_000)
  assert_eq(first, 0)
  assert_eq(origin_d, 0.0)
  assert_eq(total_h_d, 1_000_000.0)
  assert_eq(cnt, mounted)
  let rep = rt.audit_last_accepted()
  assert_eq(rep.hard_count(), 0)
  assert_eq(rep.warn_count(), 0)
  // Deterministic dump_tree byte-for-byte parity across all 4 targets (wasm, wasm-gc, js, native)
  let dump = rt.scene().dump_tree()
  let mut h : UInt64 = 14695981039346656037UL
  for i = 0; i < dump.length(); i = i + 1 {
    h = (h ^ dump.code_unit_at(i).to_uint64()) * 1099511628211UL
  }
  assert_true(dump.length() > 100 && dump.contains("row-0"))
  // Verify exact deterministic layout coordinates (identical on all 4 targets)
  assert_true(dump.contains("rect=(0,0,380,100)"))
  assert_true(dump.contains("rect=(0,100,380,100)"))
  // Exact 4-target deterministic FNV-1a digest of dump_tree (wasm, wasm-gc, js, native)
  assert_eq(h, 16395529645731447117UL)
  // Run a fresh identical Runtime and verify byte-for-byte identical dump_tree
  let rt_dup = @element.Runtime::new(
    var_vl_test_app(list_key),
    {
      items: make_var_vl_items(0, 10_000, fn(_) { 100.0 }),
      win_s: 0,
      win_e: 64,
      edit_log: @engine.VarListEditLog::empty(),
      active: -1,
      activated: -1,
      anchor_mode: TopAnchor,
      use_row_key: false,
      initial_est_pt: 10.0,
      overscan_pt: 240.0,
      viewport_h_pt: 400.0,
    },
    400.0,
    400.0,
    1.0,
  )
  for f = 0; f < 3; f = f + 1 {
    let _ = rt_dup.frame_with_host(
      [],
      (f * 16_000_000).to_uint64(),
      shaper,
      host,
      clip,
      fn(_) { @engine.SubmitResult::Accepted },
    )
    if !rt_dup.needs_tick() {
      break
    }
  }
  assert_eq(rt_dup.scene().dump_tree(), dump)
}

///|
test "p33b_bottom_anchor_hysteresis_gap_recovery_ad_paging_persist_and_audit_warn" {
  // 1. BottomAnchor 4pt hysteresis: stays pinned at bottom on Append until user scrolls up > 4pt
  let chat_key : UInt64 = 0x5033_3362_0000_0003UL
  let chat_items = make_var_vl_items(0, 5, fn(_) { 60.0 }) // 300pt < 400pt viewport -> pinned!
  let rt = @element.Runtime::new(
    var_vl_test_app(chat_key),
    {
      items: chat_items,
      win_s: 0,
      win_e: 5,
      edit_log: @engine.VarListEditLog::empty(),
      active: 0,
      activated: -1,
      anchor_mode: BottomAnchor,
      use_row_key: true,
      initial_est_pt: 60.0,
      overscan_pt: 240.0,
      viewport_h_pt: 400.0,
    },
    400.0,
    400.0,
    1.0,
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.NoopHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let _ = rt.frame_with_host([], 0UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  // Append 20 tall messages (80pt each -> total = 300 + 1600 = 1900pt, max_sy = 1500pt)
  rt.dispatch_msg(AppendItems(make_var_vl_items(100, 20, fn(_) { 80.0 }), 64))
  let _ = rt.frame_with_host([], 1_000UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  let _ = rt.frame_with_host([], 2_000UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  let vl_id = rt.scene().find_unique_by_key(chat_key)
  let (_, sy_bot) = rt.scene().scroll_offset_d(vl_id).unwrap()
  let (_, _, _, tot_h1, _) = rt.scene().var_vl_state(vl_id).unwrap()
  assert_true(abs_d_diff(sy_bot, tot_h1 - 400.0) <= 0.5)

  // Scroll up by 200pt -> unpins BottomAnchor; appending 5 more messages MUST NOT yank to bottom!
  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Scroll(
        1U,
        3_000UL,
        Changed,
        None,
        true,
        0U,
        100.0,
        100.0,
        0.0,
        -200.0,
      ),
    ],
    3_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  let (_, sy_unpinned) = rt.scene().scroll_offset_d(vl_id).unwrap()
  assert_true(sy_unpinned < tot_h1 - 500.0)
  rt.dispatch_msg(AppendItems(make_var_vl_items(200, 5, fn(_) { 80.0 }), 64))
  let _ = rt.frame_with_host([], 4_000UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  let (_, sy_after_append) = rt.scene().scroll_offset_d(vl_id).unwrap()
  assert_true(abs_d_diff(sy_after_append, sy_unpinned) <= 0.5)

  // Scroll back within 2pt of bottom -> BottomAnchor re-pins and follows subsequent Append!
  let (_, _, _, tot_h2, _) = rt.scene().var_vl_state(vl_id).unwrap()
  rt.request_scroll(chat_key, 0.0, tot_h2 - 400.0 - 2.0)
  let _ = rt.frame_with_host([], 4_200UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  rt.dispatch_msg(AppendItems(make_var_vl_items(250, 3, fn(_) { 80.0 }), 64))
  let _ = rt.frame_with_host([], 4_400UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  let (_, _, _, tot_h3, _) = rt.scene().var_vl_state(vl_id).unwrap()
  let (_, sy_repinned) = rt.scene().scroll_offset_d(vl_id).unwrap()
  assert_true(abs_d_diff(sy_repinned, tot_h3 - 400.0) <= 0.5)
  // Scroll back up to mid-list for gap-recovery test
  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Scroll(
        1U,
        4_600UL,
        Changed,
        None,
        true,
        0U,
        100.0,
        100.0,
        0.0,
        -400.0,
      ),
    ],
    4_600UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )

  // 2. Sliding-window VarListEditLog gap recovery using content row_key
  //    Anchor before gap -> push 5 single edits with max_keep=2 (missed=5 > 2) -> re-anchors!
  let before_kids = rt.scene().var_vl_child_heights(vl_id)
  let mut gap_item_id = 0UL
  let mut gap_row_before = -1
  let mut gap_y_before : Float = 0.0
  for i = 0; i < before_kids.length(); i = i + 1 {
    let ar = rt.scene().abs_rect(before_kids[i].0).unwrap()
    if ar.y >= 0.0 && ar.y < 400.0 {
      gap_row_before = rt.state().win_s + i
      gap_item_id = rt.state().items[gap_row_before].id
      gap_y_before = ar.y
      break
    }
  }
  assert_true(gap_row_before >= 0)
  rt.dispatch_msg(BurstPrependGap(5))
  let _ = rt.frame_with_host([], 5_000UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  let _ = rt.frame_with_host([], 6_000UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  let gap_row_after = gap_row_before + 5
  assert_eq(rt.state().items[gap_row_after].id, gap_item_id)
  let gap_kids = rt.scene().var_vl_child_heights(vl_id)
  let gap_rel = gap_row_after - rt.state().win_s
  assert_true(gap_rel >= 0 && gap_rel < gap_kids.length())
  let gap_y_after = rt.scene().abs_rect(gap_kids[gap_rel].0).unwrap().y
  assert_true(abs_f_diff(gap_y_after, gap_y_before) <= (0.5 : Float))

  // 3. ActiveDescendant variable-height PageDown / Return activation + RevealActive
  //    Focus the list via pointer click, jump to row 0, then press PageDown & Return!
  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Pointer(1U, 7_000UL, 1U, Down, Primary, 0U, 50.0, 50.0),
      @engine.HostEvent::Pointer(1U, 7_100UL, 1U, Up, Primary, 0U, 50.0, 50.0),
    ],
    7_100UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_eq(rt.scene().focused_id(), vl_id)
  rt.dispatch_msg(SetActive(0))
  let _ = rt.frame_with_host([], 7_200UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  // PageDown (keycode 121): viewport 400pt over ~60-80pt rows -> steps by ~5-6 rows (NOT fixed 10)
  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Key(
        1U,
        7_300UL,
        121U,
        0U,
        Down,
        false,
        false,
        0U,
        0UL,
        "",
        [],
      ),
      @engine.HostEvent::Key(
        1U,
        7_400UL,
        36U,
        0U,
        Down,
        false,
        false,
        0U,
        0UL,
        "\r",
        [],
      ),
    ],
    7_400UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_true(rt.state().active >= 4 && rt.state().active <= 8)
  assert_eq(rt.state().activated, rt.state().active)

  // 4. PersistSlice export (row_h_bits == 0UL sentinel, zero duplicate PlainScroll) & async-wait restore
  rt.request_scroll(chat_key, 0.0, 740.0)
  let _ = rt.frame_with_host([], 8_000UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  let (_, sy_saved) = rt.scene().scroll_offset_d(vl_id).unwrap()
  let bundle = rt.export_persist_slice()
  let (_, _, ui_slice) = @element.decode_persist_bundle(bundle).unwrap()
  let mut var_anchor_count = 0
  let mut plain_dup_count = 0
  let mut saved_anchor_row = -1
  let mut saved_anchor_off = 0.0
  for sc in ui_slice.scrolls {
    match sc {
      VirtualListAnchor(k, fr, off_bits, rh_bits) if k == chat_key => {
        assert_eq(rh_bits, 0UL)
        saved_anchor_row = fr
        saved_anchor_off = off_bits.reinterpret_as_double()
        var_anchor_count = var_anchor_count + 1
      }
      PlainScroll(k, _, _) if k == chat_key =>
        plain_dup_count = plain_dup_count + 1
      _ => ()
    }
  }
  assert_eq(var_anchor_count, 1)
  assert_eq(plain_dup_count, 0)
  assert_true(saved_anchor_row > 0)

  // Restore into a fresh Runtime that starts EMPTY (async data load arrives on frame 2!)
  let rt2 = @element.Runtime::new(
    var_vl_test_app(chat_key),
    {
      items: [],
      win_s: 0,
      win_e: 0,
      edit_log: @engine.VarListEditLog::empty(),
      active: -1,
      activated: -1,
      anchor_mode: TopAnchor,
      use_row_key: true,
      initial_est_pt: 60.0,
      overscan_pt: 240.0,
      viewport_h_pt: 400.0,
    },
    400.0,
    400.0,
    1.0,
  )
  let _ = rt2.restore_persist_slice(bundle, max_vl_wait_frames=10)
  // Frame 0: still empty (0 items) -> restore holds pending
  let _ = rt2.frame_with_host([], 0UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  // Frame 1: async items arrive -> restore pins EXACT saved_anchor_row at screen Y = -saved_anchor_off!
  rt2.dispatch_msg(LoadItems(rt.state().items.copy()))
  let _ = rt2.frame_with_host([], 1_000UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  let _ = rt2.frame_with_host([], 2_000UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  let vl2_id = rt2.scene().find_unique_by_key(chat_key)
  let r2_kids = rt2.scene().var_vl_child_heights(vl2_id)
  let r2_rel = saved_anchor_row - rt2.state().win_s
  assert_true(r2_rel >= 0 && r2_rel < r2_kids.length())
  let r2_y = rt2.scene().abs_rect(r2_kids[r2_rel].0).unwrap().y
  assert_true(
    abs_f_diff(r2_y, Float::from_double(-saved_anchor_off)) <= (0.1 : Float),
  )
  assert_true(sy_saved > 0.0)

  // 4b. Sliding-window gap WITHOUT row_key honestly keeps scroll_y (no fake index remap, no crash)
  let no_rk_key : UInt64 = 0x5033_3362_0000_0004UL
  let rt_nork = @element.Runtime::new(
    var_vl_test_app(no_rk_key),
    {
      items: make_var_vl_items(0, 40, fn(_) { 60.0 }),
      win_s: 0,
      win_e: 15,
      edit_log: @engine.VarListEditLog::empty(),
      active: -1,
      activated: -1,
      anchor_mode: TopAnchor,
      use_row_key: false,
      initial_est_pt: 60.0,
      overscan_pt: 240.0,
      viewport_h_pt: 400.0,
    },
    400.0,
    400.0,
    1.0,
  )
  let _ = rt_nork.frame_with_host([], 0UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  rt_nork.request_scroll(no_rk_key, 0.0, 600.0)
  let _ = rt_nork.frame_with_host([], 1_000UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  let nork_id = rt_nork.scene().find_unique_by_key(no_rk_key)
  let (_, sy_nork_before) = rt_nork.scene().scroll_offset_d(nork_id).unwrap()
  rt_nork.dispatch_msg(BurstPrependGap(5))
  let _ = rt_nork.frame_with_host([], 2_000UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  let (_, sy_nork_after) = rt_nork.scene().scroll_offset_d(nork_id).unwrap()
  assert_true(abs_d_diff(sy_nork_after, sy_nork_before) <= 0.5)

  // 5. Negative audit_scene_ext check: > 0.5pt height divergence MUST report Warn!
  let base_pkt = rt.last_accepted_packet().unwrap()
  let sidecar = rt.last_accepted_sidecar()
  let bad_hs = rt
    .scene()
    .var_vl_child_heights(vl_id)
    .map(fn(p) { p.1 + (2.5 : Float) })
  rt.scene().set_var_vl_indexed_heights(vl_id, bad_hs)
  let bad_rep = @engine.audit_scene_ext(
    rt.scene(),
    base_pkt,
    sidecar,
    rt.effective_caps(),
  )
  assert_true(bad_rep.warn_count() > 0)
}

///|
priv enum ExtAdMsg {
  ExtSetInput(@engine.TextEditState)
  ExtSetWin(Int32, Int32)
  ExtSetActive(Int32)
}

///|
priv struct ExtAdState {
  input : @engine.TextEditState
  items : Array[VarVlTestItem]
  win_s : Int32
  win_e : Int32
  active : Int32
}

///|
test "p33b_round2_unconverged_tick_gap_scroll_restore_and_external_ad" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.NoopHostOutbound::new()
  let clip = @element.MemoryClipboard::new()

  // 1. Codex P1 #1: 400pt viewport, 0 overscan, initial 1 row / 100pt est,
  //    row 0 = 100pt, rows 1.. = 20pt. Driving strictly by needs_tick() MUST cover full 400pt viewport.
  let k_short : UInt64 = 0x5033_3362_0001_0001UL
  let rt_short = @element.Runtime::new(
    var_vl_test_app(k_short),
    {
      items: make_var_vl_items(0, 60, fn(i) {
        if i == 0 {
          100.0
        } else {
          20.0
        }
      }),
      win_s: 0,
      win_e: 1,
      edit_log: @engine.VarListEditLog::empty(),
      active: -1,
      activated: -1,
      anchor_mode: TopAnchor,
      use_row_key: false,
      initial_est_pt: 100.0,
      overscan_pt: 0.0,
      viewport_h_pt: 400.0,
    },
    400.0,
    400.0,
    1.0,
  )
  let mut ticks_short = 0
  let _ = rt_short.frame_with_host([], 0UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  while rt_short.needs_tick() && ticks_short < 10 {
    ticks_short = ticks_short + 1
    let _ = rt_short.frame_with_host(
      [],
      (ticks_short * 16_000_000).to_uint64(),
      shaper,
      host,
      clip,
      fn(_) { @engine.SubmitResult::Accepted },
    )
  }
  assert_true(!rt_short.needs_tick())
  let id_short = rt_short.scene().find_unique_by_key(k_short)
  let kids_short = rt_short.scene().var_vl_child_heights(id_short)
  let last_short_rect = rt_short
    .scene()
    .abs_rect(kids_short[kids_short.length() - 1].0)
    .unwrap()
  assert_true(last_short_rect.y + last_short_rect.h >= (400.0 : Float))

  // 1b. Claude P1-1: Tall (100pt) -> Short (10pt) jump via request_scroll converges via needs_tick()
  //     without stopping idle with a blank band.
  let k_jump : UInt64 = 0x5033_3362_0001_0002UL
  let rt_jump = @element.Runtime::new(
    var_vl_test_app(k_jump),
    {
      items: make_var_vl_items(0, 300, fn(i) {
        if i < 100 {
          100.0
        } else {
          10.0
        }
      }),
      win_s: 0,
      win_e: 12,
      edit_log: @engine.VarListEditLog::empty(),
      active: -1,
      activated: -1,
      anchor_mode: TopAnchor,
      use_row_key: false,
      initial_est_pt: 100.0,
      overscan_pt: 0.0,
      viewport_h_pt: 400.0,
    },
    400.0,
    400.0,
    1.0,
  )
  let _ = rt_jump.frame_with_host([], 0UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  // Jump into the 10pt short-row zone (past row 100 at y=10_000pt)
  rt_jump.request_scroll(k_jump, 0.0, 10_050.0)
  let _ = rt_jump.frame_with_host([], 16_000_000UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  let mut ticks_jump = 0
  while rt_jump.needs_tick() && ticks_jump < 10 {
    ticks_jump = ticks_jump + 1
    let _ = rt_jump.frame_with_host(
      [],
      ((ticks_jump + 1) * 16_000_000).to_uint64(),
      shaper,
      host,
      clip,
      fn(_) { @engine.SubmitResult::Accepted },
    )
  }
  assert_true(!rt_jump.needs_tick())
  let id_jump = rt_jump.scene().find_unique_by_key(k_jump)
  let kids_jump = rt_jump.scene().var_vl_child_heights(id_jump)
  let first_jump_rect = rt_jump.scene().abs_rect(kids_jump[0].0).unwrap()
  let last_jump_rect = rt_jump
    .scene()
    .abs_rect(kids_jump[kids_jump.length() - 1].0)
    .unwrap()
  assert_true(first_jump_rect.y <= (0.5 : Float))
  assert_true(last_jump_rect.y + last_jump_rect.h >= (400.0 : Float))

  // 2. Codex P1 #2: Keyless revision gap with 60pt rows and 10pt initial_est_pt MUST preserve sy=600
  //    (NOT rescale to 3600 after remeasurement!).
  let k_gap : UInt64 = 0x5033_3362_0001_0003UL
  let rt_gap = @element.Runtime::new(
    var_vl_test_app(k_gap),
    {
      items: make_var_vl_items(0, 100, fn(_) { 60.0 }),
      win_s: 0,
      win_e: 15,
      edit_log: @engine.VarListEditLog::empty(),
      active: -1,
      activated: -1,
      anchor_mode: TopAnchor,
      use_row_key: false,
      initial_est_pt: 10.0,
      overscan_pt: 240.0,
      viewport_h_pt: 400.0,
    },
    400.0,
    400.0,
    1.0,
  )
  let _ = rt_gap.frame_with_host([], 0UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  rt_gap.request_scroll(k_gap, 0.0, 600.0)
  let _ = rt_gap.frame_with_host([], 1_000UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  let id_gap = rt_gap.scene().find_unique_by_key(k_gap)
  let (_, sy_gap_before) = rt_gap.scene().scroll_offset_d(id_gap).unwrap()
  assert_true(abs_d_diff(sy_gap_before, 600.0) <= 0.5)
  rt_gap.dispatch_msg(BurstPrependGap(5))
  let _ = rt_gap.frame_with_host([], 2_000UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  let (_, sy_gap_after) = rt_gap.scene().scroll_offset_d(id_gap).unwrap()
  assert_true(abs_d_diff(sy_gap_after, 600.0) <= 0.5)

  // 3. Codex P1 #3: Explicit request_scroll(0) in the same frame as 50-row prepend MUST land at 0.0.
  let k_req : UInt64 = 0x5033_3362_0001_0004UL
  let rt_req = @element.Runtime::new(
    var_vl_test_app(k_req),
    {
      items: make_var_vl_items(0, 100, fn(_) { 60.0 }),
      win_s: 0,
      win_e: 15,
      edit_log: @engine.VarListEditLog::empty(),
      active: -1,
      activated: -1,
      anchor_mode: TopAnchor,
      use_row_key: true,
      initial_est_pt: 60.0,
      overscan_pt: 240.0,
      viewport_h_pt: 400.0,
    },
    400.0,
    400.0,
    1.0,
  )
  let _ = rt_req.frame_with_host([], 0UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  rt_req.request_scroll(k_req, 0.0, 600.0)
  let _ = rt_req.frame_with_host([], 1_000UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  rt_req.dispatch_msg(Prepend(make_var_vl_items(1000, 50, fn(_) { 60.0 }), 64))
  rt_req.request_scroll(k_req, 0.0, 0.0)
  let _ = rt_req.frame_with_host([], 2_000UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  let id_req = rt_req.scene().find_unique_by_key(k_req)
  let (_, sy_req) = rt_req.scene().scroll_offset_d(id_req).unwrap()
  assert_true(abs_d_diff(sy_req, 0.0) <= 0.5)

  // 4. Codex P1 #4 + Claude P2 #3: Persist y=600 restored into an initially empty BottomAnchor list
  //    of 100 x 60pt rows MUST end at ~600.0 (NOT 5600.0!), and fixed-anchor on var-VL emits mismatch warning.
  let k_bot : UInt64 = 0x5033_3362_0001_0005UL
  let rt_src = @element.Runtime::new(
    var_vl_test_app(k_bot),
    {
      items: make_var_vl_items(0, 100, fn(_) { 60.0 }),
      win_s: 0,
      win_e: 20,
      edit_log: @engine.VarListEditLog::empty(),
      active: -1,
      activated: -1,
      anchor_mode: BottomAnchor,
      use_row_key: true,
      initial_est_pt: 60.0,
      overscan_pt: 240.0,
      viewport_h_pt: 400.0,
    },
    400.0,
    400.0,
    1.0,
  )
  let _ = rt_src.frame_with_host([], 0UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  rt_src.request_scroll(k_bot, 0.0, 600.0)
  let _ = rt_src.frame_with_host([], 1_000UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  let bot_bundle = rt_src.export_persist_slice()

  let rt_dst = @element.Runtime::new(
    var_vl_test_app(k_bot),
    {
      items: [],
      win_s: 0,
      win_e: 0,
      edit_log: @engine.VarListEditLog::empty(),
      active: -1,
      activated: -1,
      anchor_mode: BottomAnchor,
      use_row_key: true,
      initial_est_pt: 60.0,
      overscan_pt: 240.0,
      viewport_h_pt: 400.0,
    },
    400.0,
    400.0,
    1.0,
  )
  let _ = rt_dst.restore_persist_slice(bot_bundle, max_vl_wait_frames=10)
  let _ = rt_dst.frame_with_host([], 0UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  rt_dst.dispatch_msg(LoadItems(make_var_vl_items(0, 100, fn(_) { 60.0 })))
  let _ = rt_dst.frame_with_host([], 1_000UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  let _ = rt_dst.frame_with_host([], 2_000UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  let id_dst = rt_dst.scene().find_unique_by_key(k_bot)
  let (_, sy_dst) = rt_dst.scene().scroll_offset_d(id_dst).unwrap()
  assert_true(abs_d_diff(sy_dst, 600.0) <= 0.5)

  // Fixed-anchor (row_h_bits != 0UL) restored against var-VL reports mismatch warning without misdecoding.
  let bad_slice : @engine.UiPersistSlice = {
    version: @engine.ui_persist_slice_version,
    focused_key: 0UL,
    scrolls: [
      VirtualListAnchor(
        k_bot,
        5,
        (0.0 : Double).reinterpret_as_uint64(),
        (20.0 : Double).reinterpret_as_uint64(),
      ),
    ],
  }
  let bad_bundle = @element.encode_persist_bundle(1, "", bad_slice)
  let _ = rt_dst.restore_persist_slice(bad_bundle, max_vl_wait_frames=5)
  let _ = rt_dst.frame_with_host([], 3_000UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  let rep_bad = rt_dst.last_restore_report().unwrap()
  assert_eq(rep_bad.applied_scrolls, 0)
  assert_true(rep_bad.warnings.length() >= 1)

  // 5. Codex P1 #5: External active_descendant(..., row_h=0.0) targeting a 400pt-viewport var-VL
  //    of 100pt rows MUST step PageDown by 4 rows (NOT 400/20 = 20!) and reveal cleanly.
  let k_ext_vl : UInt64 = 0x5033_3362_0001_0006UL
  let k_ext_in : UInt64 = 0x5033_3362_0001_0007UL
  let ext_app : @element.App[ExtAdState, ExtAdMsg] = {
    update: fn(st, msg) {
      match msg {
        ExtSetInput(v) => { ..st, input: v, }
        ExtSetWin(s, e) => { ..st, win_s: s, win_e: e, }
        ExtSetActive(r) => { ..st, active: r, }
      }
    },
    view: fn(st) {
      let s = st.win_s.clamp(min=0, max=st.items.length())
      let e = st.win_e.clamp(min=s, max=st.items.length())
      @element.div()
      .key_str("ext-ad-root")
      .w_pt(400.0)
      .h_pt(440.0)
      .child(
        @element.text_input(st.input, fn(next) { ExtSetInput(next) })
        .key(k_ext_in)
        .w_pt(400.0)
        .h_pt(40.0)
        .active_descendant(k_ext_vl, st.items.length(), st.active, 0.0, fn(r) {
          ExtSetActive(r)
        }),
      )
      .child(
        @element.virtual_list_var(
          k_ext_vl,
          st.items.length(),
          400.0,
          s,
          e,
          fn(ns, ne) { ExtSetWin(ns, ne) },
          fn(r) {
            let it = st.items[r]
            @element.div()
            .key(it.id)
            .w_pt(380.0)
            .h_pt(it.height_pt)
            .bg(@nb.Color::rgb(40, 40, 50))
          },
          initial_est_pt=100.0,
          overscan_pt=100.0,
        ).w_pt(400.0),
      )
    },
    on_host: fn(_) { None },
  }
  let rt_ad = @element.Runtime::new(
    ext_app,
    {
      input: @engine.TextEditState::new(),
      items: make_var_vl_items(0, 50, fn(_) { 100.0 }),
      win_s: 0,
      win_e: 8,
      active: 0,
    },
    400.0,
    440.0,
    1.0,
  )
  let _ = rt_ad.frame_with_host([], 0UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  // Click the external text_input at (20, 20) to focus it, then press PageDown (keycode 121)
  let _ = rt_ad.frame_with_host(
    [
      @engine.HostEvent::Pointer(1U, 1_000UL, 1U, Down, Primary, 0U, 20.0, 20.0),
      @engine.HostEvent::Pointer(1U, 1_100UL, 1U, Up, Primary, 0U, 20.0, 20.0),
    ],
    1_100UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  let _ = rt_ad.frame_with_host(
    [
      @engine.HostEvent::Key(
        1U,
        2_000UL,
        121U,
        0U,
        Down,
        false,
        false,
        0U,
        0UL,
        "",
        [],
      ),
    ],
    2_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_eq(rt_ad.state().active, 4)
  let ad_vl_id = rt_ad.scene().find_unique_by_key(k_ext_vl)
  let (_, ad_sy) = rt_ad.scene().scroll_offset_d(ad_vl_id).unwrap()
  assert_true(abs_d_diff(ad_sy, 100.0) <= 0.5)
}

///|
priv enum PagedVlMsg {
  PagedSetWin(Int32, Int32)
  PagedResetGap(Int32)
}

///|
priv struct PagedVlState {
  items : Array[VarVlTestItem]
  win_s : Int32
  win_e : Int32
  edit_log : @engine.VarListEditLog
  page_size : Int32
}

///|
priv enum FixedExtAdMsg {
  FixedSetInput(@engine.TextEditState)
  FixedSetBucket(Int32)
  FixedSetActive(Int32)
}

///|
priv struct FixedExtAdState {
  input : @engine.TextEditState
  bucket : Int32
  active : Int32
}

///|
test "p33b_round3_multiframe_pixel_anchor_paged_idle_and_fixed_ext_ad" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.NoopHostOutbound::new()
  let clip = @element.MemoryClipboard::new()

  // 1a. Codex P1 #1a: 3,000 rows (0..99 at 100pt, 100..2999 at 10pt), 400pt viewport, 0 overscan:
  //     request_scroll(10050) MUST retain PixelAnchor(10050) across all convergence frames and settle at 10050!
  let k_3k : UInt64 = 0x5033_3362_0002_0001UL
  let items_3k = make_var_vl_items(0, 3_000, fn(i) {
    if i < 100 {
      100.0
    } else {
      10.0
    }
  })
  let rt_3k = @element.Runtime::new(
    var_vl_test_app(k_3k),
    {
      items: items_3k,
      win_s: 0,
      win_e: 10,
      edit_log: @engine.VarListEditLog::empty(),
      active: -1,
      activated: -1,
      anchor_mode: TopAnchor,
      use_row_key: false,
      initial_est_pt: 100.0,
      overscan_pt: 0.0,
      viewport_h_pt: 400.0,
    },
    400.0,
    400.0,
    1.0,
  )
  let _ = rt_3k.frame_with_host([], 0UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  rt_3k.request_scroll(k_3k, 0.0, 10_050.0)
  let _ = rt_3k.frame_with_host([], 16_000_000UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  let mut t3k = 0
  while rt_3k.needs_tick() && t3k < 15 {
    t3k = t3k + 1
    let _ = rt_3k.frame_with_host(
      [],
      ((t3k + 1) * 16_000_000).to_uint64(),
      shaper,
      host,
      clip,
      fn(_) { @engine.SubmitResult::Accepted },
    )
  }
  assert_true(!rt_3k.needs_tick())
  let id_3k = rt_3k.scene().find_unique_by_key(k_3k)
  let (_, sy_3k) = rt_3k.scene().scroll_offset_d(id_3k).unwrap()
  assert_true(abs_d_diff(sy_3k, 10_050.0) <= 0.5)
  let kids_3k = rt_3k.scene().var_vl_child_heights(id_3k)
  let first_3k = rt_3k.scene().abs_rect(kids_3k[0].0).unwrap()
  let last_3k = rt_3k.scene().abs_rect(kids_3k[kids_3k.length() - 1].0).unwrap()
  assert_true(first_3k.y <= (0.5 : Float))
  assert_true(last_3k.y + last_3k.h >= (400.0 : Float))

  // 1b. Codex P1 #1b: Keyless rev jump +5 (max_keep=1, last Reset retained) at y=10050 MUST also hold 10050!
  let k_gap3k : UInt64 = 0x5033_3362_0002_0002UL
  let gap3k_app : @element.App[PagedVlState, PagedVlMsg] = {
    update: fn(st, msg) {
      match msg {
        PagedSetWin(s, e) => { ..st, win_s: s, win_e: e, }
        PagedResetGap(n) => {
          let mut lg = st.edit_log
          for _i = 0; _i < 5; _i = _i + 1 {
            lg = lg.push(Reset(n), max_keep=1)
          }
          { ..st, edit_log: lg, }
        }
      }
    },
    view: fn(st) {
      @element.div()
      .key_str("gap3k-root")
      .w_pt(400.0)
      .h_pt(400.0)
      .child(
        @element.virtual_list_var(
          k_gap3k,
          st.items.length(),
          400.0,
          st.win_s,
          st.win_e,
          fn(s, e) { PagedSetWin(s, e) },
          fn(r) {
            let it = st.items[r]
            @element.div()
            .w_pt(380.0)
            .h_pt(it.height_pt)
            .bg(@nb.Color::rgb(28, 34, 46))
          },
          edit_log=st.edit_log,
          initial_est_pt=100.0,
          overscan_pt=0.0,
        ).w_pt(380.0),
      )
    },
    on_host: fn(_) { None },
  }
  let rt_gap3k = @element.Runtime::new(
    gap3k_app,
    {
      items: items_3k,
      win_s: 0,
      win_e: 10,
      edit_log: @engine.VarListEditLog::empty(),
      page_size: 1,
    },
    400.0,
    400.0,
    1.0,
  )
  let _ = rt_gap3k.frame_with_host([], 0UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  rt_gap3k.request_scroll(k_gap3k, 0.0, 10_050.0)
  let _ = rt_gap3k.frame_with_host([], 16_000_000UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  let mut tg0 = 0
  while rt_gap3k.needs_tick() && tg0 < 15 {
    tg0 = tg0 + 1
    let _ = rt_gap3k.frame_with_host(
      [],
      ((tg0 + 1) * 16_000_000).to_uint64(),
      shaper,
      host,
      clip,
      fn(_) { @engine.SubmitResult::Accepted },
    )
  }
  rt_gap3k.dispatch_msg(PagedResetGap(3_000))
  let _ = rt_gap3k.frame_with_host([], 500_000_000UL, shaper, host, clip, fn(
    _,
  ) {
    @engine.SubmitResult::Accepted
  })
  let mut tg1 = 0
  while rt_gap3k.needs_tick() && tg1 < 15 {
    tg1 = tg1 + 1
    let _ = rt_gap3k.frame_with_host(
      [],
      500_000_000UL + (tg1 * 16_000_000).to_uint64(),
      shaper,
      host,
      clip,
      fn(_) { @engine.SubmitResult::Accepted },
    )
  }
  assert_true(!rt_gap3k.needs_tick())
  let id_gap3k = rt_gap3k.scene().find_unique_by_key(k_gap3k)
  let (_, sy_gap3k) = rt_gap3k.scene().scroll_offset_d(id_gap3k).unwrap()
  assert_true(abs_d_diff(sy_gap3k, 10_050.0) <= 0.5)

  // 2. Claude P1: A 50-row-paged app (superset window) MUST idle immediately with full coverage
  //    both initially and after a jump (NEVER spin forever via needs_tick()).
  let k_paged : UInt64 = 0x5033_3362_0002_0003UL
  let paged_app : @element.App[PagedVlState, PagedVlMsg] = {
    update: fn(st, msg) {
      match msg {
        PagedSetWin(s, e) => {
          let ps = st.page_size
          let n = st.items.length()
          let ps_s = s / ps * ps
          let ps_e = ((e + ps - 1) / ps * ps).clamp(min=ps_s, max=n)
          { ..st, win_s: ps_s, win_e: ps_e, }
        }
        PagedResetGap(_) => st
      }
    },
    view: fn(st) {
      @element.div()
      .key_str("paged-root")
      .w_pt(400.0)
      .h_pt(400.0)
      .child(
        @element.virtual_list_var(
          k_paged,
          st.items.length(),
          400.0,
          st.win_s,
          st.win_e,
          fn(s, e) { PagedSetWin(s, e) },
          fn(r) {
            let it = st.items[r]
            @element.div()
            .w_pt(380.0)
            .h_pt(it.height_pt)
            .bg(@nb.Color::rgb(28, 34, 46))
          },
          initial_est_pt=60.0,
          overscan_pt=240.0,
        ).w_pt(380.0),
      )
    },
    on_host: fn(_) { None },
  }
  let rt_paged = @element.Runtime::new(
    paged_app,
    {
      items: make_var_vl_items(0, 500, fn(_) { 60.0 }),
      win_s: 0,
      win_e: 50,
      edit_log: @engine.VarListEditLog::empty(),
      page_size: 50,
    },
    400.0,
    400.0,
    1.0,
  )
  let _ = rt_paged.frame_with_host([], 0UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  assert_true(!rt_paged.needs_tick())
  rt_paged.request_scroll(k_paged, 0.0, 12_000.0)
  let _ = rt_paged.frame_with_host([], 16_000_000UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  let mut tp = 0
  while rt_paged.needs_tick() && tp < 10 {
    tp = tp + 1
    let _ = rt_paged.frame_with_host(
      [],
      ((tp + 1) * 16_000_000).to_uint64(),
      shaper,
      host,
      clip,
      fn(_) { @engine.SubmitResult::Accepted },
    )
  }
  assert_true(tp <= 2)
  assert_true(!rt_paged.needs_tick())
  let id_paged = rt_paged.scene().find_unique_by_key(k_paged)
  let kids_paged = rt_paged.scene().var_vl_child_heights(id_paged)
  let first_p = rt_paged.scene().abs_rect(kids_paged[0].0).unwrap()
  let last_p = rt_paged
    .scene()
    .abs_rect(kids_paged[kids_paged.length() - 1].0)
    .unwrap()
  assert_true(first_p.y <= (0.5 : Float))
  assert_true(last_p.y + last_p.h >= (400.0 : Float))

  // 3. Codex P1 #3: External active_descendant(..., row_h=0.0) on a FIXED 20pt VirtualList
  //    MUST preserve HEAD's 20pt fallback: 400pt viewport -> PageDown reaches row 20 & reveals it!
  let k_fix_vl : UInt64 = 0x5033_3362_0002_0004UL
  let k_fix_in : UInt64 = 0x5033_3362_0002_0005UL
  let fix_app : @element.App[FixedExtAdState, FixedExtAdMsg] = {
    update: fn(st, msg) {
      match msg {
        FixedSetInput(v) => { ..st, input: v, }
        FixedSetBucket(b) => { ..st, bucket: b, }
        FixedSetActive(r) => { ..st, active: r, }
      }
    },
    view: fn(st) {
      @element.div()
      .key_str("fix-ad-root")
      .w_pt(400.0)
      .h_pt(440.0)
      .child(
        @element.text_input(st.input, fn(next) { FixedSetInput(next) })
        .key(k_fix_in)
        .w_pt(400.0)
        .h_pt(40.0)
        .active_descendant(k_fix_vl, 100, st.active, 0.0, fn(r) {
          FixedSetActive(r)
        }),
      )
      .child(
        @element.virtual_list(
          k_fix_vl,
          100,
          20.0,
          400.0,
          st.bucket,
          fn(b) { FixedSetBucket(b) },
          fn(r) {
            @element.div()
            .w_pt(380.0)
            .h_pt(20.0)
            .child(@element.text("f-\{r}", size_pt=12.0))
          },
        ).w_pt(400.0),
      )
    },
    on_host: fn(_) { None },
  }
  let rt_fix = @element.Runtime::new(
    fix_app,
    { input: @engine.TextEditState::new(), bucket: 0, active: 0, },
    400.0,
    440.0,
    1.0,
  )
  let _ = rt_fix.frame_with_host([], 0UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  let _ = rt_fix.frame_with_host(
    [
      @engine.HostEvent::Pointer(1U, 1_000UL, 1U, Down, Primary, 0U, 20.0, 20.0),
      @engine.HostEvent::Pointer(1U, 1_100UL, 1U, Up, Primary, 0U, 20.0, 20.0),
    ],
    1_100UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  let _ = rt_fix.frame_with_host(
    [
      @engine.HostEvent::Key(
        1U,
        2_000UL,
        121U,
        0U,
        Down,
        false,
        false,
        0U,
        0UL,
        "",
        [],
      ),
    ],
    2_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_eq(rt_fix.state().active, 20)
  let fix_vl_id = rt_fix.scene().find_unique_by_key(k_fix_vl)
  let (_, fix_sy) = rt_fix.scene().scroll_offset_d(fix_vl_id).unwrap()
  assert_true(abs_d_diff(fix_sy, 20.0) <= 0.5)

  // 4. Codex Round-3 P1: Mid-convergence sliding-window gap with row_key enabled MUST re-anchor
  //    to the live unconverged frame's row (NOT stale row 0 -> 5!).
  let k_mid : UInt64 = 0x5033_3362_0002_0006UL
  let rt_mid = @element.Runtime::new(
    var_vl_test_app(k_mid),
    {
      items: make_var_vl_items(0, 3_000, fn(i) {
        if i < 100 {
          100.0
        } else {
          10.0
        }
      }),
      win_s: 0,
      win_e: 10,
      edit_log: @engine.VarListEditLog::empty(),
      active: -1,
      activated: -1,
      anchor_mode: TopAnchor,
      use_row_key: true,
      initial_est_pt: 100.0,
      overscan_pt: 0.0,
      viewport_h_pt: 400.0,
    },
    400.0,
    400.0,
    1.0,
  )
  let _ = rt_mid.frame_with_host([], 0UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  rt_mid.request_scroll(k_mid, 0.0, 10_050.0)
  let _ = rt_mid.frame_with_host([], 16_000_000UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  assert_true(rt_mid.needs_tick())
  let (_, _, mid_slice_before) = @element.decode_persist_bundle(
    rt_mid.export_persist_slice(),
  ).unwrap()
  let mut anchor_before = -1
  for sc in mid_slice_before.scrolls {
    match sc {
      VirtualListAnchor(k, fr, _, _) if k == k_mid => anchor_before = fr
      _ => ()
    }
  }
  assert_true(anchor_before >= 100)
  // Prepend 5 rows via BurstPrependGap (max_keep=2) BEFORE convergence finishes!
  rt_mid.dispatch_msg(BurstPrependGap(5))
  let _ = rt_mid.frame_with_host([], 32_000_000UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  let mut tmid = 0
  while rt_mid.needs_tick() && tmid < 20 {
    tmid = tmid + 1
    let _ = rt_mid.frame_with_host(
      [],
      32_000_000UL + (tmid * 16_000_000).to_uint64(),
      shaper,
      host,
      clip,
      fn(_) { @engine.SubmitResult::Accepted },
    )
  }
  assert_true(!rt_mid.needs_tick())
  let (_, _, mid_slice_after) = @element.decode_persist_bundle(
    rt_mid.export_persist_slice(),
  ).unwrap()
  let mut anchor_after = -1
  for sc in mid_slice_after.scrolls {
    match sc {
      VirtualListAnchor(k, fr, _, _) if k == k_mid => anchor_after = fr
      _ => ()
    }
  }
  assert_eq(anchor_after, anchor_before + 5)
}
