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

///|
/// The model of the random test: old lines without the chosen ones, new ones only the chosen,
/// hunk by hunk, each line with an LF of its own.
fn chosen(
  d : @diff.Diff,
  old : (Int32) -> Bool,
  new : (Int32) -> Bool,
  base_old : Bool,
) -> Array[String] {
  let out = []
  let bare = (s : String) => s.trim_end(chars="\n").to_owned()
  let mut i = 0
  let mut j = 0
  let mut k = 0
  while i < d.old.length() || j < d.new.length() {
    if k < d.hunks.length() &&
      i == d.hunks[k].old_start &&
      j == d.hunks[k].new_start {
      let h = d.hunks[k]
      for x in h.old_start..<h.old_end {
        if old(x) {
          out.push(bare(d.old[x]))
        }
      }
      for x in h.new_start..<h.new_end {
        if new(x) {
          out.push(bare(d.new[x]))
        }
      }
      i = h.old_end
      j = h.new_end
      k += 1
    } else {
      out.push(bare(if base_old { d.old[i] } else { d.new[j] }))
      i += 1
      j += 1
    }
  }
  out
}

///|
fn split_lines(s : String) -> Array[String] {
  let parts = s.split("\n").map(p => p.to_owned()).collect()
  if parts.last() == Some("") {
    parts.pop() |> ignore
  }
  parts
}

///|
test "accepting or reverting lines one by one ends where the hunks end" {
  let mut seed = 977
  let random = (n : Int32) => {
    seed = seed * 48271 % 32749
    seed % n
  }
  // Few different lines, so that many are equal, and often no LF at the end.
  let text = () => {
    let s = Array::makei(random(9), _ => ["a", "b", "c", "d"][random(4)]).join(
      "\n",
    )
    if random(2) == 0 && s != "" {
      s + "\n"
    } else {
      s
    }
  }
  for _ in 0..<300 {
    let old = text()
    let new = text()
    let d = @diff.compare(old, new)
    let a = random(d.old.length() + 1)
    let b = random(d.new.length() + 1)
    let ra = (a, a + random(4))
    let rb = (b, b + random(4))
    let in_a = (i : Int32) => i >= ra.0 && i < ra.1
    let in_b = (i : Int32) => i >= rb.0 && i < rb.1
    if d.accept_lines(ra, rb) is Some(s) {
      assert_eq(split_lines(s), chosen(d, i => !in_a(i), in_b, true))
    }
    if d.revert_lines(ra, rb) is Some(s) {
      assert_eq(split_lines(s), chosen(d, in_a, i => !in_b(i), false))
    }
    for accept in [true, false] {
      let mut from = old
      let mut to = new
      let mut steps = 0
      while true {
        let d = @diff.compare(from, to)
        let lines = []
        for h in d.hunks {
          for i in h.old_start..<h.old_end {
            lines.push(((i, i + 1), (0, 0)))
          }
          for i in h.new_start..<h.new_end {
            lines.push(((0, 0), (i, i + 1)))
          }
        }
        if lines.is_empty() {
          break
        }
        let (x, y) = lines[random(lines.length())]
        if accept {
          from = d.accept_lines(x, y).unwrap()
        } else {
          to = d.revert_lines(x, y).unwrap()
        }
        steps += 1
        assert_true(steps < 40)
      }
      assert_eq(from, to)
      assert_eq(from, if accept { new } else { old })
    }
    // All lines of one hunk at once are the hunk.
    for i, h in d.hunks {
      let x = (h.old_start, h.old_end)
      let y = (h.new_start, h.new_end)
      assert_eq(d.accept_lines(x, y), d.accept_hunk(i))
      assert_eq(d.revert_lines(x, y), d.revert_hunk(i))
    }
  }
}

///|
test "a line without a line end gets one when another follows" {
  let d = @diff.compare("a", "a\nb")
  assert_eq(d.accept_lines((0, 0), (1, 2)), Some("a\nb"))
  assert_eq(d.revert_lines((0, 1), (0, 0)), Some("a\na\nb"))
  assert_eq(@diff.compare("a\n", "a\n").accept_lines((0, 1), (0, 1)), None)
}
