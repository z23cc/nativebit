///|
#borrow(key, data, signature)
extern "C" fn verify_raw(
  key : Bytes,
  data : Bytes,
  size : Int32,
  signature : Bytes,
) -> Int32 = "nb_update_verify"

///|
/// Desktop verification port for Package::check.
pub fn verify(
  key : Bytes,
  data : Bytes,
  signature : Bytes,
) -> Result[Unit, @policy.Failure] {
  guard key.length() == 65 &&
    key[0] == 4 &&
    data.length() <= 16384 &&
    signature.length() == 64 else {
    return Err(BadSignature)
  }
  match verify_raw(key, data, data.length(), signature) {
    1 => Ok(())
    -1 => Err(Unsupported)
    _ => Err(BadSignature)
  }
}

///|
#borrow(buf)
extern "C" fn read(buf : Bytes) -> Int32 = "nb_update_read"

///|
/// Only a packaged app with an embedded update configuration can check.
pub fn current() -> Result[@policy.Package, @policy.Failure] {
  let buf = Bytes::make(16384, 0)
  let n = read(buf)
  guard n > 0 else { return Err(Unsupported) }
  @policy.Package::read(buf[:n].to_owned())
}
