///|
/// A single bounded GET for FontSlices::add. Disposing the scope cancels it.
pub fn font_source(
  send : Send,
  scope : @signal.Scope,
  url : String,
) -> ((Bytes?) -> Unit) -> Unit {
  done => {
    let call = Call::new(Method::get(), url, max_download=33554432)
    let bytes = Buffer()
    let mut ok = false
    let started = send(scope, call, event => {
      match event {
        Data(_, Head(status, _)) => ok = status == 200
        Data(_, Chunk(part)) => if ok { bytes.write_bytesview(part) }
        End(Ok(_)) if ok => done(Some(bytes.to_bytes()))
        End(_) => done(None)
        _ => ()
      }
    })
    if started is Err(_) {
      done(None)
    }
  }
}
