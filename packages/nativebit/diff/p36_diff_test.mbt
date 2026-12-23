///|
fn check_reconstruction(old : String, new : String) -> Unit raise {
  let d = @diff.compare(old, new)
  assert_eq(d.old.join(""), old)
  assert_eq(d.new.join(""), new)
  let forward = StringBuilder()
  let backward = StringBuilder()
  let mut a = 0
  let mut b = 0
  let mut added = 0
  let mut deleted = 0
  for index, h in d.hunks {
    assert_true(h.old_start >= a && h.new_start >= b)
    assert_eq(h.old_start - a, h.new_start - b)
    assert_true(h.old_start < h.old_end || h.new_start < h.new_end)
    for i in a..<h.old_start {
      forward.write_string(d.old[i])
    }
    for i in b..<h.new_start {
      backward.write_string(d.new[i])
    }
    a = h.old_start
    b = h.new_start
    for pair in d.pairs(index) {
      assert_true(pair.left != None || pair.right != None)
      if pair.left is Some(i) {
        assert_eq(i, a)
        backward.write_string(d.old[i])
        a += 1
      }
      if pair.right is Some(i) {
        assert_eq(i, b)
        forward.write_string(d.new[i])
        b += 1
      }
    }
    assert_eq((a, b), (h.old_end, h.new_end))
    deleted += a - h.old_start
    added += b - h.new_start
  }
  for i in a..<d.old.length() {
    forward.write_string(d.old[i])
  }
  for i in b..<d.new.length() {
    backward.write_string(d.new[i])
  }
  assert_eq((d.stats.added, d.stats.deleted), (added, deleted))
  assert_eq(forward.to_string(), new)
  assert_eq(backward.to_string(), old)
}

///|
test "P36 randomized hunks and split pairs reconstruct both sources" {
  let mut seed = 3671
  fn next(n : Int32) -> Int32 {
    seed = seed * 48271 % 32749
    seed % n
  }
  let lines = ["\n", "a\n", "b\n", "a\r\n", "  x\n", "}\n", "界😀\n"]
  fn sample() -> String {
    let out = StringBuilder()
    for _ in 0..<next(35) {
      out.write_string(lines[next(lines.length())])
    }
    if next(3) == 0 {
      out.write_string("e\u{301}")
    }
    out.to_string()
  }
  for _ in 0..<250 {
    check_reconstruction(sample(), sample())
  }
}

///|
test "P36 100k equal, disjoint and alternating lines stay bounded" {
  let a = "a\n".repeat(100000)
  assert_true(@diff.compare(a, a).hunks.is_empty())
  let b = "b\n".repeat(100000)
  let different = @diff.compare(a, b)
  assert_eq(different.hunks.length(), 1)
  assert_eq((different.stats.added, different.stats.deleted), (100000, 100000))
  assert_eq(different.accept_hunk(0), Some(b))
  check_reconstruction("a\nb\n".repeat(50000), "b\na\n".repeat(50000))
}

///|
test "P36 accepting or reverting a single hunk preserves unrelated bytes" {
  let d = @diff.compare("a\r\nsame\nold", "b\nsame\nnew\n")
  assert_eq(d.hunks.length(), 2)
  assert_eq(d.accept_hunk(0), Some("b\nsame\nold"))
  assert_eq(d.revert_hunk(1), Some("b\nsame\nold"))
  assert_eq(d.accept_hunk(2), None)
  assert_eq(d.revert_hunk(-1), None)
  let spaced = @diff.compare("  a\tb\r\n", "ab\n", ignore_whitespace=true)
  assert_true(spaced.hunks.is_empty())
  assert_eq(spaced.old, ["  a\tb\r\n"])
  assert_eq(spaced.new, ["ab\n"])
}

///|
test "P36 split pairs align a related line after an insertion" {
  let rows = @diff.compare("let count = 1\n", "extra\nlet count = 2\n").pairs(0)
  assert_eq(rows.map(p => (p.left, p.right)), [
    (None, Some(0)),
    (Some(0), Some(1)),
  ])
}

///|
test "P36 inline UTF-16 ranges keep marks and joined emoji intact" {
  let c = @diff.inline_changes("😀 a\u{301} 中文", "😀 e\u{301} 中字")
  assert_eq(c.left, [(3, 5), (7, 8)])
  assert_eq(c.right, [(3, 5), (7, 8)])
  let emoji = @diff.inline_changes("👩‍💻 end", "👨‍💻 end")
  assert_eq(emoji.left, [(0, 5)])
  assert_eq(emoji.right, [(0, 5)])
  let word = @diff.inline_changes("let count = 1", "let total = 1")
  assert_eq(word.left, [(4, 9)])
  assert_eq(word.right, [(4, 9)])
  let long = "x ".repeat(1000)
  let capped = @diff.inline_changes(long + "a", long + "b")
  assert_true(capped.left.is_empty() && capped.right.is_empty())
}
