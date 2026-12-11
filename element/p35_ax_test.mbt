///|
priv struct P35AxState {
  clicks : Int32
  title : String
  field_a : @engine.TextEditState
  field_b : @engine.TextEditState
  multiline : @engine.TextEditState
  show_modal : Bool
  show_exiting : Bool
  disable_btn : Bool
  hide_group : Bool
  var_win_s : Int32
  var_win_e : Int32
}

///|
priv enum P35AxMsg {
  AxClicked
  AxEditA(@engine.TextEditState)
  AxEditB(@engine.TextEditState)
  AxEditM(@engine.TextEditState)
  AxSetModal(Bool)
  AxSetDisable(Bool)
  AxSetVarWin(Int32, Int32)
}

///|
fn p35_ax_app() -> @element.App[P35AxState, P35AxMsg] {
  {
    update: fn(st, msg) {
      match msg {
        AxClicked => { ..st, clicks: st.clicks + 1, }
        AxEditA(es) => { ..st, field_a: es, }
        AxEditB(es) => { ..st, field_b: es, }
        AxEditM(es) => { ..st, multiline: es, }
        AxSetModal(v) => { ..st, show_modal: v, }
        AxSetDisable(v) => { ..st, disable_btn: v, }
        AxSetVarWin(s, e) => { ..st, var_win_s: s, var_win_e: e, }
      }
    },
    view: fn(st) {
      let mut btn = @element.div()
        .key_str("ax-btn")
        .w_pt(100.0)
        .h_pt(30.0)
        .focusable()
        .on_click(AxClicked)
        .child(@element.text("Submit", size_pt=12.0))
        .child(@element.text("Now", size_pt=12.0))
      if st.disable_btn {
        btn = btn.disabled()
      }
      // Mapped subtree verifies Element::map carries ax_role_flags & ax_label
      let mapped_badge = @element.div()
        .key_str("ax-mapped")
        .w_pt(40.0)
        .h_pt(20.0)
        .ax(role=Button, label="MappedBtn")
        .map(fn(_u : Unit) { AxClicked })

      let mut secret_grp = @element.div()
        .key_str("ax-hidden-grp")
        .w_pt(40.0)
        .h_pt(20.0)
        .child(@element.text("ShouldNotExport", size_pt=12.0))
      if st.hide_group {
        secret_grp = secret_grp.ax_hidden()
      }

      // Zero-area focusable sentinel verifies zero-area focused node preservation (§4.1.1)
      let zero_focus = @element.div()
        .key_str("ax-zero-focus")
        .w_pt(0.0)
        .h_pt(0.0)
        .focusable()
        .ax_label("ZeroAreaFocus")

      let tf_a = @element.text_input(st.field_a, fn(es) { AxEditA(es) })
        .key_str("ax-tf-a")
        .w_pt(180.0)
        .h_pt(28.0)
        .ax_label("FieldA")
      let tf_b = @element.text_input(st.field_b, fn(es) { AxEditB(es) })
        .key_str("ax-tf-b")
        .w_pt(180.0)
        .h_pt(28.0)
        .ax_label("FieldB")
      let ta = @element.text_input(
          st.multiline,
          fn(es) { AxEditM(es) },
          multiline=true,
        )
        .key_str("ax-ta")
        .w_pt(180.0)
        .h_pt(60.0)
        .ax_label("Notes")

      // Variable-height VirtualList verifying List + Row absolute row_index / row_count
      let vvl = @element.virtual_list_var(
        @element.hash_key_str("ax-var-vl"),
        250,
        60.0,
        st.var_win_s,
        st.var_win_e,
        fn(s, e) { AxSetVarWin(s, e) },
        fn(r) {
          @element.div()
          .w_pt(160.0)
          .h_pt(20.0)
          .child(@element.text("Row #\{r}", size_pt=12.0))
        },
        initial_est_pt=20.0,
        overscan_pt=0.0,
      ).w_pt(160.0)

      let main_root = @element.div()
        .key_str("ax-root")
        .w_pt(400.0)
        .h_pt(400.0)
        .child(@element.text(st.title, size_pt=14.0).key_str("ax-title"))
        .child(btn)
        .child(mapped_badge)
        .child(secret_grp)
        .child(zero_focus)
        .child(tf_a)
        .child(tf_b)
        .child(ta)
        .child(vvl)

      let layers : Array[@element.OverlayEntry[P35AxMsg]] = []
      if st.show_exiting {
        layers.push(
          @element.overlay_entry(
            @element.hash_key_str("ax-exiting-ov"),
            @element.div()
            .key_str("ax-exiting-body")
            .w_pt(100.0)
            .h_pt(40.0)
            .ax(role=Menu, label="ExitingMenu")
            .child(@element.text("GhostText", size_pt=12.0)),
            phase=Exiting,
          ),
        )
      }
      if st.show_modal {
        layers.push(
          @element.overlay_entry(
            @element.hash_key_str("ax-modal-ov"),
            @element.div()
            .key_str("ax-dialog-body")
            .w_pt(200.0)
            .h_pt(100.0)
            .ax(role=Dialog, label="ConfirmDialog")
            .child(
              @element.div()
              .key_str("ax-dialog-ok")
              .w_pt(80.0)
              .h_pt(28.0)
              .focusable()
              .on_click(AxClicked)
              .child(@element.text("OK", size_pt=12.0)),
            ),
            modal=true,
            autofocus=true,
          ),
        )
      }
      @element.layer_stack(main_root, layers)
    },
    on_host: fn(_) { None },
  }
}

