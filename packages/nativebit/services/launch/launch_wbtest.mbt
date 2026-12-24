///|
test "application identity keeps Unicode paths and returns typed missing metadata" {
  let text = "/资源\u0000笔记\u00001.2.3\u000042\u0000org.notes"
  guard AppInfo::decode(text) is Ok(info) else { fail("info") }
  assert_eq(info.resources, "/资源")
  assert_eq(info.name, "笔记")
  assert_eq(info.version, "1.2.3")
  assert_eq(info.build, "42")
  assert_eq(info.identifier, "org.notes")
  assert_true(AppInfo::decode("") is Err(Absent(NeedsPackage)))
}
