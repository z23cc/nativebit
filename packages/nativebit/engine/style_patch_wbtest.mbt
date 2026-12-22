///|
test "canonicalize_deltas preserves mask order and canonicalizes each patch" {
  let first = { ..patch().opacity(0.5), opacity: (1.0 : Float) / 0.0, }
  let second = { ..patch().bg(@nb.Color::rgb(40, 60, 80)), opacity: 0.25, }
  assert_eq(canonicalize_deltas([]), [])
  assert_eq(
    canonicalize_deltas([
      { mask: StateMask::disabled(), patch: first, },
      { mask: StateMask::hover(), patch: second, },
    ]),
    [
      { mask: StateMask::disabled(), patch: canonicalize_patch(first), },
      { mask: StateMask::hover(), patch: canonicalize_patch(second), },
    ],
  )
}

///|
test "StyleTable interns canonically equivalent deltas as one entry" {
  let table = StyleTable::new()
  let clean = patch().bg(@nb.Color::rgb(40, 60, 80))
  let mask = StateMask::hover()
  let id = table.intern([{ mask, patch: clean, }])
  let raw = { ..clean, opacity: 0.25, }
  assert_eq(table.intern([{ mask, patch: raw, }]), id)
  assert_eq(table.live_entries, 1)
}
