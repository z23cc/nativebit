///|
test "p33a_edit_history_coalescing_caps_and_precondition_safety" {
  let mut h = @engine.EditHistory::empty()
  let mut st = @engine.TextEditState::new(text="")

  // 1. Typing "hello" coalesces into ONE Insert op; typing " world" breaks at space->'w'!
  let chars = ["h", "e", "l", "l", "o", " ", "w", "o", "r", "l", "d"]
  for ch in chars {
    let prev = st
    let s = prev.focus
    let next = prev.apply_insert_text(-1, 0, ch, multiline=true)
    let op = @engine.EditOp::from_bounds(
      Insert,
      prev.text,
      (prev.anchor, prev.focus),
      next.text,
      (next.anchor, next.focus),
      s,
      s,
      s + ch.length(),
    ).unwrap()
    h = h.push(op)
    st = next
  }
  assert_eq(st.text, "hello world")
  // "hello " coalesced as group 1, "world" started a new group after space->'w' boundary!
  assert_eq(h.undo_len(), 2)
  let (st1, h1, ok1) = h.undo(st)
  assert_true(ok1)
  assert_eq(st1.text, "hello ")
  let (st2, h2, ok2) = h1.undo(st1)
  assert_true(ok2)
  assert_eq(st2.text, "")
  let (st3, h3, ok3) = h2.redo(st2)
  assert_true(ok3)
  assert_eq(st3.text, "hello ")
  let (st4, h4, ok4) = h3.redo(st3)
  assert_true(ok4)
  assert_eq(st4.text, "hello world")
  assert_eq(h4.redo_len(), 0)

  // 2. Paste and Cut NEVER coalesce even when adjacent!
  let prev_p = st4
  let p1 = prev_p.apply_paste("!", multiline=true)
  let op_p1 = @engine.EditOp::from_bounds(
    Paste,
    prev_p.text,
    (prev_p.anchor, prev_p.focus),
    p1.text,
    (p1.anchor, p1.focus),
    prev_p.focus,
    prev_p.focus,
    p1.focus,
  ).unwrap()
  let hp1 = h4.push(op_p1)
  let p2 = p1.apply_paste("?", multiline=true)
  let op_p2 = @engine.EditOp::from_bounds(
    Paste,
    p1.text,
    (p1.anchor, p1.focus),
    p2.text,
    (p2.anchor, p2.focus),
    p1.focus,
    p1.focus,
    p2.focus,
  ).unwrap()
  let hp2 = hp1.push(op_p2)
  assert_eq(hp2.undo_len(), 4) // 2 + Paste("!") + Paste("?")

  // 3. Undo during active IME composition MUST be a strict no-op!
  let composing = p2.apply_set_marked_text(
    -1,
    0,
    2,
    0,
    "ni",
    [],
    multiline=true,
  )
  assert_true(composing.has_marked())
  let (u_comp, h_comp, ok_comp) = hp2.undo(composing)
  assert_true(!ok_comp)
  assert_eq(u_comp, composing)
  assert_eq(h_comp, hp2)

  // 4. Precondition mismatch (external mutation bypassed EditOp) safely clears history!
  let tampered = @engine.TextEditState::new(text="TAMPERED")
  let (u_tamp, h_tamp, ok_tamp) = hp2.undo(tampered)
  assert_true(!ok_tamp)
  assert_eq(u_tamp, tampered)
  assert_eq(h_tamp.undo_len(), 0)
  assert_eq(h_tamp.redo_len(), 0)

  // 5. Max-200 entry cap evicts oldest entries cleanly.
  let mut h_cap = @engine.EditHistory::empty()
  for i = 0; i < 250; i = i + 1 {
    let op : @engine.EditOp = {
      kind: Paste,
      start_u16: i,
      removed: "",
      inserted: "x",
      sel_before: (i, i),
      sel_after: (i + 1, i + 1),
    }
    h_cap = h_cap.push(op)
  }
  assert_eq(h_cap.undo_len(), 200)

  // 6. Single entry > 1M UTF-16 CU clears entire history!
  let huge = String::make(1_000_001, 'a')
  let huge_op : @engine.EditOp = {
    kind: Paste,
    start_u16: 0,
    removed: "",
    inserted: huge,
    sel_before: (0, 0),
    sel_after: (1_000_001, 1_000_001),
  }
  let h_cleared = h_cap.push(huge_op)
  assert_eq(h_cleared.undo_len(), 0)
  assert_eq(h_cleared.total_cu(), 0)
}

