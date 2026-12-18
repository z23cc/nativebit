///|
/// D1a review rev-1 regressions.

///|
test "R07: Cmd+. without a selector closes a modal, published or not" {
  for published in [true, false] {
    let f = modal_fixture()
    let d = f.d
    lframe(d) |> ignore
    d.invoke_app(() => f.open.set(true))
    if published {
      lframe(d) |> ignore
    }
    let ev = @signal.KeyInput::chord(@engine.mod_meta, '.', key_code=47U)
    assert_true(
      @engine.is_cancel_chord(
        @engine.normalize_chord(ev.key_code, ev.mods, ev.chars),
      ),
    )
    assert_true(d.push_key(ev) is L3)
    assert_eq(f.dismissed, [Cancel])
    assert_false(f.open.peek())
    d.push_key(esc()) |> ignore
    assert_eq(f.dismissed, [Cancel])
  }
}
