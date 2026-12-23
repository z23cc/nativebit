///|
test "P36 plain unified patch preserves CRLF, context, offsets and missing LF" {
  let files = @diff.parse_patch(
    "--- old name\t2025\n+++ new name\t2026\n" +
    "@@ -1,2 +1,3 @@ first\n head\r\n-old\r\n+new\r\n+more\n" +
    "@@ -4 +5 @@\n-last\n\\ No newline at end of file\n" +
    "+end\n\\ No newline at end of file\n" +
    "--- x\n+++ y\n@@ -1,0 +2 @@\n+insert\n",
  )
  assert_eq(files.length(), 2)
  let f = files[0]
  assert_true(f.status is @diff.Modified)
  assert_eq((f.old_path, f.new_path), ("old name", "new name"))
  assert_eq(f.hunks[0].header, "@@ -1,2 +1,3 @@ first")
  assert_eq((f.hunks[1].old_start, f.hunks[1].new_start), (3, 4))
  assert_eq(
    f.apply("head\r\nold\r\nmid\nlast"),
    "head\r\nnew\r\nmore\nmid\nend",
  )
  assert_eq(files[1].apply("a\nb\n"), "a\ninsert\nb\n")
}

///|
test "P36 git creation and deletion check source and result" {
  let files = @diff.parse_patch(
    "diff --git a/x b/x\nnew file mode 100644\n--- /dev/null\n+++ b/x\n" +
    "@@ -0,0 +1 @@\n+added\n" +
    "diff --git a/y b/y\ndeleted file mode 100755\n--- a/y\n+++ /dev/null\n" +
    "@@ -1 +0,0 @@\n-removed\n",
  )
  assert_eq(files.length(), 2)
  let create = files[0]
  let remove = files[1]
  assert_true(create.status is @diff.Created)
  assert_eq((create.new_path, create.new_mode), ("x", Some("100644")))
  assert_eq(create.apply(""), "added\n")
  assert_true(
    (Ok(create.apply("occupied")) catch { e => Err(e) })
    is Err(@diff.SourceMismatch(1, _)),
  )
  assert_true(remove.status is @diff.Deleted)
  assert_eq((remove.old_path, remove.old_mode), ("y", Some("100755")))
  assert_eq(remove.apply("removed\n"), "")
  assert_true(
    (Ok(remove.apply("removed\nextra\n")) catch { e => Err(e) })
    is Err(@diff.SourceMismatch(_, _)),
  )
}

///|
test "P36 git metadata, quoted UTF-8 paths, mode and binary formats" {
  let files = @diff.parse_patch(
    "diff --git a/old name b/new name\nsimilarity index 100%\n" +
    "rename from old name\nrename to new name\n" +
    "diff --git a/foo b/bar\ncopy from foo\ncopy to bar\n" +
    "diff --git \"a/\\347\\225\\214\" \"b/\\347\\225\\214\"\n" +
    "old mode 100644\nnew mode 100755\n" +
    "diff --git a/logo b/logo\nBinary files a/logo and b/logo differ\n" +
    "diff --git a/data b/data\nGIT binary patch\nliteral 0\nHcmV?d00001\n",
  )
  assert_eq(files.length(), 5)
  assert_true(files[0].status is @diff.Renamed)
  assert_eq((files[0].old_path, files[0].new_path), ("old name", "new name"))
  assert_true(files[1].status is @diff.Copied)
  assert_eq((files[1].old_path, files[1].new_path), ("foo", "bar"))
  assert_true(files[2].status is @diff.ModeOnly)
  assert_eq((files[2].old_path, files[2].new_path), ("界", "界"))
  assert_eq(files[2].old_mode, Some("100644"))
  assert_eq(files[2].new_mode, Some("100755"))
  for i in 0..<3 {
    assert_eq(files[i].apply("body"), "body")
  }
  for i in 3..<5 {
    assert_true(files[i].binary)
    assert_true(
      (Ok(files[i].apply("")) catch { e => Err(e) })
      is Err(@diff.SourceMismatch(_, _)),
    )
  }
}

///|
test "P36 malformed patches identify the offending line" {
  let header = "--- a\n+++ b\n"
  for
    case in [
      ("not a diff", 1),
      ("diff --git one\n", 1),
      ("diff --git \"a/\\399\" b/foo\n", 1),
      ("--- a\nwrong\n", 2),
      (header, 1),
      (header + "@@ -0 +1 @@\n-a\n+b\n", 3),
      (header + "@@ -99999999999 +1 @@\n", 3),
      (header + "@@ -2147483647,3 +1 @@\n", 3),
      (header + "@@ -1 +1 @@\n-a\n", 5),
      (header + "@@ -1 +1 @@\n!a\n+b\n", 4),
      (header + "@@ -1 +1 @@\n-a\n+b\n+extra\n", 6),
    ] {
    guard (Ok(@diff.parse_patch(case.0)) catch { e => Err(e) })
      is Err(@diff.BadPatch(line, _)) else {
      fail("accepted malformed patch \{case.0}")
    }
    assert_eq(line, case.1)
  }
}

///|
test "P36 apply rejects wrong context, coordinates and text past final line" {
  let header = "--- x\n+++ x\n"
  let patch = @diff.parse_patch(header + "@@ -1,2 +1,2 @@\n ctx\n-a\n+b\n")[0]
  assert_true(
    (Ok(patch.apply("wrong\na\n")) catch { e => Err(e) })
    is Err(@diff.SourceMismatch(3, _)),
  )
  assert_true(
    (Ok(patch.apply("ctx\nc\n")) catch { e => Err(e) })
    is Err(@diff.SourceMismatch(3, _)),
  )
  for
    body in [
      "@@ -1 +2 @@\n-a\n+b\n", "@@ -1 +1 @@\n-a\n+b\n@@ -1 +1 @@\n-a\n+c\n", "@@ -1 +1 @@\n-a\n+b\n\\ No newline at end of file\n",
    ] {
    let f = @diff.parse_patch(header + body)[0]
    assert_true(
      (Ok(f.apply("a\nrest\n")) catch { e => Err(e) })
      is Err(@diff.SourceMismatch(_, _)),
    )
  }
}

///|
test "P36 format-patch skips mail headers, diffstat and signature" {
  let files = @diff.parse_patch(
    "From a1b2 Mon Sep 17 00:00:00 2001\nSubject: [PATCH] edit\n\n---\n x | 2 +-\n\n" +
    "diff --git a/x b/x\nindex 1..2 100644\n--- a/x\n+++ b/x\n" +
    "@@ -1 +1 @@\n-before\n+after\n-- \n2.42.0\n",
  )
  assert_eq(files.length(), 1)
  assert_eq(files[0].apply("before\n"), "after\n")
}
