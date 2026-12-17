///|
/// The whole observable outcome of one edit: what it returned, the edit state,
/// the committed text and what the policy refused.
fn edit_outcome(
  changed : Bool,
  buf : @signal.TextBuffer,
) -> (Bool, @engine.TextEditState, String, Int32, Bool, Int32) {
  (
    changed,
    buf.state(),
    buf.text(),
    buf.rejected(),
    buf.is_dirty(),
    buf.commits(),
  )
}

///|
fn policy_buffer(
  initial : String,
  filter : @signal.InputFilterSpec,
) -> @signal.TextBuffer {
  let (_, driver) = sig_driver()
  @signal.TextBuffer::new(driver.root_scope(), initial~, filter~)
}

///|
let digits_only : @signal.InputFilterSpec = {
  max_utf16_len: 4,
  allow: AsciiDigits,
  drop_rejected: true,
}

///|
// Every outcome below was recorded from the buffer before edits shared one
// replacement path; the default range must keep each field as it was.
test "a commit over a selection replaces it" {
  let buf = policy_buffer("hello", @signal.InputFilterSpec::default())
  buf.select_all() |> ignore
  debug_inspect(
    edit_outcome(buf.commit("X"), buf),
    content=(
      #|(
      #|  true,
      #|  {
      #|    text: "X",
      #|    anchor: 1,
      #|    focus: 1,
      #|    goal_x_pt: -1,
      #|    affinity: Downstream,
      #|    marked_start: -1,
      #|    marked_len: 0,
      #|    marked_clauses: [],
      #|  },
      #|  "X",
      #|  0,
      #|  true,
      #|  0,
      #|)
    ),
  )
}

///|
test "a commit while composing replaces the composition" {
  let buf = policy_buffer("ab", @signal.InputFilterSpec::default())
  buf.set_marked("ni", sel_start=1) |> ignore
  debug_inspect(
    edit_outcome(buf.commit("你"), buf),
    content=(
      #|(
      #|  true,
      #|  {
      #|    text: "ab你",
      #|    anchor: 3,
      #|    focus: 3,
      #|    goal_x_pt: -1,
      #|    affinity: Downstream,
      #|    marked_start: -1,
      #|    marked_len: 0,
      #|    marked_clauses: [],
      #|  },
      #|  "ab你",
      #|  0,
      #|  true,
      #|  1,
      #|)
    ),
  )
}

///|
test "a composition the policy refuses entirely is dropped at the caret" {
  let buf = policy_buffer("12", digits_only)
  buf.set_marked("ab") |> ignore
  debug_inspect(
    edit_outcome(buf.commit("ab"), buf),
    content=(
      #|(
      #|  true,
      #|  {
      #|    text: "12",
      #|    anchor: 2,
      #|    focus: 2,
      #|    goal_x_pt: -1,
      #|    affinity: Downstream,
      #|    marked_start: -1,
      #|    marked_len: 0,
      #|    marked_clauses: [],
      #|  },
      #|  "12",
      #|  2,
      #|  false,
      #|  1,
      #|)
    ),
  )
}

///|
test "an oversized source value keeps its length and can be replaced" {
  let buf = policy_buffer("12345", { ..digits_only, max_utf16_len: 3, })
  debug_inspect(
    edit_outcome(buf.insert_text("6"), buf),
    content=(
      #|(
      #|  false,
      #|  {
      #|    text: "12345",
      #|    anchor: 5,
      #|    focus: 5,
      #|    goal_x_pt: -1,
      #|    affinity: Downstream,
      #|    marked_start: -1,
      #|    marked_len: 0,
      #|    marked_clauses: [],
      #|  },
      #|  "12345",
      #|  1,
      #|  false,
      #|  0,
      #|)
    ),
  )
  buf.select_all() |> ignore
  debug_inspect(
    edit_outcome(buf.insert_text("7890"), buf),
    content=(
      #|(
      #|  true,
      #|  {
      #|    text: "7890",
      #|    anchor: 4,
      #|    focus: 4,
      #|    goal_x_pt: -1,
      #|    affinity: Downstream,
      #|    marked_start: -1,
      #|    marked_len: 0,
      #|    marked_clauses: [],
      #|  },
      #|  "7890",
      #|  1,
      #|  true,
      #|  0,
      #|)
    ),
  )
}

///|
test "typed text past the budget is cut" {
  let buf = policy_buffer("12", digits_only)
  debug_inspect(
    edit_outcome(buf.insert_text("3456"), buf),
    content=(
      #|(
      #|  true,
      #|  {
      #|    text: "1234",
      #|    anchor: 4,
      #|    focus: 4,
      #|    goal_x_pt: -1,
      #|    affinity: Downstream,
      #|    marked_start: -1,
      #|    marked_len: 0,
      #|    marked_clauses: [],
      #|  },
      #|  "1234",
      #|  1,
      #|  true,
      #|  0,
      #|)
    ),
  )
}

///|
test "refused input leaves the selection" {
  let buf = policy_buffer("12", digits_only)
  buf.select_all() |> ignore
  debug_inspect(
    edit_outcome(buf.insert_text("a"), buf),
    content=(
      #|(
      #|  false,
      #|  {
      #|    text: "12",
      #|    anchor: 0,
      #|    focus: 2,
      #|    goal_x_pt: -1,
      #|    affinity: Downstream,
      #|    marked_start: -1,
      #|    marked_len: 0,
      #|    marked_clauses: [],
      #|  },
      #|  "12",
      #|  1,
      #|  false,
      #|  0,
      #|)
    ),
  )
}

///|
test "a break-mode policy stops at the first refused character" {
  let buf = policy_buffer("", { ..digits_only, drop_rejected: false, })
  debug_inspect(
    edit_outcome(buf.insert_text("1a2"), buf),
    content=(
      #|(
      #|  true,
      #|  {
      #|    text: "1",
      #|    anchor: 1,
      #|    focus: 1,
      #|    goal_x_pt: -1,
      #|    affinity: Downstream,
      #|    marked_start: -1,
      #|    marked_len: 0,
      #|    marked_clauses: [],
      #|  },
      #|  "1",
      #|  1,
      #|  true,
      #|  0,
      #|)
    ),
  )
}

///|
test "a composition over a selection replaces it unfiltered" {
  let buf = policy_buffer("hello", digits_only)
  buf.select_all() |> ignore
  debug_inspect(
    edit_outcome(
      buf.set_marked("ab", sel_start=1, sel_len=1, clauses=[
        { start: 0, len: 2, style: @engine.clause_style_selected, },
      ]),
      buf,
    ),
    content=(
      #|(
      #|  true,
      #|  {
      #|    text: "ab",
      #|    anchor: 1,
      #|    focus: 2,
      #|    goal_x_pt: -1,
      #|    affinity: Downstream,
      #|    marked_start: 0,
      #|    marked_len: 2,
      #|    marked_clauses: [{ start: 0, len: 2, style: 1 }],
      #|  },
      #|  "",
      #|  0,
      #|  true,
      #|  0,
      #|)
    ),
  )
}
