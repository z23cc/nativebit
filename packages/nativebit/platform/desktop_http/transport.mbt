///|
extern "C" fn create() -> Int64 = "nb_http_new"

///|
extern "C" fn arm(port : Int64, queue : Int64, ticket : Int32) = "nb_http_arm"

///|
#borrow(request, body)
extern "C" fn start(
  port : Int64,
  request : Bytes,
  size : Int32,
  body : Bytes,
  length : Int32,
  limit : Int32,
  headers : Int32,
  idle : Int32,
  total : Int32,
  redirects : Int32,
  upload : Int32,
) -> Int64 = "nb_http_start"

///|
#borrow(info)
extern "C" fn take(handle : Int64, info : FixedArray[Int64]) -> Int32 = "nb_http_take"

///|
#borrow(bytes)
extern "C" fn copy(handle : Int64, bytes : FixedArray[Byte]) = "nb_http_copy"

///|
extern "C" fn ack(handle : Int64) = "nb_http_ack"

///|
extern "C" fn cancel(handle : Int64) = "nb_http_cancel"

///|
extern "C" fn close(handle : Int64) = "nb_http_close"

///|
priv struct Transfer {
  handle : Int64
  offer : @http.Offer
  mut seq : UInt64
}

///|
fn Transfer::drain(self : Transfer, info : FixedArray[Int64]) -> Unit {
  let code = take(self.handle, info)
  guard code != 0 else { return }
  let update : @http.Update = match code {
    3 =>
      Progress({
        uploaded: Some(info[0]),
        upload_total: if info[0] > info[3] {
          None
        } else {
          Some(info[3])
        },
        downloaded: info[1],
        download_total: if info[2] >= 0L {
          Some(info[2])
        } else {
          None
        },
      })
    2 => End(Ok(()))
    -1 => End(Err(Timeout(Idle)))
    -2 => End(Err(Timeout(Total)))
    -3 => End(Err(Limit))
    -4 => End(Err(Redirect))
    -6 => End(Err(Tls))
    -7 => End(Err(Protocol))
    -8 => End(Err(Invalid))
    n if n == 1 || n >= 200 => {
      let buf = FixedArray::make(info[0].to_int(), b'\x00')
      copy(self.handle, buf)
      let bytes = Bytes::from_array(buf[:])
      self.seq += 1UL
      if n == 1 {
        Data(self.seq, Chunk(bytes))
      } else {
        let pairs = []
        for line in @utf8.decode_lossy(bytes).split("\n") {
          if line.split_once(":") is Some((name, value)) {
            pairs.push((name.to_owned(), value.to_owned()))
          }
        }
        Data(self.seq, Head(n, pairs))
      }
    }
    _ => End(Err(Network))
  }
  (self.offer)(update) |> ignore
}

///|
/// The window owns the port. Attach the service queue before sending.
/// When using a custom run loop, drain services before polling the port.
pub fn port(bus : @desktop.Desktop, capacity~ : Int32 = 6) -> @http.Port {
  let active : Map[Int32, Transfer] = Map([])
  let info = FixedArray::make(4, 0L)
  let mut watching = false
  let mut handle = 0L
  fn release() {
    if active.is_empty() && handle != 0L {
      arm(handle, 0L, 0)
    }
  }
  @http.Port::new(
    {
      capabilities: { upload_progress: true, controlled_redirects: true, },
      start: (id, call, offer) => {
        guard bus.handle != 0L else { return Err(Closed) }
        if handle == 0L {
          handle = create()
          guard handle != 0L else { return Err(Network) }
        }
        if !watching {
          let r = bus.watch(ticket => {
            if watching && active.is_empty() {
              watching = false
              return false
            }
            arm(handle, bus.handle, ticket)
            watching = true
            true
          })
          if r is Err(e) {
            return Err(if e is Busy { Busy } else { Closed })
          }
        }
        let body = call.payload()
        let fields = call.headers.map(h => h.0 + ":" + h.1).join("\n")
        let request = @utf8.encode(
          call.verb.as_str() + "\n" + call.url + "\n" + fields,
        )
        let slot = start(
          handle,
          request,
          request.length(),
          body,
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
          call.max_upload,
        )
        guard slot != 0L else {
          release()
          return Err(Network)
        }
        active[id] = { handle: slot, offer, seq: 0UL, }
        Ok(())
      },
      ack: id => {
        if active.get(id) is Some(t) {
          ack(t.handle)
          t.drain(info)
        }
      },
      cancel: id => {
        if active.remove_and_get(id) is Some(t) {
          cancel(t.handle)
          release()
        }
      },
      close: () => {
        if handle != 0L {
          close(handle)
          handle = 0L
        }
      },
    },
    capacity~,
    drain=() => {
      for t in active.values() {
        t.drain(info)
      }
    },
  )
}
