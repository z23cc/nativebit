///|
fn packaged() -> @updates.Package {
  @updates.Package::read(
    b"{\"identifier\":\"dev.app\",\"version\":\"2.9.0\",\"feed\":\"https://app.test/latest.json\",\"target\":\"macos-arm64\",\"publicKey\":\"0400000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000\"}",
  ).unwrap()
}

///|
let valid_manifest =
  #|{"format":1,"identifier":"dev.app","target":"macos-arm64","version":"2.10.0","archive":"App_2.10.0.zip","size":10,"sha256":"1111111111111111111111111111111111111111111111111111111111111111"}

///|
fn checked(
  text : String,
  reject? : String,
) -> Result[@updates.Offer?, @updates.Failure] {
  packaged().check(
    Bytes::make(128, 48) + b"\n" + @utf8.encode(text),
    verify=(_, _, _) => Ok(()),
    now=100L,
    rolled_back?=reject,
  )
}

///|
test "manifest is verified byte for byte before parsing" {
  let pkg = packaged()
  let junk = b"\xff"
  let signature = Bytes::make(64, 0)
  let mut calls = 0
  let check = (wire, sig) => {
    pkg.check(
      sig + b"\n" + wire,
      verify=(key, data, s) => {
        calls += 1
        if key == pkg.public_key && data == junk && s == signature {
          Err(Unsupported)
        } else {
          Err(BadSignature)
        }
      },
      now=0L,
    )
  }
  assert_true(check(junk, Bytes::make(128, 48)) is Err(Unsupported))
  assert_true(check(junk, b"") is Err(BadSignature))
  assert_true(
    check(Bytes::make(16385, 0), Bytes::make(128, 48)) is Err(BadSignature),
  )
  assert_eq(calls, 1)
  assert_true(
    pkg.check(
      Bytes::make(128, 48) + b"\n" + junk,
      verify=@updates.unsupported,
      now=0L,
    )
    is Err(Unsupported),
  )
}

///|
test "numeric versions and rollback suppression allow the next release" {
  assert_true(
    checked(valid_manifest)
    is Ok(Some({ version: "2.10.0", size: 10, expires: None, .. })),
  )
  assert_true(checked(valid_manifest, reject="2.11.0") is Ok(None))
  assert_true(checked(valid_manifest, reject="2.10.0") is Ok(None))
  assert_true(checked(valid_manifest, reject="2.9.1") is Ok(Some(_)))
  for v in ["2.9.0", "1.20.0"] {
    assert_true(
      checked(valid_manifest.replace(old="2.10.0", new=v)) is Ok(None),
    )
  }
  for v in ["3.0", "3.00.1", "3.0.1-beta", "3.0.-1", "3.1.1234567890"] {
    assert_true(
      checked(valid_manifest.replace(old="2.10.0", new=v)) is Err(BadManifest),
    )
  }
  for wrong in ["dev.app", "macos-arm64"] {
    assert_true(
      checked(valid_manifest.replace(old=wrong, new="other")) is Err(WrongApp),
    )
  }
}

///|
test "a packaged Linux app is accepted for the one supported processor" {
  let read = (target : String) => {
    @updates.Package::read(
      @utf8.encode(
        "{\"identifier\":\"dev.app\",\"version\":\"2.9.0\",\"feed\":\"https://app.test/latest.json\",\"target\":\"\{target}\",\"publicKey\":\"04\{"0".repeat(128)}\"}",
      ),
    )
  }
  assert_true(read("linux-x64") is Ok(_))
  assert_true(read("linux-arm64") is Err(_))
}

///|
test "expiry is optional but binding and ambiguous metadata is rejected" {
  let add = (item : String) => {
    valid_manifest.replace(old="}", new="," + item + "}")
  }
  assert_true(checked(add("\"expires\":100")) is Err(Expired))
  assert_true(
    checked(add("\"expires\":101")) is Ok(Some({ expires: Some(101L), .. })),
  )
  for
    item in [
      "\"expires\":null", "\"expires\":-1", "\"size\":1", "\"extra\":true", "\"expires\":1.5",
      "\"expires\":999999999999999999999999",
    ] {
    assert_true(checked(add(item)) is Err(BadManifest), msg=item)
  }
  for n in ["0", "-1", "268435457", "1e2", "1.1"] {
    assert_true(
      checked(valid_manifest.replace(old=":10,", new=":" + n + ","))
      is Err(BadManifest),
      msg=n,
    )
  }
  for
    name in [
      "../x.zip", "x:stream.zip", "//x.zip", "%00.zip", "x.zip?q", "\\\\x.zip", "a.tar",
    ] {
    assert_true(
      checked(valid_manifest.replace(old="App_2.10.0.zip", new=name))
      is Err(BadManifest),
      msg=name,
    )
  }
}
