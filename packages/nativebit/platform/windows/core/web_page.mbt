///|
extern "C" fn nb_web_attach(
  win : Int64,
  instance : UInt64,
  packed : UInt64,
  options : Int32,
) -> Int64 = "nb_web_attach"

///|
extern "C" fn nb_web_close(handle : Int64) = "nb_web_close"

///|
#borrow(meta, text)
extern "C" fn nb_web_next(
  handle : Int64,
  meta : FixedArray[Int32],
  text : FixedArray[Byte],
) -> Int32 = "nb_web_next"

///|
#borrow(text)
extern "C" fn nb_web_command(
  handle : Int64,
  op : Int32,
  generation : Int32,
  serial : Int32,
  text : String,
  length : Int32,
) -> Int32 = "nb_web_command"

///|
priv struct WebHandle {
  mut handle : Int64
  meta : FixedArray[Int32]
  buf : FixedArray[Byte]
}

///|
fn WebHandle::send(
  self : WebHandle,
  op : Int32,
  n~ : Int32 = 0,
  serial~ : Int32 = 0,
  text~ : String = "",
) -> Bool {
  self.handle != 0L &&
  nb_web_command(self.handle, op, n, serial, text, text.length()) != 0
}

///|
fn web_error(code : Int32) -> @signal.WebError {
  match code {
    1 => Denied
    2 => Popup
    3 => Download
    4 => External
    6 => Cancelled
    7 => NoContent
    8 => TimedOut
    _ => LoadFailed
  }
}

///|
fn web_size(low : Int32, high : Int32) -> Int64 {
  (high.to_int64() << 32) | low.reinterpret_as_uint().to_int64()
}

///|
fn WebHandle::drain(
  self : WebHandle,
  page : @signal.WebPage,
  views : @signal.HostViews,
  id : @signal.HostViewId,
) -> Unit {
  while self.handle != 0L {
    let m = self.meta
    let k = nb_web_next(self.handle, m, self.buf)
    if k == 0 {
      break
    }
    if k == 1 {
      views.report(id, Failed(Unavailable("ProcessEnded"))) |> ignore
      page.terminate()
      break
    }
    let read = fn(start : Int32, len : Int32) {
      @utf8.decode_lossy(Bytes::from_array(self.buf[start:start + len]))
    }
    let n = m[0]
    let serial = m[1]
    let text = read(0, m[3])
    match k {
      2 | 3 | 4 | 5 => {
        let kind : @signal.WebNavigation = match k {
          2 => Link
          3 => History
          4 => Reload
          _ => Redirect
        }
        let reason = match page.decide(kind, text) {
          Ok(url) if url == text => 0
          Err(External) => 4
          _ => 1
        }
        // The delegate rejects a stale reply, including a nested close.
        self.send(8, n=reason, serial~) |> ignore
      }
      13 => {
        let kind : @signal.WebNavigation = if serial == 5 {
          Redirect
        } else {
          Link
        }
        self.send(11, n~, serial=page.permits(kind, text).to_int()) |> ignore
      }
      14 => {
        let total = web_size(m[1], m[2])
        page.offer(
          n,
          text,
          read(m[3], m[4]),
          if total < 0L {
            None
          } else {
            Some(total)
          },
        )
      }
      15 =>
        page.advance(
          n,
          match m[5] {
            -1 => Running(web_size(m[1], m[2]))
            0 => Done
            code => Failed(web_error(code))
          },
        )
      9 =>
        page.publish(
          n,
          text,
          read(m[3], m[4]),
          if (m[2] & 1) != 0 {
            Some(read(m[3] + m[4], m[5]))
          } else {
            None
          },
          if serial == 0 {
            None
          } else {
            Some(web_error(serial))
          },
          (m[2] & 2) != 0,
          (m[2] & 4) != 0,
        )
      11 => {
        let next : @signal.HostReadiness = match n {
          0 => Creating
          1 => Ready(true)
          _ =>
            Failed(
              Unavailable(
                match n {
                  2 => "LoaderMissing"
                  3 => "RuntimeMissing"
                  5 => "ProfileFailed"
                  _ => "ApiUnavailable"
                },
              ),
            )
        }
        views.report(id, next) |> ignore
        if next is Failed(_) {
          page.close()
          break
        }
      }
      12 => views.leave(id, if n < 0 { Backward } else { Forward }) |> ignore
      _ => ()
    }
  }
}

///|
/// Allocate one adapter per WebPage. The window keeps only mounted callbacks.
pub fn NativeWindow::web_port(
  self : NativeWindow,
  sc : @signal.Scope,
) -> @signal.WebPort {
  let native : WebHandle = {
    handle: 0L,
    meta: FixedArray::make(6, 0),
    buf: FixedArray::make(196608, b'\x00'),
  }
  let instance = Ref(0UL)
  {
    origin: "",
    capabilities: {
      ..@signal.WebCapabilities::desktop(),
      document_messages: false,
    },
    factory: {
      ..self.view_factory(sc, ""),
      create: id => {
        guard self.views is Some(v) &&
          v.session == id.session &&
          id.window == self.id.to_uint64() else {
          return Failed(Unsupported)
        }
        v.ids[id.instance] = id
        sc.on_cleanup(() => {
          v.ids.remove(id.instance)
          if self.handle != 0L && self.views is Some(_) {
            nb_views_action(self.handle, id.instance, 1)
          }
        })
        Creating
      },
    },
    mount: (id, page) => {
      guard self.views is Some(v) && self.handle != 0L && native.handle == 0L else {
        return false
      }
      native.handle = nb_web_attach(
        self.handle,
        id.instance,
        id.ax_id(),
        page.switches(),
      )
      if native.handle == 0L {
        return false
      }
      instance.val = id.instance
      v.pages[id.instance] = closing => {
        if closing {
          page.close()
        } else {
          native.drain(page, v.views, id)
        }
      }
      true
    },
    command: cmd => {
      let ok = match cmd {
        Load(text) => native.send(1, text~)
        Fragment(text) => native.send(10, text~)
        Inline(text) => native.send(2, text~)
        Refused(reason, text) =>
          native.send(9, text~, n=if reason is External { 4 } else { 1 })
        Send(_, _) => false
        Back => native.send(4)
        Forward => native.send(5)
        Reload => native.send(6)
        Stop => native.send(7)
        Save(n, text, over) => native.send(12, n~, text~, serial=over.to_int())
        Drop(n) => native.send(13, n~)
      }
      ok
    },
    close: () => {
      if self.views is Some(v) {
        v.pages.remove(instance.val)
      }
      let h = native.handle
      native.handle = 0L
      if h != 0L {
        nb_web_close(h)
      }
    },
  }
}
