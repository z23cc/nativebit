///|
test "batch packing preserves zeroes, high bits, and lone UTF-16 surrogates" {
  let packed = pack_as_utf16([
    b'\x00', b'\x00', b'\x00', b'\xD8', b'\xFF', b'\xFF',
  ])
  assert_eq(packed.length(), 3)
  assert_eq(packed.code_unit_at(0), 0x0000)
  assert_eq(packed.code_unit_at(1), 0xD800)
  assert_eq(packed.code_unit_at(2), 0xFFFF)
}