///|
test "p35_ax_tree_roles_idle_activation_baseline_retry_and_actions" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let icon_port = @engine.DeterministicIconPort::new()
  let host = @element.NoopHostOutbound::new()
  let clip = @element.MemoryClipboard::new()

  let init : P35AxState = {
    clicks: 0,
    title: "Hello AX",
    field_a: @engine.TextEditState::new(text="Alpha"),
    field_b: @engine.TextEditState::new(text="Beta"),
    multiline: @engine.TextEditState::new(text="Line1\nLine2"),
    show_modal: false,
    show_exiting: true,
    disable_btn: false,
    hide_group: true,
    var_win_s: 10,
    var_win_e: 13,
  }
  let rt = @element.Runtime::new(p35_ax_app(), init, 400.0, 400.0, 1.0)
  rt.set_host_caps(@engine.host_cap_all)

  // 1. Frame 1 Accepted while AX capture is OFF
  assert_eq(
    rt.frame_with_host_ext([], 1_000UL, shaper, icon_port, host, clip, fn(
      _,
      _,
    ) {
      Accepted
    }),
    Some(Accepted),
  )
  let (_, _, enc0) = rt.stats()

  // 2. Idle zero-submit activation materializes full AxSnapshot without encoding another frame!
  rt.set_ax_capture(true)
  let snap1 = rt.capture_ax_snapshot().unwrap()
  let (_, _, enc1) = rt.stats()
  assert_eq(enc1, enc0)

  let pkt1 = rt.encode_next_ax_packet(snap1)
  let dec1 = @element.decode_nbax_v1(pkt1.bytes).unwrap()
  assert_eq(dec1.rev, 1U)
  assert_true(!dec1.tree_truncated)
  assert_true(!dec1.str_truncated)
  rt.commit_ax_publish_success(pkt1.next_published_values)

  // Verify inferred roles, Element::map passthrough, editable_text suppression, hidden/exiting exclusion, VL rows
  let mut btn_pk = 0UL
  let mut mapped_ok = false
  let mut tf_a_pk = 0UL
  let mut tf_b_pk = 0UL
  let mut saw_ta = false
  let mut saw_list = false
  let vl_rows : Array[Int32] = []
  for nd in dec1.nodes {
    assert_true(nd.label != "ShouldNotExport")
    assert_true(nd.label != "GhostText")
    assert_true(nd.label != "ExitingMenu")
    // Internal ctrl_editable_text must be suppressed (no StaticText with "Alpha"/"Beta"/"Line1\nLine2")
    if nd.role is StaticText {
      assert_true(nd.label != "Alpha")
      assert_true(nd.label != "Beta")
      assert_true(nd.label != "Line1\nLine2")
    }
    if nd.role is Button && nd.label == "Submit Now" {
      btn_pk = nd.packed_id
      assert_true((nd.flags & @element.ax_node_flag_press) != 0U)
      assert_true((nd.flags & @element.ax_node_flag_enabled) != 0U)
    }
    if nd.role is Button && nd.label == "MappedBtn" {
      mapped_ok = true
    }
    if nd.role is TextField && nd.label == "FieldA" {
      tf_a_pk = nd.packed_id
      assert_eq(nd.value_mode, @element.ax_value_mode_inline)
      assert_eq(nd.inline_value, "Alpha")
      assert_eq(nd.value_total_cu, 5U)
      assert_true((nd.flags & @element.ax_node_flag_settable) != 0U)
    }
    if nd.role is TextField && nd.label == "FieldB" {
      tf_b_pk = nd.packed_id
      assert_eq(nd.value_mode, @element.ax_value_mode_inline)
      assert_eq(nd.inline_value, "Beta")
    }
    if nd.role is TextArea && nd.label == "Notes" {
      saw_ta = true
      assert_eq(nd.inline_value, "Line1\nLine2")
    }
    if nd.role is List && nd.row_count == 250 {
      saw_list = true
    }
    if nd.role is Row && nd.row_count == 250 {
      vl_rows.push(nd.row_index)
    }
  }
  assert_true(btn_pk != 0UL)
  assert_true(mapped_ok)
  assert_true(tf_a_pk != 0UL)
  assert_true(tf_b_pk != 0UL)
  assert_true(saw_ta)
  assert_true(saw_list)
  assert_true(vl_rows.length() >= 3)
  // Row indices match materialized window start
  assert_eq(vl_rows[0], 0)

  // 3. Throttled A -> B[throttled, not published] -> B MUST emit Inline(B) rather than Unchanged(A),
  //    while untouched FieldB emits Unchanged (NOT Empty)!
  rt.dispatch_msg(AxEditA(@engine.TextEditState::new(text="Bravo")))
  assert_eq(
    rt.frame_with_host_ext([], 2_000UL, shaper, icon_port, host, clip, fn(
      _,
      _,
    ) {
      Accepted
    }),
    Some(Accepted),
  )
  // Simulate throttled skip (do NOT publish frame 2!) followed by frame 3 where FieldA stays "Bravo".
  rt.dispatch_msg(AxClicked)
  assert_eq(
    rt.frame_with_host_ext([], 3_000UL, shaper, icon_port, host, clip, fn(
      _,
      _,
    ) {
      Accepted
    }),
    Some(Accepted),
  )
  let snap3 = rt.capture_ax_snapshot().unwrap()
  let pkt3 = rt.encode_next_ax_packet(snap3)
  let dec3 = @element.decode_nbax_v1(pkt3.bytes).unwrap()
  for nd in dec3.nodes {
    if nd.packed_id == tf_a_pk {
      // Host baseline is still "Alpha", so "Bravo" MUST be Inline (1), never Unchanged (2)!
      assert_eq(nd.value_mode, @element.ax_value_mode_inline)
      assert_eq(nd.inline_value, "Bravo")
    }
    if nd.packed_id == tf_b_pk {
      // Untouched non-focused FieldB MUST be Unchanged (2), preserving "Beta" in host store!
      assert_eq(nd.value_mode, @element.ax_value_mode_unchanged)
      assert_eq(nd.value_total_cu, 4U)
    }
  }
  // Simulate failed host publish -> reset baseline -> next encode MUST emit Inline for FieldB too!
  rt.reset_ax_publish_baseline()
  let pkt3_full = rt.encode_next_ax_packet(snap3)
  let dec3_full = @element.decode_nbax_v1(pkt3_full.bytes).unwrap()
  for nd in dec3_full.nodes {
    if nd.packed_id == tf_b_pk {
      assert_eq(nd.value_mode, @element.ax_value_mode_inline)
      assert_eq(nd.inline_value, "Beta")
    }
  }
  rt.commit_ax_publish_success(pkt3_full.next_published_values)

  // 4. Retry MUST NOT overwrite last_accepted_ax_snapshot with candidate geometry!
  rt.dispatch_msg(AxSetDisable(true))
  assert_eq(
    rt.frame_with_host_ext([], 4_000UL, shaper, icon_port, host, clip, fn(
      _,
      _,
    ) {
      Retry
    }),
    Some(Retry),
  )
  let (_, _, stale_after_retry) = rt.ax_snapshot_token()
  assert_true(stale_after_retry)
  // Double-verification: live Scene already disabled btn_pk during reconcile, so Press MUST be rejected!
  assert_true(!rt.apply_ax_action(Press(btn_pk)))

  // Re-enable and accept; verify Press, Focus, and SetValue work cleanly!
  rt.dispatch_msg(AxSetDisable(false))
  assert_eq(
    rt.frame_with_host_ext([], 5_000UL, shaper, icon_port, host, clip, fn(
      _,
      _,
    ) {
      Accepted
    }),
    Some(Accepted),
  )
  let c0 = rt.state().clicks
  assert_true(rt.apply_ax_action(Press(btn_pk)))
  assert_eq(rt.state().clicks, c0 + 1)
  assert_true(rt.apply_ax_action(Focus(tf_a_pk)))
  assert_true(rt.apply_ax_action(SetValue(tf_a_pk, "Charlie")))
  assert_eq(rt.state().field_a.text, "Charlie")
  // Unknown / zero IDs rejected
  assert_true(!rt.apply_ax_action(Press(0UL)))
  assert_true(!rt.apply_ax_action(Press(0xDEADBEEFUL)))

  // 5. Modal Dialog hides inert background and rejects AX actions targeting inert buttons!
  rt.dispatch_msg(AxSetModal(true))
  assert_eq(
    rt.frame_with_host_ext([], 6_000UL, shaper, icon_port, host, clip, fn(
      _,
      _,
    ) {
      Accepted
    }),
    Some(Accepted),
  )
  let snap_modal = rt.capture_ax_snapshot().unwrap()
  let mut saw_dlg = false
  let mut saw_bg_btn = false
  for nd in snap_modal.nodes {
    if nd.role is Dialog && nd.label == "ConfirmDialog" {
      saw_dlg = true
    }
    if nd.packed_id == btn_pk {
      saw_bg_btn = true
    }
  }
  assert_true(saw_dlg)
  assert_true(!saw_bg_btn)
  assert_true(!rt.apply_ax_action(Press(btn_pk)))

  // 6. Zero-area focused node preservation when modal closes and zero-area node receives focus
  rt.dispatch_msg(AxSetModal(false))
  assert_eq(
    rt.frame_with_host_ext([], 7_000UL, shaper, icon_port, host, clip, fn(
      _,
      _,
    ) {
      Accepted
    }),
    Some(Accepted),
  )
  let z_id = rt
    .scene()
    .find_unique_by_key(@element.hash_key_str("ax-zero-focus"))
  assert_true(z_id.is_present())
  assert_true(rt.scene().ax_set_focused(z_id))
  assert_eq(
    rt.frame_with_host_ext([], 8_000UL, shaper, icon_port, host, clip, fn(
      _,
      _,
    ) {
      Accepted
    }),
    Some(Accepted),
  )
  let snap_z = rt.capture_ax_snapshot().unwrap()
  assert_true(snap_z.focused_idx >= 0)
  assert_eq(snap_z.nodes[snap_z.focused_idx].label, "ZeroAreaFocus")
  assert_eq(snap_z.nodes[snap_z.focused_idx].rect.w, (0.0 : Float))
}

