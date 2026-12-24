///|
test "ready Arabic and Hebrew words use the integer rule for a regional tag" {
  let ar = words_for_language(() => "ar-EG")
  let he = words_for_language(() => "he_IL")
  for
    (count, expected) in [
      (0, "0 تطابقات"),
      (1, "1 تطابق"),
      (2, "2 تطابقان"),
      (3, "3 تطابقات"),
      (11, "11 تطابق"),
      (100, "100 تطابق"),
    ] {
    assert_eq(ar(Matches(count), ""), expected)
  }
  assert_eq(he(Matches(1), ""), "1 התאמה")
  assert_eq(he(Matches(2), ""), "2 התאמות")
  assert_eq(he(Matches(9), ""), "9 התאמות")
}
