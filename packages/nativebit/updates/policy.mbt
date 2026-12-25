///|
#derive(Eq, Debug)
pub(all) enum Failure {
  Unsupported
  BadPackage
  BadSignature
  BadManifest
  WrongApp
  Expired
  Transport(@http.Failure)
  Response
  Storage
  Integrity
  BadArchive
  CodeSignature
  Translocated
  NotWritable
}

///|
/// The update configuration embedded by the packager, never from a feed.
pub struct Package {
  identifier : String
  target : String
  version : String
  feed : String
  public_key : Bytes
}

///|
pub struct Offer {
  version : String
  archive : String
  size : Int32
  sha256 : Bytes
  expires : Int64?
}

///|
/// Verify the exact wire bytes with an uncompressed SEC1 point and raw r || s.
pub type Verify = (Bytes, Bytes, Bytes) -> Result[Unit, Failure]

///|
pub fn unsupported(_ : Bytes, _ : Bytes, _ : Bytes) -> Result[Unit, Failure] {
  Err(Unsupported)
}

///|
fn object(data : Bytes) -> Map[String, Json]? {
  guard data.length() <= 16384 else { return None }
  let text = @utf8.decode(data) catch { _ => return None }
  let json = @json.parse(
    text,
    reject_duplicate_keys=true,
    preserve_number_repr=true,
  ) catch {
    _ => return None
  }
  guard json is Object(fields) else { return None }
  Some(fields)
}

///|
fn version(text : String) -> (Int32, Int32, Int32)? {
  let parts = text.split(".").to_array()
  guard parts.length() == 3 else { return None }
  let values = []
  for part in parts {
    guard part.length() > 0 &&
      part.length() <= 9 &&
      (part.length() == 1 || part[0] != '0') &&
      part.iter().all(c => c is ('0'..<='9')) else {
      return None
    }
    values.push(@string.parse_int(part) catch { _ => return None })
  }
  Some((values[0], values[1], values[2]))
}

///|
pub fn Package::read(data : Bytes) -> Result[Package, Failure] {
  guard object(data) is Some(m) &&
    m.length() == 5 &&
    m.get("identifier") is Some(String(identifier)) &&
    !identifier.is_empty() &&
    m.get("version") is Some(String(v)) &&
    version(v) is Some(_) &&
    m.get("target") is Some(String(target)) &&
    target is ("macos-x64" | "macos-arm64" | "windows-x64" | "linux-x64") &&
    m.get("feed") is Some(String(feed)) &&
    feed.has_prefix("https://") &&
    m.get("publicKey") is Some(String(key)) &&
    key.length() == 130 &&
    key.has_prefix("04") else {
    return Err(BadPackage)
  }
  let public_key = @hex.decode(key) catch { _ => return Err(BadPackage) }
  Ok({ identifier, target, version: v, feed, public_key, })
}

///|
fn integer(value : Json?) -> Int64? {
  guard value is Some(Number(_, repr=Some(s))) &&
    s.iter().all(c => c is ('0'..<='9')) else {
    return None
  }
  Some(@string.parse_int64(s) catch { _ => return None })
}

///|
/// Verify before decoding. None means current, older or previously rolled back.
/// Times are UTC Unix seconds. Check expiry again before installation.
pub fn Package::check(
  self : Package,
  feed : Bytes,
  verify~ : Verify,
  now~ : Int64,
  rolled_back? : String,
) -> Result[Offer?, Failure] {
  guard feed.length() > 129 && feed.length() <= 16384 && feed[128] == 10 else {
    return Err(BadSignature)
  }
  let header = @utf8.decode(feed[:128]) catch { _ => return Err(BadSignature) }
  let signature = @hex.decode(header) catch { _ => return Err(BadSignature) }
  guard signature.length() == 64 else { return Err(BadSignature) }
  let manifest = feed[129:].to_owned()
  if verify(self.public_key, manifest, signature) is Err(e) {
    return Err(e)
  }
  guard object(manifest) is Some(m) &&
    integer(m.get("format")) == Some(1L) &&
    m.get("identifier") is Some(String(id)) &&
    m.get("target") is Some(String(target)) &&
    m.get("version") is Some(String(v)) &&
    version(v) is Some(next) &&
    m.get("archive") is Some(String(archive)) &&
    archive.length() <= 132 &&
    archive.length() > 4 &&
    archive[0] != '.' &&
    archive.has_suffix(".zip") &&
    archive
    .iter()
    .all(c => c is ('A'..<='Z' | 'a'..<='z' | '0'..<='9' | '-' | '_' | '.')) &&
    m.get("sha256") is Some(String(hash)) &&
    hash.length() == 64 &&
    integer(m.get("size")) is Some(size) &&
    size > 0 &&
    size <= 268435456 else {
    return Err(BadManifest)
  }
  guard id == self.identifier && target == self.target else {
    return Err(WrongApp)
  }
  let sha256 = @hex.decode(hash) catch { _ => return Err(BadManifest) }
  let expires = integer(m.get("expires"))
  if m.contains("expires") {
    guard m.length() == 8 && expires is Some(end) else {
      return Err(BadManifest)
    }
    guard now < end else { return Err(Expired) }
  } else if m.length() != 7 {
    return Err(BadManifest)
  }
  guard version(self.version) is Some(current) else { return Err(BadPackage) }
  if rolled_back is Some(floor) {
    guard version(floor) is Some(previous) else { return Err(BadPackage) }
    if next <= previous {
      return Ok(None)
    }
  }
  if next <= current {
    return Ok(None)
  }
  Ok(Some({ version: v, archive, size: size.to_int(), sha256, expires, }))
}
