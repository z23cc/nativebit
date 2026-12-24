///|
test "RFC 9562 Appendix A.2 and A.6 version and variant bytes" {
  assert_eq(
    uuid(@hex.decode("919108f752d132205bacf847db4148a8"), None),
    "919108f7-52d1-4220-9bac-f847db4148a8",
  )
  assert_eq(
    uuid(@hex.decode("0cc318c4dc0c0c07398f"), Some(1645557742000L)),
    "017f22e2-79b0-7cc3-98c4-dc0c0c07398f",
  )
}

///|
#cfg(any(target="native", target="js"))
test "platform entropy and UUID limits" {
  assert_eq(bytes(-1), None)
  assert_eq(bytes(65537), None)
  assert_eq(bytes(0), Some(b""))
  assert_eq(bytes(65536).unwrap().length(), 65536)
  assert_true(bytes(32).unwrap() != bytes(32).unwrap())
  assert_eq(uuid_v7(-1L), None)
  assert_eq(uuid_v7(0x1000000000000L), None)
  assert_true(uuid_v7(0L).unwrap().has_prefix("00000000-0000-7"))
  assert_eq(uuid_v4().unwrap().length(), 36)
}