///|
test "p35_nbax_labels_9000x256_surrogate_safe_and_256x64kib_external_spill" {
  // Fixture A (§4.1.3 & §5): 9,000 buttons with 256-CU labels (including surrogate pairs!)
  // MUST fit within the 2 MiB label sub-budget (4,096 full 256-CU labels), prioritize the
  // focused ancestor chain, truncate remaining labels on UTF-16 scalar boundaries, set str_truncated,
  // and stay <= 16 MiB!
  let sb_emoji = StringBuilder()
  for _i = 0; _i < 128; _i = _i + 1 {
    sb_emoji.write_char('😀') // 128 * 2 = 256 UTF-16 code units!
  }
  let lbl_256 = sb_emoji.to_string()
  assert_eq(lbl_256.length(), 256)

  let nodes_lbl : Array[@element.AxSnapshotNode] = Array(capacity=9001)
  nodes_lbl.push({
    packed_id: 1UL,
    parent_idx: -1,
    role: Group,
    rect: @nb.Rect::new(0.0, 0.0, 1000.0, 1000.0),
    label: "Root",
    value: "",
    sel_start: 0,
    sel_len: 0,
    enabled: true,
    focused: false,
    pressable: false,
    settable: false,
    row_index: -1,
    row_count: 0,
  })
  // Put focused node at the very end (#9000) to prove focused ancestor chain gets label priority!
  for i = 0; i < 9000; i = i + 1 {
    let is_foc = i == 8999
    nodes_lbl.push({
      packed_id: (i + 2).to_uint64(),
      parent_idx: 0,
      role: Button,
      rect: @nb.Rect::new(0.0, Float::from_int(i), 100.0, 20.0),
      label: if is_foc {
        "FocusedTail😀"
      } else {
        lbl_256
      },
      value: "",
      sel_start: 0,
      sel_len: 0,
      enabled: true,
      focused: is_foc,
      pressable: true,
      settable: false,
      row_index: -1,
      row_count: 0,
    })
  }
  let snap_lbl : @element.AxSnapshot = {
    frame_id: 1U,
    focused_idx: 9000,
    nodes: nodes_lbl,
    tree_truncated: false,
  }
  let pkt_lbl = @element.encode_nbax_v1(snap_lbl, 1U, Map([]))
  assert_true(pkt_lbl.str_truncated)
  assert_true(!pkt_lbl.tree_truncated)
  assert_true(pkt_lbl.bytes.length() <= @element.nbax_max_total_bytes)
  let dec_lbl = @element.decode_nbax_v1(pkt_lbl.bytes).unwrap()
  assert_eq(dec_lbl.nodes.length(), 9001)
  assert_true(dec_lbl.str_truncated)
  // Focused tail node MUST retain its complete label without truncation!
  assert_eq(dec_lbl.nodes[9000].label, "FocusedTail😀")
  // Verify NO truncated emoji label split a surrogate pair (every non-empty label has even CU length!)
  let mut full_count = 0
  let mut trunc_count = 0
  for i = 1; i < 9000; i = i + 1 {
    let l = dec_lbl.nodes[i].label.length()
    assert_eq(l % 2, 0)
    if l == 256 {
      full_count = full_count + 1
    } else {
      trunc_count = trunc_count + 1
    }
  }
  assert_true(full_count >= 4090 && full_count <= 4096)
  assert_true(trunc_count > 4900)

  // Fixture B (§4.1.3 & §5): 256 × 64 KiB changed text fields (16 MiB raw values total!)
  // MUST spill overflow values to ExternalStore without exceeding the 4 MiB pool or 16 MiB packet!
  let sb_64k = StringBuilder()
  for _i = 0; _i < 32_768; _i = _i + 1 {
    sb_64k.write_char('A')
  }
  let val_64k = sb_64k.to_string()
  assert_eq(val_64k.length(), 32_768)

  let nodes_val : Array[@element.AxSnapshotNode] = Array(capacity=257)
  nodes_val.push({
    packed_id: 1UL,
    parent_idx: -1,
    role: Group,
    rect: @nb.Rect::new(0.0, 0.0, 500.0, 500.0),
    label: "",
    value: "",
    sel_start: 0,
    sel_len: 0,
    enabled: true,
    focused: false,
    pressable: false,
    settable: false,
    row_index: -1,
    row_count: 0,
  })
  for i = 0; i < 256; i = i + 1 {
    nodes_val.push({
      packed_id: (i + 2).to_uint64(),
      parent_idx: 0,
      role: TextArea,
      rect: @nb.Rect::new(0.0, Float::from_int(i), 200.0, 20.0),
      label: "F\{i}",
      value: val_64k,
      sel_start: 0,
      sel_len: 10,
      enabled: true,
      focused: i == 0,
      pressable: false,
      settable: true,
      row_index: -1,
      row_count: 0,
    })
  }
  let snap_val : @element.AxSnapshot = {
    frame_id: 2U,
    focused_idx: 1,
    nodes: nodes_val,
    tree_truncated: false,
  }
  let pkt_val = @element.encode_nbax_v1(snap_val, 2U, Map([]))
  assert_true(pkt_val.bytes.length() <= @element.nbax_max_total_bytes)
  // First ~63 fit in the 4 MiB pool inline, remaining ~193 spill to ExternalStore!
  assert_true(pkt_val.external_values.length() >= 190)
  let dec_val = @element.decode_nbax_v1(pkt_val.bytes).unwrap()
  let mut inline_cnt = 0
  let mut ext_cnt = 0
  for i = 1; i <= 256; i = i + 1 {
    let nd = dec_val.nodes[i]
    assert_eq(nd.value_total_cu, 32_768U)
    if nd.value_mode == @element.ax_value_mode_inline {
      inline_cnt = inline_cnt + 1
    } else if nd.value_mode == @element.ax_value_mode_external {
      ext_cnt = ext_cnt + 1
    }
  }
  assert_eq(inline_cnt + ext_cnt, 256)
  assert_eq(ext_cnt, pkt_val.external_values.length())

  // Fixture C: structural truncation preserves focused ancestor chain even when focused node is last!
  let trunc_snap = @element.truncate_ax_snapshot_nodes(snap_val, max_nodes=10)
  assert_true(trunc_snap.tree_truncated)
  assert_eq(trunc_snap.nodes.length(), 10)
  assert_eq(trunc_snap.focused_idx, 1)
  assert_eq(trunc_snap.nodes[1].packed_id, 2UL)

  // Fixture D (Codex P1-7): single oversize field (> 16 MiB = 8,388,608 CU) truncates safely on
  // UTF-16 scalar boundary with str_truncated=true instead of exceeding host staging limits!
  let sb_over = StringBuilder()
  // Build 8,388,610 CU (4,194,305 × 2-CU chars) > nbax_max_external_value_cu (8,388,608)
  let chunk_2k = StringBuilder()
  for _i = 0; _i < 1024; _i = _i + 1 {
    chunk_2k.write_char('😀')
  }
  let s_2k = chunk_2k.to_string() // 2048 CU
  for _i = 0; _i < 4096; _i = _i + 1 {
    sb_over.write_string(s_2k)
  }
  sb_over.write_char('😀') // +2 CU -> 8,388,610 CU
  let val_over = sb_over.to_string()
  assert_eq(val_over.length(), 8_388_610)
  let snap_over : @element.AxSnapshot = {
    frame_id: 3U,
    focused_idx: 0,
    nodes: [
      {
        packed_id: 77UL,
        parent_idx: -1,
        role: TextArea,
        rect: @nb.Rect::new(0.0, 0.0, 200.0, 100.0),
        label: "HugeDoc",
        value: val_over,
        sel_start: 0,
        sel_len: 4,
        enabled: true,
        focused: true,
        pressable: false,
        settable: true,
        row_index: -1,
        row_count: 0,
      },
    ],
    tree_truncated: false,
  }
  let pkt_over = @element.encode_nbax_v1(snap_over, 3U, Map([]))
  assert_true(pkt_over.str_truncated)
  assert_eq(pkt_over.external_values.length(), 1)
  assert_eq(
    pkt_over.external_values[0].1.length(),
    @element.nbax_max_external_value_cu,
  )
  let dec_over = @element.decode_nbax_v1(pkt_over.bytes).unwrap()
  assert_eq(dec_over.nodes[0].value_mode, @element.ax_value_mode_external)
  assert_eq(
    dec_over.nodes[0].value_total_cu,
    @element.nbax_max_external_value_cu.reinterpret_as_uint(),
  )

  // Fixture E (Codex P2-2): decode_nbax_v1 rejects header focused_idx vs node focused flag mismatch!
  let bad_foc = pkt_over.bytes.copy()
  // Header @12 focused_idx = -1 (0xFFFFFFFF) while node 0 still has focused flag set
  bad_foc[12] = b'\xFF'
  bad_foc[13] = b'\xFF'
  bad_foc[14] = b'\xFF'
  bad_foc[15] = b'\xFF'
  assert_true(@element.decode_nbax_v1(bad_foc) is Err(_))
}

