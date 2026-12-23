///|
test "P1-8 mail signatures after metadata" {
  for
    meta in [
      "rename from x\nrename to y", "old mode 100644\nnew mode 100755", "new file mode 100644",
    ] {
    assert_eq(
      @diff.parse_patch("diff --git a/x b/y\n" + meta + "\n-- \n2.44.0\n").length(),
      1,
    )
  }
}

///|
test "P1-8 binary entry after plain text" {
  let files = @diff.parse_patch(
    "--- A/1\n+++ B/1\n@@ -1 +1 @@\n-a\n+b\nBinary files A/2 and B/2 differ\n",
  )
  assert_eq(files.length(), 2)
  assert_true(!files[0].binary && files[1].binary)
  assert_eq(files[1].new_path, "B/2")
}

///|
test "P1-8 CRLF transport and no-prefix" {
  let p = @diff.parse_patch(
      "diff --git a/f a/f\r\n--- a/f\r\n+++ a/f\r\n@@ -1 +1 @@\r\n-a\r\n+b\r\n",
    )[0]
  assert_eq(p.new_path, "a/f")
  assert_eq(p.apply("a\n"), "b\n")
}

///|
test "P1-8 literal b directory in path" {
  let p = @diff.parse_patch(
      "diff --git a/x b/y b/x b/y\nold mode 100644\nnew mode 100755\n",
    )[0]
  assert_eq((p.old_path, p.new_path), ("x b/y", "x b/y"))
}

///|
test "P1-10 repeated HTML JSON and SQL keep separate edits" {
  let table = "<table>\n" +
    "<tr>\n  <td>\n    <input>\n  </td>\n  <td>\n    yes\n  </td>\n</tr>\n".repeat(
      80,
    ) +
    "</table>\n"
  let json = "  {\n    \"type\": \"item\",\n    \"enabled\": true\n  },\n".repeat(
    150,
  )
  let row = "INSERT INTO t VALUES (0, 0, 0);\n"
  for
    i, pair in [
      (table, table),
      (json, json),
      (
        row.repeat(1000),
        row.repeat(300) + "INSERT INTO t VALUES (9, 9, 9);\n" + row.repeat(700),
      ),
    ] {
    let d = @diff.compare(
      "first\n" + pair.0 + "last\n",
      "FIRST\n" + pair.1 + "LAST\n",
    )
    assert_eq((d.stats.added, d.stats.deleted), (if i == 2 { 3 } else { 2 }, 2))
  }
}
