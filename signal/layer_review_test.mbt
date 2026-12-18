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

///|
test "R11: a layer whose logical parent and anchor are different layers follows both" {
  let (d, main) = layered()
  let s = d.root_scope()
  lbtn(d, s, main, 1_000UL, 10) |> ignore
  let lost : Array[UInt64] = []
  for key in [20UL, 30UL, 40UL] {
    let open = s.signal(true)
    let spec = @signal.LayerSpec::new(
      key,
      topmost=key == 40UL,
      logical_parent=if key == 30UL { 20UL } else { 0UL },
      anchor_key=if key == 30UL { 40UL } else { 0UL },
      placement=BottomStart,
    )
    assert_true(
      d.show_layer(
        s,
        () => open.get(),
        spec,
        (sc, m) => lbtn(d, sc, m, key + 1UL, 10) |> ignore,
        on_dismiss=_ => {
          lost.push(key)
          open.set(false)
        },
      ),
    )
  }
  lframe(d) |> ignore
  assert_eq(lost, [])
  let scene = d.scene()
  let at = (k : UInt64) => scene.layer_index_of(scene.find_by_key(k))
  assert_true(at(30UL) > 0)
  assert_true(at(20UL) < at(40UL))
  assert_true(at(40UL) < at(30UL))
}
