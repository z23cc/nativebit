///|
fn row_picture(_ : @markdown.Image) -> @signal.ImageSource? {
  Some(Key("picture"))
}

///|
fn TextRows::check_update(
  self : TextRows,
  sc : @signal.Scope,
  next : TextSource,
) -> Unit raise {
  let old = self.rows.map(row => row.key)
  let rev = self.log.peek().rev
  let boundaries = self.blocks.copy()
  self.update(next)
  let fresh = TextRows::new(sc, self.ask)
  fresh.update(next)
  assert_eq(self.blocks, fresh.blocks)
  assert_eq(self.starts, fresh.starts)
  assert_eq(self.rows.length(), fresh.rows.length())
  assert_eq(
    self.index.length(),
    self.rows.length() + self.rows.filter(row => row.text != row.key).length(),
  )
  let items = self.items(_ => ())
  let mut count = 0
  for i, row in self.rows {
    assert_true(row.is_same(fresh.rows[i]), msg="row \{i}")
    assert_eq(self.index.get(row.key), Some(i))
    assert_eq(self.index.get(row.text), Some(i))
    assert_eq(self.starts[i], count)
    for j in 0..<row.body.items() {
      let key = (items.key)(count)
      assert_eq((items.index)(key), Some(count))
      assert_eq((items.text)(count), row.body.item_text(j))
      count += 1
    }
  }
  assert_eq(self.starts.length(), self.rows.length() + 1)
  assert_eq((items.count)(), count)
  assert_true(self.rows.last() is Some({ body: End, .. }))
  let keys = self.rows.map(row => row.key)
  let log = self.log.peek()
  if log.rev == rev {
    assert_eq(keys, old)
  } else {
    assert_eq(log.rev, rev + 1U)
    guard log.edits.last() is Some(Splice(at, gone, added)) else {
      fail("expected a splice")
    }
    assert_true(at >= 0 && gone >= 0 && added >= 0 && at + gone <= old.length())
    assert_eq(keys.length(), old.length() - gone + added)
    let replay = old[:at].to_owned()
    replay.append(keys[at:at + added].to_owned())
    replay.append(old[at + gone:].to_owned())
    assert_eq(replay, keys)
  }
  if self.streamed {
    let kept = self.stream.kept()
    if kept > 0 {
      let end = boundaries.get(kept).unwrap_or(old.length() - 1)
      assert_eq(keys[:end].to_owned(), old[:end].to_owned())
    }
  }
}

///|
test "row updates agree with fresh reads across middle edits and source changes" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  let sources : Array[TextSource] = [
    Markdown(""),
    Markdown("a\n\nb\n\nc"),
    Markdown("a\n\nc"),
    Markdown("a\n\n# inserted\n\nb\n\nc"),
    Growing("a\n\n**b"),
    Markdown("a\n\n**b"),
    Growing("a\n\n**b**"),
    Markdown("> - [ ] x\n> - y\n\n---\n\n![pic](p)"),
    Document({
      blocks: [Quote([]), Rule, Heading(3, [Text(@markdown.Span::new("end"))])],
    }),
    Document(@markdown.parse("a\n\n---\n\n|x|y|\n|-|-|\n|p|q|")),
    Growing("a\n\nleft ![pic](p) right\n\nc"),
    Markdown("a\n\n```txt\nb\n```\n\nc"),
  ]
  for pictures in [false, true] {
    for a in sources {
      for b in sources {
        let rows = TextRows::new(sc, image => {
          if pictures {
            row_picture(image)
          } else {
            None
          }
        })
        rows.update(a)
        rows.check_update(sc, b)
      }
    }
  }
  sc.dispose()
}

///|
test "finished block keys survive every split and successive chunks" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  let text = "# Title\n\none **two** ![alt](p)\n\n> quote\n> - a\n> - b\n\n---\n\n" +
    "```mbt\ncode\n```\n\nintro\n| A | B |\n| :- | -: |\n| x | y |\n\nend"
  let whole = TextRows::new(sc, row_picture)
  whole.update(Markdown(text))
  assert_eq(whole.blocks, [0, 1, 3, 6, 7, 8, 9, 10])
  for split in 0..<(text.length() + 1) {
    let rows = TextRows::new(sc, row_picture)
    rows.update(Growing(text[:split].to_owned()))
    rows.check_update(sc, Growing(text))
    rows.check_update(sc, Markdown(text))
  }
  for step in [1, 3, 7] {
    let rows = TextRows::new(sc, row_picture)
    for end = 0; end < text.length(); end = end + step {
      rows.check_update(sc, Growing(text[:end].to_owned()))
    }
    rows.check_update(sc, Markdown(text))
  }
  sc.dispose()
}

///|
test "selection items skip rules and pictures and use tabs only within table rows" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  let rows = TextRows::new(sc, row_picture)
  rows.update(
    Markdown("a\n\n---\n\n![pic](url)\n\nA|B\n-|-\nx|y\nz\n\n---\n\nb"),
  )
  let items = rows.items(_ => ())
  let expected = ["a", "A", "B", "x", "y", "z", "", "b"]
  assert_eq((items.count)(), expected.length())
  for i, value in expected {
    assert_eq((items.index)((items.key)(i)), Some(i))
    assert_eq((items.text)(i), value)
    assert_eq(
      (items.joint)(i),
      if i == 2 || i == 4 || i == 6 {
        "\t"
      } else {
        "\n"
      },
    )
  }
  sc.dispose()
}

///|
test "one token at the end of ten thousand paragraphs leaves the settled rows alone" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  let rows = TextRows::new(sc, _ => None)
  let text = "a\n\n".repeat(9999) + "tail"
  rows.update(Growing(text))
  let rev = rows.log.peek().rev
  let before = rows.rows.copy()
  rows.update(Growing(text + "!"))
  assert_eq(rows.log.peek().rev, rev)
  assert_eq(rows.stream.kept(), 9999)
  assert_eq(rows.rows.length(), 10001)
  for i in 0..<9999 {
    assert_true(physical_equal(before[i], rows.rows[i]))
  }
  assert_eq(rows.rows[9999].body.item_text(0), "tail!")
  sc.dispose()
}