///|
priv struct P35Round2State {
  log : String
  inserted : Bool
  reordered : Bool
  fa : @engine.TextEditState
  fb : @engine.TextEditState
  last_op : @engine.EditOpKind?
}

///|
priv enum P35Round2Msg {
  R2Insert
  R2Reorder
  R2Click(String)
  R2EditA(@engine.TextEditState, @engine.EditOp?)
  R2EditB(@engine.TextEditState)
}

///|
priv struct P35HostRecorder {
  mut model_syncs : Int32
  mut last_session : UInt32
  mut last_active : Bool
  mut last_text : String
  mut discard_count : Int32
}

///|
impl @element.HostOutboundPort for P35HostRecorder with fn sync_ime_model(
  self,
  active,
  session_id,
  _confirmed_seq,
  text,
  _sel_start,
  _sel_len,
  _marked_start,
  _marked_len,
) {
  self.model_syncs = self.model_syncs + 1
  self.last_session = session_id
  self.last_active = active
  self.last_text = text
}

///|
impl @element.HostOutboundPort for P35HostRecorder with fn sync_ime_geometry(
  _self,
  _session_id,
  _caret_utf16,
  _rect,
  _visible,
) {
  ()
}

///|
impl @element.HostOutboundPort for P35HostRecorder with fn discard_ime(
  self,
  _session_id,
) {
  self.discard_count = self.discard_count + 1
}

