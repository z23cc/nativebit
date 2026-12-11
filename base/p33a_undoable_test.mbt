///|
test "p33a_undoable_edit_field_json_d3_clear_and_override" {
  let mut f = @base.UndoableEditField::new(text="abc")
  let s1 = f.edit.edit.apply_insert_text(-1, 0, "def", multiline=true)
  let op1 = @engine.EditOp::from_bounds(
    Insert,
    "abc",
    (3, 3),
    "abcdef",
    (6, 6),
    3,
    3,
    6,
  ).unwrap()
  f = f.apply_edit_op(s1, op1)
  assert_eq(f.committed_text(), "abcdef")
  assert_true(f.can_undo())

  // Clear records ProgrammaticClear so Undo restores "abcdef"!
  f = f.apply_clear()
  assert_eq(f.committed_text(), "")
  let (f_u1, ok_u1) = f.undo()
  assert_true(ok_u1)
  assert_eq(f_u1.committed_text(), "abcdef")

  // D3 JSON serialization omits history stack & marked text; deserialization starts with empty history!
  let composing = f_u1.edit.edit.apply_set_marked_text(
    -1,
    0,
    2,
    0,
    "ni",
    [],
    multiline=true,
  )
  let f_comp = f_u1.apply_edit(composing)
  assert_true(f_comp.has_marked())
  assert_true(!f_comp.can_undo())
  // Clear during composition is a strict no-op!
  assert_eq(f_comp.apply_clear(), f_comp)

  let j = ToJson::to_json(f_comp)
  assert_eq(j, Json::string("abcdef"))
  let restored : @base.UndoableEditField = @json.from_json(j)
  assert_eq(restored.committed_text(), "abcdef")
  assert_true(!restored.can_undo())
  assert_true(!restored.has_marked())
  assert_eq(f_comp.normalize_for_persist(), restored)

  // External override explicitly clears history!
  let overridden = f_u1.apply_external_override("external")
  assert_eq(overridden.committed_text(), "external")
  assert_true(!overridden.can_undo())
}
