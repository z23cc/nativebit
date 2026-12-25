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
struct ImagePort {
  handle : () -> Int64
  image_formats : Map[Int32, @engine.ImageFormat]
  wh_buf : FixedArray[Int32]
}

///|
pub fn ImagePort::new(
  handle : () -> Int64,
  image_formats : Map[Int32, @engine.ImageFormat],
) -> ImagePort {
  { handle, image_formats, wh_buf: FixedArray::make(4, 0), }
}

///|
/// Tickets open in the context, for leak checks.
pub fn ImagePort::open_count(self : ImagePort) -> Int32 {
  if (self.handle)() == 0L {
    0
  } else {
    nb_host_image_open_count((self.handle)())
  }
}

///|
pub impl @engine.ImagePort for ImagePort with fn open(self, bytes, format) {
  guard (self.handle)() != 0L else { return 0 }
  let ticket = nb_host_image_open((self.handle)(), bytes, bytes.length())
  if ticket > 0 {
    self.image_formats[ticket] = format
  }
  ticket
}

///|
pub impl @engine.ImagePort for ImagePort with fn decode(
  self,
  ticket,
  frame~,
  max_side~,
) {
  if (self.handle)() != 0L {
    nb_host_image_decode((self.handle)(), ticket, frame, max_side)
  }
}

///|
pub impl @engine.ImagePort for ImagePort with fn poll(self, ticket) {
  guard (self.handle)() != 0L else { return Failed(Unavailable) }
  match nb_host_image_poll((self.handle)(), ticket, self.wh_buf) {
    0 => Pending
    1 =>
      Ready(
        self.wh_buf[0],
        self.wh_buf[1],
        full=(self.wh_buf[2], self.wh_buf[3]),
      )
    3 => Failed(Unsupported(self.image_formats.get_or_default(ticket, Png)))
    4 => Failed(OutOfMemory)
    _ => Failed(Corrupt)
  }
}

///|
pub impl @engine.ImagePort for ImagePort with fn pixels(self, ticket) {
  guard @engine.ImagePort::poll(self, ticket) is Ready(w, h, ..) &&
    @engine.PixelBuffer::new(w, h) is Some(out) else {
    return None
  }
  if nb_host_image_read(
      (self.handle)(),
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
pub impl @engine.ImagePort for ImagePort with fn place(self, ticket, surface) {
  (self.handle)() != 0L &&
  nb_host_image_place((self.handle)(), ticket, surface.id, surface.gen) != 0
}

///|
pub impl @engine.ImagePort for ImagePort with fn close(self, ticket) {
  self.image_formats.remove(ticket)
  if (self.handle)() != 0L {
    nb_host_image_close((self.handle)(), ticket)
  }
}

///|
pub fn ImagePort::app_handle(self : ImagePort) -> Int64 {
  (self.handle)()
}