///|
impl @element.HostOutboundPort for P35HostRecorder with fn set_cursor(
  _self,
  _cursor,
) {
  ()
}

///|
impl @element.HostOutboundPort for P35HostRecorder with fn set_drag_rects(
  _self,
  _metrics_gen,
  _rects,
) {
  ()
}

///|
fn p35_r2_app() -> @element.App[P35Round2State, P35Round2Msg] {
  {
    update: fn(st, msg) {
      match msg {
        R2Insert => { ..st, inserted: true, }
        R2Reorder => { ..st, reordered: !st.reordered, }
        R2Click(tag) => { ..st, log: st.log + tag, }
        R2EditA(es, op) => {
          let k = match op {
            Some(o) => Some(o.kind)
            None => st.last_op
          }
          { ..st, fa: es, last_op: k, }
        }
        R2EditB(es) => { ..st, fb: es, }
      }
    },
    view: fn(st) {
      let mk = fn(n : String) {
        @element.div()
        .key_str("r2-btn-" + n)
        .w_pt(60.0)
        .h_pt(20.0)
        .focusable()
        .on_click(R2Click(n))
        .ax(label=n) // Claude P2-2: default role=None MUST still infer Button!
      }
      let mut row = @element.div()
        .key_str("r2-row")
        .row()
        .w_pt(300.0)
        .h_pt(24.0)
      if st.inserted {
        row = row.child(mk("X"))
      }
      if st.reordered {
        row = row.child(mk("B")).child(mk("A"))
      } else {
        row = row.child(mk("A")).child(mk("B"))
      }
      let mut fields = @element.div()
        .key_str("r2-fields")
        .w_pt(300.0)
        .h_pt(100.0)
      if st.inserted {
        fields = fields.child(
          @element.text_input(@engine.TextEditState::new(text="lead"), fn(es) {
            R2EditB(es)
          })
          .key_str("r2-lead")
          .w_pt(100.0)
          .h_pt(20.0)
          .ax_label("Lead"),
        )
      }
      fields = fields
        .child(
          @element.text_input(st.fa, fn(es) { R2EditA(es, None) }, on_edit_op=fn(
            es,
            op,
          ) {
            R2EditA(es, Some(op))
          })
          .key_str("r2-fa")
          .w_pt(100.0)
          .h_pt(20.0)
          .ax_label("FA"),
        )
        .child(
          @element.text_input(st.fb, fn(es) { R2EditB(es) })
          .key_str("r2-fb")
          .w_pt(100.0)
          .h_pt(20.0)
          .ax_label("FB"),
        )

      // Fixed VL with hidden row 1 (Claude P2-1): row 2 MUST keep row_index == 2!
      let vl = @element.virtual_list(
        @element.hash_key_str("r2-vl"),
        10,
        20.0,
        60.0,
        0,
        fn(_) { R2Click("b") },
        fn(r) {
          let mut item = @element.div()
            .w_pt(100.0)
            .h_pt(20.0)
            .child(@element.text("R\{r}", size_pt=12.0))
          if r == 1 {
            item = item.ax_hidden()
          }
          item
        },
        overscan=0,
      )

      @element.div()
      .key_str("r2-root")
      .w_pt(400.0)
      .h_pt(300.0)
      .child(
        @element.div()
        .key_str("r2-ins")
        .w_pt(50.0)
        .h_pt(20.0)
        .on_click(R2Insert)
        .child(@element.text("Ins", size_pt=12.0)),
      )
      .child(row)
      .child(fields)
      .child(vl)
    },
    on_host: fn(_) { None },
  }
}

