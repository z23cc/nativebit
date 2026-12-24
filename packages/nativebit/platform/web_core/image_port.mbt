///|
fn host_image_open(file : String, len : Int32, mime : String) -> Int32 = "host" "image_open"

///|
fn host_image_decode(ticket : Int32, frame : Int32, max_side : Int32) -> Unit = "host" "image_decode"

///|
fn host_image_state(ticket : Int32) -> Int32 = "host" "image_state"

///|
fn host_image_w(ticket : Int32) -> Int32 = "host" "image_w"

///|
fn host_image_h(ticket : Int32) -> Int32 = "host" "image_h"

///|
fn host_image_full_w(ticket : Int32) -> Int32 = "host" "image_full_w"

///|
fn host_image_full_h(ticket : Int32) -> Int32 = "host" "image_full_h"

///|
fn host_image_place(ticket : Int32, id : UInt32, gen : UInt32) -> Int32 = "host" "image_place"

///|
fn host_image_close(ticket : Int32) -> Unit = "host" "image_close"

///|
/// Decodes with the browser's codecs, in the page's `image_decoder.mjs`: an app
/// that links this port needs `connectImages` in its `setup` (`docs/images.md`).
/// A picture goes straight onto a `WebPixelPort` surface; `pixels` has none.
struct WebImagePort {
  formats : Map[Int32, @engine.ImageFormat]
}

///|
pub fn WebImagePort::new() -> WebImagePort {
  { formats: Map([]), }
}

///|
pub impl @engine.ImagePort for WebImagePort with fn open(self, bytes, format) {
  let mime = match format {
    Png => "image/png"
    Jpeg => "image/jpeg"
    Webp => "image/webp"
    Gif => "image/gif"
    Svg => "image/svg+xml"
  }
  let ticket = host_image_open(
    pack_bytes_view_u16(bytes[:]),
    bytes.length(),
    mime,
  )
  self.formats[ticket] = format
  ticket
}

///|
/// The browser draws them.
pub impl @engine.ImagePort for WebImagePort with fn draws_svg(_) {
  true
}

///|
pub impl @engine.ImagePort for WebImagePort with fn decode(
  _,
  ticket,
  frame~,
  max_side~,
) {
  host_image_decode(ticket, frame, max_side)
}

///|
pub impl @engine.ImagePort for WebImagePort with fn poll(self, ticket) {
  match host_image_state(ticket) {
    0 => Pending
    1 =>
      Ready(
        host_image_w(ticket),
        host_image_h(ticket),
        full=(host_image_full_w(ticket), host_image_full_h(ticket)),
      )
    4 => Failed(TooComplex("more elements than a browser should draw"))
    3 => Failed(Unsupported(self.formats.get_or_default(ticket, Gif)))
    _ => Failed(Corrupt)
  }
}

///|
pub impl @engine.ImagePort for WebImagePort with fn pixels(_, _) {
  None
}

///|
pub impl @engine.ImagePort for WebImagePort with fn place(_, ticket, surface) {
  host_image_place(ticket, surface.id, surface.gen) != 0
}

///|
pub impl @engine.ImagePort for WebImagePort with fn close(self, ticket) {
  self.formats.remove(ticket)
  host_image_close(ticket)
}

///|
pub impl @engine.ImagePort for WebImagePort with fn wake_after(_, ms) {
  wake_after(ms)
}
