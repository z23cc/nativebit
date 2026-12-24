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
test "only the lines in the ranges are accepted or reverted" {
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

///|
test "distinct lines of a hunk one by one, in any order, are the hunk" {
  let mut seed = 4211
  let random = (n : Int32) => {
    seed = seed * 48271 % 32749
    seed % n
  }
  let bare = (s : String) => s.trim_end(chars="\n").to_owned()
  for _ in 0..<150 {
    // Every line is another one, so that its text names it. The hunks stand apart.
    let old = []
    let new = []
    let mut n = 0
    let line = () => {
      n += 1
      "line \{n}"
    }
    for _ in 0..<(1 + random(3)) {
      if random(3) > 0 {
        let same = line()
        old.push(same)
        new.push(same)
      }
      for _ in 0..<random(4) {
        old.push(line())
      }
      for _ in 0..<random(4) {
        new.push(line())
      }
    }
    let end = () => if random(2) == 0 { "\n" } else { "" }
    let old = if old.is_empty() { "" } else { old.join("\n") + end() }
    let new = if new.is_empty() { "" } else { new.join("\n") + end() }
    let d = @diff.compare(old, new)
    for i, h in d.hunks {
      let lines = [
        ..Array::makei(h.old_end - h.old_start, k => {
          (true, bare(d.old[h.old_start + k]))
        }),
        ..Array::makei(h.new_end - h.new_start, k => {
          (false, bare(d.new[h.new_start + k]))
        }),
      ]
      for k in 1..<lines.length() {
        lines.swap(k, random(k + 1))
      }
      for accept in [true, false] {
        let mut from = old
        let mut to = new
        for line in lines {
          let now = @diff.compare(from, to)
          let source = if line.0 { now.old } else { now.new }
          for g in now.hunks {
            let (a, z) = if line.0 {
              (g.old_start, g.old_end)
            } else {
              (g.new_start, g.new_end)
            }
            for at in a..<z {
              if bare(source[at]) == line.1 {
                let hit = (at, at + 1)
                let (x, y) = if line.0 { (hit, (0, 0)) } else { ((0, 0), hit) }
                if accept {
                  from = now.accept_lines(x, y).unwrap()
                } else {
                  to = now.revert_lines(x, y).unwrap()
                }
              }
            }
          }
        }
        if accept {
          assert_eq(Some(from), d.accept_hunk(i))
        } else {
          assert_eq(Some(to), d.revert_hunk(i))
        }
      }
    }
  }
}
