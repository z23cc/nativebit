///|
fn start(
  verb : String,
  url : String,
  headers : String,
  payload : String,
  size : Int32,
  limit : Int32,
  head_limit : Int32,
  idle : Int32,
  total : Int32,
  redirects : Int32,
  browser_cache : Bool,
  max_upload : Int32,
) -> Int32 = "host" "http_start"

///|
fn take(handle : Int32) -> Int32 = "host" "http_take"

///|
fn value(handle : Int32) -> String = "host" "http_value"

///|
fn expected(handle : Int32) -> Int32 = "host" "http_length"

///|
fn ack(handle : Int32) = "host" "http_ack"

///|
fn cancel(handle : Int32) = "host" "http_cancel"

///|
priv struct Transfer {
  handle : Int32
  offer : @http.Offer
  mut seq : UInt64
  mut received : Int64
  mut reported : Int64
}

///|
fn Transfer::drain(self : Transfer) -> Unit {
  let code = take(self.handle)
  guard code != 0 else { return }
  let update : @http.Update = match code {
    1 => {
      let raw = value(self.handle)
      self.seq += 1UL
      self.received += raw.length().to_int64()
      Data(
        self.seq,
        Chunk(
          Bytes::makei(raw.length(), i => raw.code_unit_at(i).to_int().to_byte()),
        ),
      )
    }
    2 => End(Ok(()))
    3 => {
      self.seq += 1UL
      Data(self.seq, OpaqueRedirect)
    }
    -1 => End(Err(Timeout(Idle)))
    -2 => End(Err(Timeout(Total)))
    -3 => End(Err(Limit))
    -4 => End(Err(Redirect))
    -8 => End(Err(Invalid))
    status if status >= 200 => {
      let pairs = []
      for field in value(self.handle).split("\n") {
        if field.split_once(":") is Some((name, v)) {
          pairs.push((name.to_owned(), v.to_owned()))
        }
      }
      self.seq += 1UL
      Data(self.seq, Head(status, pairs))
    }
    _ => End(Err(Network))
  }
  (self.offer)(update) |> ignore
}

///|
/// Pair with setup: connectHttp. Poll on the owner thread on each wake.
pub fn port(capacity~ : Int32 = 6) -> @http.Port {
  let active : Map[Int32, Transfer] = Map([])
  @http.Port::new(
    {
      capabilities: { upload_progress: false, controlled_redirects: false, },
      start: (id, call, offer) => {
        if call.event_stream &&
          call.headers
          .iter()
          .any(h => {
            h.0 == "Last-Event-ID" && h.1.iter().any(c => c.to_int() > 127)
          }) {
          return Err(Unsupported)
        }
        let body = call.payload()
        let headers = call.headers.map(h => h.0 + ":" + h.1).join("\n")
        let handle = start(
          call.verb.as_str(),
          call.url,
          headers,
          @web.pack_bytes_view_u16(body[:]),
          if call.upload is Some(_) {
            -body.length()
          } else {
            body.length()
          },
          if call.event_stream {
            -1
          } else {
            call.max_download
          },
          call.max_headers,
          call.idle_ms,
          call.total_ms.unwrap_or(0),
          if call.manual_redirects {
            -1
          } else {
            call.redirects
          },
          call.browser_cache,
          call.max_upload,
        )
        guard handle != 0 else { return Err(Closed) }
        active[id] = { handle, offer, seq: 0UL, received: 0L, reported: 0L, }
        Ok(())
      },
      ack: id => {
        if active.get(id) is Some(t) {
          if t.received != t.reported {
            t.reported = t.received
            let length = expected(t.handle)
            (t.offer)(
              Progress({
                uploaded: None,
                upload_total: None,
                downloaded: t.received,
                download_total: if length >= 0 {
                  Some(length.to_int64())
                } else {
                  None
                },
              }),
            )
            |> ignore
          }
          ack(t.handle)
        }
      },
      cancel: id => if active.remove_and_get(id) is Some(t) { cancel(t.handle) },
      close: () => (),
    },
    capacity~,
    drain=() => {
      for t in active.values() {
        t.drain()
      }
    },
  )
}
