///|
test "host protocol accepts all six v1 versions" {
  @element.check_host_protocol((1U, 1U, 1U, 1U, 1U, 1U))
}

///|
test "host protocol reports the mismatched field and versions" {
  let cases = [
    ((0U, 0U, 0U, 0U, 0U, 0U), "NBFP", 0U),
    ((2U, 1U, 1U, 1U, 1U, 1U), "NBFP", 2U),
    ((1U, 2U, 1U, 1U, 1U, 1U), "NBEX", 2U),
    ((1U, 1U, 2U, 1U, 1U, 1U), "event ring", 2U),
    ((1U, 1U, 1U, 2U, 1U, 1U), "dispatch ledger", 2U),
    ((1U, 1U, 1U, 1U, 2U, 1U), "NBAX", 2U),
    ((1U, 1U, 1U, 1U, 1U, 2U), "wire ABI", 2U),
  ]
  for entry in cases {
    let (versions, field, reported) = entry
    try @element.check_host_protocol(versions) catch {
      ProtocolMismatch(name, want, got) =>
        assert_eq((name, want, got), (field, 1U, reported))
    } noraise {
      _ => fail("expected ProtocolMismatch for \{field}")
    }
  }
}
