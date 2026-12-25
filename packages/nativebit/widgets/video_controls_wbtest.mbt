///|
test "media time, fraction and rate helpers are exact and hostile-safe" {
  assert_eq(format_media_time(0.0), "0:00")
  assert_eq(format_media_time(65.9), "1:05")
  assert_eq(format_media_time(3661.0), "1:01:01")
  assert_eq(format_media_time(-3.0), "0:00")
  assert_eq(format_media_time(0.0 / 0.0), "0:00")
  assert_eq(format_media_time(1.0 / 0.0), "0:00")
  assert_eq(media_fraction(30.0, 60.0), 0.5)
  assert_eq(media_fraction(90.0, 60.0), 1.0)
  assert_eq(media_fraction(10.0, 0.0), 0.0)
  assert_eq(media_fraction(0.0 / 0.0, 60.0), 0.0)
  assert_eq(next_media_rate(1.0), 1.25)
  assert_eq(next_media_rate(2.0), 0.5)
  assert_eq(next_media_rate(0.0 / 0.0), 1.0)
}