///|
test "p33a_word_paragraph_range_and_indent_dedent" {
  // Single-source word boundaries: Latin word, CJK scalar, Emoji surrogate pair, newline barrier
  let s = "hello 世界 🚀\nsecond line"
  assert_eq(@engine.word_range_at(s, 2), (0, 5)) // "hello"
  assert_eq(@engine.word_range_at(s, 6), (6, 7)) // "世"
  assert_eq(@engine.word_range_at(s, 9), (9, 11)) // "🚀" (2 UTF-16 CU)
  assert_eq(@engine.paragraph_range_at(s, 2), (0, 12)) // "hello 世界 🚀\n"
  assert_eq(@engine.paragraph_range_at(s, 14), (12, 23)) // "second line"

  // Multiline indent & dedent on selected block
  let mut ed = @engine.TextEditState::new(text="alpha\nbeta\ngamma")
  ed = { ..ed, anchor: 2, focus: 9, } // "pha\nbet"
  let (ind, _b1) = ed.apply_indent()
  assert_eq(ind.text, "\talpha\n\tbeta\ngamma")
  assert_eq(ind.selected_text(), "pha\n\tbet")
  let (ded, _b2) = ind.apply_dedent().unwrap()
  assert_eq(ded.text, "alpha\nbeta\ngamma")
  assert_eq(ded.selected_text(), "pha\nbet")
  // Dedent on unindented text returns None (no-op)
  assert_true(ded.apply_dedent() is None)

  // Codex P2: indent on [0, 3) of "a\n\nb" MUST indent the included blank line 2!
  let blank_ed = @engine.TextEditState::{
    ..@engine.TextEditState::new(text="a\n\nb"),
    anchor: 0,
    focus: 3,
  }
  let (blank_ind, blank_b) = blank_ed.apply_indent()
  assert_eq(blank_ind.text, "\ta\n\t\nb")
  let blank_op = @engine.EditOp::from_bounds(
    Replace,
    blank_ed.text,
    (blank_ed.anchor, blank_ed.focus),
    blank_ind.text,
    (blank_ind.anchor, blank_ind.focus),
    blank_b.0,
    blank_b.1,
    blank_b.2,
  ).unwrap()
  let (blank_u, _, ok_bu) = @engine.EditHistory::empty()
    .push(blank_op)
    .undo(blank_ind)
  assert_true(ok_bu && blank_u.text == "a\n\nb")

  // P1 #3: single-line dedent of "\t" + 500_001 "x"s emits a 1-CU EditOp (not 1,000,003 CU)
  // so undo history is preserved rather than cleared by the 1M-CU cap!
  let long_tail = String::make(500_001, 'x')
  let long_ed = @engine.TextEditState::{
    ..@engine.TextEditState::new(text="\t" + long_tail),
    anchor: 1,
    focus: 1,
  }
  let (long_ded, (ds, doe, dne)) = long_ed.apply_dedent().unwrap()
  assert_eq((ds, doe, dne), (0, 1, 0))
  let ded_op = @engine.EditOp::from_bounds(
    Delete,
    long_ed.text,
    (long_ed.anchor, long_ed.focus),
    long_ded.text,
    (long_ded.anchor, long_ded.focus),
    ds,
    doe,
    dne,
  ).unwrap()
  assert_eq(ded_op.cost_cu(), 1)
  let h_long = @engine.EditHistory::empty().push(ded_op)
  assert_eq(h_long.undo_len(), 1)
  let (long_u, h_long_u, ok_lu) = h_long.undo(long_ded)
  assert_true(ok_lu && long_u.text.length() == 500_002)
  let (long_r, _, ok_lr) = h_long_u.redo(long_u)
  assert_true(ok_lr && long_r.text.length() == 500_001)

  // P1 #4: Undo/Redo MUST reject non-scalar-aligned endpoints inside a surrogate pair
  // (e.g. Delete "X" at offset 1 checked against externally replaced "🚀" MUST NOT delete "🚀"!).
  let del_x_op : @engine.EditOp = {
    kind: Delete,
    start_u16: 1,
    removed: "X",
    inserted: "",
    sel_before: (2, 2),
    sel_after: (1, 1),
  }
  let h_del_x = @engine.EditHistory::empty().push(del_x_op)
  let rocket_st = @engine.TextEditState::new(text="🚀")
  let (u_rocket, h_u_cleared, ok_u_rocket) = h_del_x.undo(rocket_st)
  assert_true(!ok_u_rocket)
  assert_eq(u_rocket.text, "🚀")
  assert_eq(h_u_cleared.undo_len(), 0)
  // Symmetrically for redo: Insert "X" at offset 1 checked against "🚀" MUST fail safely.
  let ins_x_op : @engine.EditOp = {
    kind: Insert,
    start_u16: 1,
    removed: "",
    inserted: "X",
    sel_before: (1, 1),
    sel_after: (2, 2),
  }
  let (_, h_ins_undone, ok_iu) = @engine.EditHistory::empty()
    .push(ins_x_op)
    .undo(@engine.TextEditState::new(text="aXb"))
  assert_true(ok_iu)
  let (r_rocket, h_r_cleared, ok_r_rocket) = h_ins_undone.redo(rocket_st)
  assert_true(!ok_r_rocket)
  assert_eq(r_rocket.text, "🚀")
  assert_eq(h_r_cleared.redo_len(), 0)
}
