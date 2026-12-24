///|
test "lines are followed while they stay side by side" {
  let follow = (old : String, new : String, a : Int32, b : Int32) => {
    @diff.compare(old, new).follow(a, b)
  }
  assert_eq(follow("a\nb\nc\n", "a\nb\nc\n", 0, 3), Some((0, 3)))
  assert_eq(follow("a\nb\nc\n", "x\na\nb\nc\n", 0, 2), Some((1, 3)))
  assert_eq(follow("a\nb\nc\n", "b\nc\n", 1, 3), Some((0, 2)))
  assert_eq(follow("a\nb\nc\n", "a\nb\nx\nc\n", 0, 2), Some((0, 2)))
  assert_eq(follow("a\nb\nc\n", "a\nb\nx\nc\n", 1, 3), None)
  assert_eq(follow("a\nb\nc\n", "a\nB\nc\n", 1, 2), None)
  assert_eq(follow("a\nb\nc\n", "a\nc\n", 0, 3), None)
  assert_eq(follow("a\n", "a\n", 0, 0), None)
  assert_eq(follow("a\n", "a\n", 0, 2), None)
}