///|
test "p35_round2_frozen_accepted_bindings_ime_focus_sync_ax_set_value_and_vl_hidden_row" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let icons = @engine.DeterministicIconPort::new()
  let host : P35HostRecorder = {
    model_syncs: 0,
    last_session: 0U,
    last_active: false,
    last_text: "",
    discard_count: 0,
  }
  let clip = @element.MemoryClipboard::new()
  let init : P35Round2State = {
    log: "",
    inserted: false,
    reordered: false,
    fa: @engine.TextEditState::new(text="alpha"),
    fb: @engine.TextEditState::new(text="beta"),
    last_op: None,
  }
  let rt = @element.Runtime::new(p35_r2_app(), init, 400.0, 300.0, 1.0)
  rt.set_host_caps(@engine.host_cap_all)
  rt.set_ax_capture(true)
  assert_eq(
    rt.frame_with_host_ext([], 1_000UL, shaper, icons, host, clip, fn(_, _) {
      Accepted
    }),
    Some(Accepted),
  )

  let snap = rt.capture_ax_snapshot().unwrap()
  let mut pk_a = 0UL
  let mut pk_fa = 0UL
  let row_indices : Array[Int32] = []
  for nd in snap.nodes {
    // Claude P2-2: .ax(label="A") inferred Button (not Group)!
    if nd.role is Button && nd.label == "A" {
      pk_a = nd.packed_id
    }
    if nd.role is TextField && nd.label == "FA" {
      pk_fa = nd.packed_id
    }
    if nd.role is Row && nd.row_count == 10 {
      row_indices.push(nd.row_index)
    }
  }
  assert_true(pk_a != 0UL)
  assert_true(pk_fa != 0UL)
  // Claude P2-1: row 1 is ax_hidden, so visible rows MUST be [0, 2, ...] (NOT [0, 1, ...])!
  assert_eq(row_indices[0], 0)
  assert_eq(row_indices[1], 2)

  // 1. Codex P1-2: AX Focus(FA) immediately transitions IME session & syncs model BEFORE next frame!
  assert_eq(host.last_session, 0U)
  assert_true(rt.apply_ax_action_with_host(Focus(pk_fa), host))
  assert_true(host.last_active)
  assert_true(host.last_session >= 1U)
  assert_eq(host.last_text, "alpha")

  // 2. Codex P1-1 & Claude P1-1(b): Out-of-frame pointer click inserts leading button X + field Lead,
  //    shifting live action_slots -> Press(pk_A) MUST STILL fire A (NOT B), and SetValue(pk_FA)
  //    MUST STILL write FA (NOT FB) with EditOpKind::AxSetValue!
  rt.process_events_with_host(
    [
      Pointer(1U, 1_500UL, 7U, Down, Primary, 0U, 10.0, 10.0),
      Pointer(1U, 1_510UL, 7U, Up, Primary, 0U, 10.0, 10.0),
    ],
    1_510UL,
    shaper,
    host,
    clip,
  )
  assert_true(rt.state().inserted)
  assert_true(rt.apply_ax_action_with_host(Press(pk_a), host))
  assert_eq(rt.state().log, "A")
  assert_true(rt.apply_ax_action_with_host(SetValue(pk_fa, "HACKED"), host))
  assert_eq(rt.state().fa.text, "HACKED")
  assert_eq(rt.state().fb.text, "beta")
  assert_eq(rt.state().last_op, Some(@engine.EditOpKind::AxSetValue))

  // 3. Codex P1-1(a): Retry after reordering [A, B] -> [B, A] MUST STILL fire A!
  assert_eq(
    rt.frame_with_host_ext([], 2_000UL, shaper, icons, host, clip, fn(_, _) {
      Accepted
    }),
    Some(Accepted),
  )
  let snap2 = rt.capture_ax_snapshot().unwrap()
  let mut pk_a2 = 0UL
  for nd in snap2.nodes {
    if nd.role is Button && nd.label == "A" {
      pk_a2 = nd.packed_id
    }
  }
  assert_true(pk_a2 != 0UL)
  rt.dispatch_msg(R2Reorder)
  assert_eq(
    rt.frame_with_host_ext([], 3_000UL, shaper, icons, host, clip, fn(_, _) {
      Retry
    }),
    Some(Retry),
  )
  assert_true(rt.apply_ax_action_with_host(Press(pk_a2), host))
  assert_eq(rt.state().log, "AA")
}

