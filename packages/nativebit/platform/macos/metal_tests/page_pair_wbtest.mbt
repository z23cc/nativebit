///|
test "two pending downloads in the same frame both reach the application" {
  with_files("pair", (j, folder, got) => {
    let first = j.a + "/d/plain?2"
    let last = j.a + "/d/plain?3"
    let build = page_file(7, "")
    println("Same-frame download test on WebKit \{build}")
    errdefer {
      let offered = got.map(d => (d.url, d.name))
      println(
        "Same-frame permissions \{@debug.to_string(j.asked)} offers \{@debug.to_string(offered)}",
      )
    }
    // No pump or permission reply between these two clicks.
    Judge::link("/d/plain?2", name="first.txt")
    Judge::link("/d/plain?3", name="last.txt")
    j.until("both link permissions", () => j.asked.length() >= 3)
    assert_eq(j.asked[1:].to_owned(), [first, last])
    assert_eq(j.kinds[1:].to_owned(), [Link, Link])
    j.until("same frame", () => got.length() >= 2)
    assert_eq(got.length(), 2)
    let offers = got.map(d => (d.url, d.name))
    assert_true(offers.contains((first, "first.txt")))
    assert_true(offers.contains((last, "last.txt")))
    assert_eq(got[0].state.peek(), Asking)
    assert_eq(got[1].state.peek(), Asking)
    for file in got {
      assert_true(file.save(folder + "/" + file.name))
    }
    for file in got {
      j.ends(file, Done)
      assert_eq(page_file(1, folder + "/" + file.name), "new")
    }
    j.truth("same frame")
    assert_eq(j.page.state().url, j.a + "/base")
    assert_eq(got.length(), 2)
    assert_eq(j.asked.length(), 3)
  })
}
