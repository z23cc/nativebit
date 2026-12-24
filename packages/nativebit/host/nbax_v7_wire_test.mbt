///|
test "NBAX v7 checks the complete extension region before reading any state" {
  let nodes = [
    { ..nbax_v4_node(1UL, Grid, row_index=10000), row_count: 3, },
    nbax_v4_node(2UL, TableRow(true), parent_idx=0, row_index=5000),
    {
      ..nbax_v4_node(3UL, ColumnHeader, parent_idx=1, row_index=5000),
      row_count: 1,
    },
    {
      ..nbax_v4_node(4UL, Cell(false), parent_idx=1, row_index=5000),
      row_count: 2,
    },
    nbax_v4_node(5UL, SpinButton),
    nbax_v4_node(
      6UL,
      TreeItem(selected=false, active=false, expanded=None),
      row_index=2,
    ),
    { ..nbax_v4_node(7UL, MenuCheck(Mixed), row_index=1), row_count: 2, },
    nbax_v4_node(8UL, CurrentLink(Page), label="a"),
  ]
  let bytes = @host.encode_nbax_v7(nbax_v4_snapshot(nodes), 1U, Map([]), extension=id => {
      match id {
        3UL => Span(@host.AxCell::new(5000, 1).unwrap(), Some(Ascending))
        4UL => Span(@host.AxCell::new(5000, 2, columns=2).unwrap(), None)
        5UL => Range(@host.AxRange::new(4.5, -5.0, 10.0, 0.5).unwrap())
        6UL => Siblings(@host.AxPosition::new(5000, 10000))
        _ => Empty
      }
    }).bytes
  let ext = 32 + 72 * 8
  let pool = ext + 60
  assert_eq(bytes.length(), pool + 2)
  let decoded = @host.decode_nbax_v7(bytes).unwrap()
  assert_true(decoded.nodes[1].role is TableRow(true))
  assert_true(decoded.nodes[6].role is MenuCheck(Mixed))
  assert_true(decoded.nodes[7].role is CurrentLink(Page))
  assert_true(decoded.nodes[3].extension is Span({ columns: 2, .. }, None))
  assert_true(
    decoded.nodes[5].extension is Siblings(Some({ index: 5000, size: 10000, })),
  )
  for
    pair in [
      (32 + 7 * 72 + 56, 0x20001U),
      (20, (pool - 2).reinterpret_as_uint()),
      (20, (pool + 2).reinterpret_as_uint()),
      (ext + 52, 10001U),
      (ext + 12, 0U),
      (32 + 60, 4999U),
      (32 + 3 * 72 + 64, 4U),
      (ext + 24, 0x7FF80000U),
      (ext + 48, 0x7FF00000U),
      (ext + 32, 0x40260000U),
    ] {
    let bad = bytes.copy()
    nbax_v4_write_u32(bad, pair.0, pair.1)
    assert_true(@host.decode_nbax_v7(bad) is Err(_), msg="offset \{pair.0}")
  }
  for version in 0..<7 {
    let old = bytes.copy()
    old[4] = version.to_byte()
    assert_true(@host.decode_nbax_v7(old) is Err(_))
  }
}