///|
priv struct P35Round3State {
  clickable : Bool
  hide_btn : Bool
  hide_tf_wrapper : Bool
  log : String
  field : @engine.TextEditState
  ops : Array[@engine.EditOp]
}

///|
priv enum P35Round3Msg {
  R3ClickA
  R3RevokeClick
  R3SetHideBtn(Bool)
  R3HideTfWrapper
  R3Edit(@engine.TextEditState, @engine.EditOp?)
}

///|
test "p35_round3_revoked_press_consecutive_set_value_and_composition_ax_set_value" {
  let app : @element.App[P35Round3State, P35Round3Msg] = {
    update: fn(st, msg) {
      match msg {
        R3ClickA => { ..st, log: st.log + "A", }
        R3RevokeClick => { ..st, clickable: false, }
        R3SetHideBtn(h) => { ..st, hide_btn: h, }
        R3HideTfWrapper => { ..st, hide_tf_wrapper: true, }
        R3Edit(es, op_opt) => {
          let next_ops = st.ops.copy()
          if op_opt is Some(op) {
            next_ops.push(op)
          }
          { ..st, field: es, ops: next_ops, }
        }
      }
    },
    view: fn(st) {
      let mut btn = @element.div()
        .key_str("r3-a")
        .w_pt(80.0)
        .h_pt(24.0)
        .focusable()
        .ax(label="A")
        .child(@element.text("A", size_pt=12.0))
      if st.clickable {
        btn = btn.on_click(R3ClickA)
      }
      if st.hide_btn {
        btn = btn.ax_hidden()
      }
      let mut tf_wrap = @element.div()
        .key_str("r3-tf-wrap")
        .w_pt(160.0)
        .h_pt(24.0)
        .child(
          @element.text_input(st.field, fn(es) { R3Edit(es, None) }, on_edit_op=fn(
            es,
            op,
          ) {
            R3Edit(es, Some(op))
          })
          .key_str("r3-tf")
          .w_pt(160.0)
          .h_pt(24.0)
          .ax_label("TF"),
        )
      if st.hide_tf_wrapper {
        tf_wrap = tf_wrap.ax_hidden()
      }
      @element.div()
      .key_str("r3-root")
      .w_pt(300.0)
      .h_pt(200.0)
      .child(btn)
      .child(tf_wrap)
    },
    on_host: fn(_) { None },
  }
  let shaper = @engine.DeterministicMetricsShaper::new()
  let icons = @engine.DeterministicIconPort::new()
  let host : P35HostRecorder = {
    model_syncs: 0,
    last_session: 0U,
    last_active: false,
    last_text: "",
    discard_count: 0,
  }
  let clip = @element.MemoryClipboard::new()
  let init : P35Round3State = {
    clickable: true,
    hide_btn: false,
    hide_tf_wrapper: false,
    log: "",
    field: { ..@engine.TextEditState::new(text="alpha"), anchor: 5, focus: 5, },
    ops: [],
  }
  let rt = @element.Runtime::new(app, init, 300.0, 200.0, 1.0)
  rt.set_host_caps(@engine.host_cap_all)
  rt.set_ax_capture(true)
  assert_eq(
    rt.frame_with_host_ext([], 1_000UL, shaper, icons, host, clip, fn(_, _) {
      Accepted
    }),
    Some(Accepted),
  )
  let snap = rt.capture_ax_snapshot().unwrap()
  let mut pk_a = 0UL
  let mut pk_tf = 0UL
  for nd in snap.nodes {
    if nd.role is Button && nd.label == "A" {
      pk_a = nd.packed_id
    }
    if nd.role is TextField && nd.label == "TF" {
      pk_tf = nd.packed_id
    }
  }
  assert_true(pk_a != 0UL && pk_tf != 0UL)

  // 0. Codex Round-3 P1: keep on_click & key on A, apply .ax_hidden(), reconcile & Retry -> Press(A) MUST fail!
  rt.dispatch_msg(R3SetHideBtn(true))
  assert_eq(
    rt.frame_with_host_ext([], 1_500UL, shaper, icons, host, clip, fn(_, _) {
      Retry
    }),
    Some(Retry),
  )
  assert_true(!rt.apply_ax_action_with_host(Press(pk_a), host))
  assert_eq(rt.state().log, "")

  // 1. Codex Round-2 P1-1: unhide A, revoke on_click while keeping A alive/focusable, submit Retry -> Press(A) MUST fail!
  rt.dispatch_msg(R3SetHideBtn(false))
  rt.dispatch_msg(R3RevokeClick)
  assert_eq(
    rt.frame_with_host_ext([], 2_000UL, shaper, icons, host, clip, fn(_, _) {
      Retry
    }),
    Some(Retry),
  )
  assert_true(!rt.apply_ax_action_with_host(Press(pk_a), host))
  assert_eq(rt.state().log, "")

  // 2. Codex Round-2 P1-2: consecutive SetValue("different") then SetValue("alpha") before next frame!
  assert_true(rt.apply_ax_action_with_host(SetValue(pk_tf, "different"), host))
  assert_eq(rt.state().field.text, "different")
  assert_true(rt.apply_ax_action_with_host(SetValue(pk_tf, "alpha"), host))
  assert_eq(rt.state().field.text, "alpha")
  assert_eq(rt.state().ops.length(), 2)
  assert_eq(rt.state().ops[0].kind, @engine.EditOpKind::AxSetValue)
  assert_eq(rt.state().ops[1].kind, @engine.EditOpKind::AxSetValue)

  // 3. Codex Round-2 P1-3 & Claude P2-A: Focus -> SetMarkedText("ni") -> SetValue("override")
  //    MUST discard host IME and emit ONE AxSetValue delta from pre-composition baseline ("alpha")!
  assert_true(rt.apply_ax_action_with_host(Focus(pk_tf), host))
  assert_eq(
    rt.frame_with_host_ext([], 3_000UL, shaper, icons, host, clip, fn(_, _) {
      Accepted
    }),
    Some(Accepted),
  )
  let sess = host.last_session
  assert_true(sess >= 1U)
  assert_eq(
    rt.frame_with_host_ext(
      [
        @engine.HostEvent::Key(
          1U,
          3_500UL,
          45U,
          0U,
          Down,
          false,
          false,
          sess,
          1UL,
          "n",
          [SetMarkedText(-1, 0, 2, 0, "ni", [])],
        ),
      ],
      3_500UL,
      shaper,
      icons,
      host,
      clip,
      fn(_, _) { Accepted },
    ),
    Some(Accepted),
  )
  assert_true(rt.state().field.has_marked())
  assert_eq(rt.state().field.text, "alphani")
  let discards_before = host.discard_count
  let ops_before = rt.state().ops.length()
  assert_true(rt.apply_ax_action_with_host(SetValue(pk_tf, "override"), host))
  assert_eq(rt.state().field.text, "override")
  assert_true(!rt.state().field.has_marked())
  assert_eq(host.discard_count, discards_before + 1)
  assert_eq(rt.state().ops.length(), ops_before + 1)
  let last_op = rt.state().ops[rt.state().ops.length() - 1]
  assert_eq(last_op.kind, @engine.EditOpKind::AxSetValue)
  // Pre-composition baseline was "alpha", NOT "alphani"!
  assert_eq(last_op.removed, "alpha")
  assert_eq(last_op.inserted, "override")

  // 4. Inherited ancestor `.ax_hidden()` on tf wrapper + Retry MUST also reject Focus & SetValue on TF!
  assert_eq(
    rt.frame_with_host_ext([], 4_000UL, shaper, icons, host, clip, fn(_, _) {
      Accepted
    }),
    Some(Accepted),
  )
  rt.dispatch_msg(R3HideTfWrapper)
  assert_eq(
    rt.frame_with_host_ext([], 4_500UL, shaper, icons, host, clip, fn(_, _) {
      Retry
    }),
    Some(Retry),
  )
  assert_true(!rt.apply_ax_action_with_host(Focus(pk_tf), host))
  assert_true(!rt.apply_ax_action_with_host(SetValue(pk_tf, "blocked"), host))
  assert_eq(rt.state().field.text, "override")
}
