///|
#borrow(bytes)
extern "C" fn nb_host_image_open(
  app_handle : Int64,
  bytes : Bytes,
  len : Int32,
) -> Int32 = "nb_host_image_open"

///|
extern "C" fn nb_host_image_decode(
  app_handle : Int64,
  ticket : Int32,
  frame : Int32,
  max_side : Int32,
) = "nb_host_image_decode"

///|
#borrow(out_wh4)
extern "C" fn nb_host_image_poll(
  app_handle : Int64,
  ticket : Int32,
  out_wh4 : FixedArray[Int32],
) -> Int32 = "nb_host_image_poll"

///|
#borrow(out)
extern "C" fn nb_host_image_read(
  app_handle : Int64,
  ticket : Int32,
  out : FixedArray[Byte],
  len : Int32,
) -> Int32 = "nb_host_image_read"

///|
extern "C" fn nb_host_image_place(
  app_handle : Int64,
  ticket : Int32,
  surface_id : UInt32,
  surface_gen : UInt32,
) -> Int32 = "nb_host_image_place"

///|
extern "C" fn nb_host_image_close(app_handle : Int64, ticket : Int32) = "nb_host_image_close"

///|
extern "C" fn nb_host_image_open_count(app_handle : Int64) -> Int32 = "nb_host_image_open_count"

///|
/// Decodes PNG, JPEG, WebP and GIF files with WIC on the system thread pool. Tickets belong to
/// the `AppContext`, so every port of one context answers for them.
struct WinImagePort {
  app : AppContext
  wh_buf : FixedArray[Int32]
}

///|
pub fn WinImagePort::new(app : AppContext) -> WinImagePort {
  { app, wh_buf: FixedArray::make(4, 0), }
}

///|
/// Tickets open in the context, for leak checks.
pub fn WinImagePort::open_count(self : WinImagePort) -> Int32 {
  if self.app.handle == 0L {
    0
  } else {
    nb_host_image_open_count(self.app.handle)
  }
}

///|
pub impl @engine.ImagePort for WinImagePort with fn open(self, bytes, format) {
  guard self.app.handle != 0L else { return 0 }
  let ticket = nb_host_image_open(self.app.handle, bytes, bytes.length())
  if ticket > 0 {
    self.app.image_formats[ticket] = format
  }
  ticket
}

///|
pub impl @engine.ImagePort for WinImagePort with fn decode(
  self,
  ticket,
  frame~,
  max_side~,
) {
  if self.app.handle != 0L {
    nb_host_image_decode(self.app.handle, ticket, frame, max_side)
  }
}

///|
pub impl @engine.ImagePort for WinImagePort with fn poll(self, ticket) {
  guard self.app.handle != 0L else { return Failed(Unavailable) }
  match nb_host_image_poll(self.app.handle, ticket, self.wh_buf) {
    0 => Pending
    1 =>
      Ready(
        self.wh_buf[0],
        self.wh_buf[1],
        full=(self.wh_buf[2], self.wh_buf[3]),
      )
    3 => Failed(Unsupported(self.app.image_formats.get_or_default(ticket, Png)))
    4 => Failed(OutOfMemory)
    _ => Failed(Corrupt)
  }
}

///|
pub impl @engine.ImagePort for WinImagePort with fn pixels(self, ticket) {
  guard @engine.ImagePort::poll(self, ticket) is Ready(w, h, ..) &&
    @engine.PixelBuffer::new(w, h) is Some(out) else {
    return None
  }
  if nb_host_image_read(
      self.app.handle,
      ticket,
      out.pixels,
      out.pixels.length(),
    ) !=
    0 {
    Some(out)
  } else {
    None
  }
}

///|
pub impl @engine.ImagePort for WinImagePort with fn place(self, ticket, surface) {
  self.app.handle != 0L &&
  nb_host_image_place(self.app.handle, ticket, surface.id, surface.gen) != 0
}

///|
pub impl @engine.ImagePort for WinImagePort with fn close(self, ticket) {
  self.app.image_formats.remove(ticket)
  if self.app.handle != 0L {
    nb_host_image_close(self.app.handle, ticket)
  }
}

///|
extern "C" fn nb_win_image_kept(app : Int64, ticket : Int32) -> Int64 = "nb_win_image_kept"

///|
pub impl @engine.ImagePort for WinImagePort with fn kept_bytes(self, ticket) {
  nb_win_image_kept(self.app.handle, ticket)
}
