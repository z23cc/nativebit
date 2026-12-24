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

///|
test "assets resolve inside desktop, Web and plain development roots" {
  let info = (base : String, suffix : String) => {
    AppInfo::decode(base + "\u0000App\u00001.0.0\u00001\u0000org.app" + suffix).unwrap()
  }
  assert_eq(asset("music/a b.wav"), Some("assets/music/a b.wav"))
  assert_eq(
    asset("a.png", info=info("/目录", "")),
    Some("/目录/assets/a.png"),
  )
  assert_eq(
    asset("a b.ttf", info=info("https://site/path/", "")),
    Some("https://site/path/assets/a%20b.ttf"),
  )
  assert_eq(
    asset("a.png", info=info("C:\\app", "\u0000assets-0123456789abcdef")),
    Some("C:\\app/assets-0123456789abcdef/a.png"),
  )
  assert_eq(
    asset("a.png", info=info("/tmp", "\u0000/project/My assets")),
    Some("/project/My assets/a.png"),
  )
  for
    bad in [
      "", "a/", "/a", "a//b", ".file", "../b", "C:/x", "a\\b", "a?..", "a%20", "a/../b",
    ] {
    assert_true(asset(bad) is None, msg=bad)
  }
}
