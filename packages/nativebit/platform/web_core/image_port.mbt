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
fn host_image_pixels(ticket : Int32) -> String = "host" "image_pixels"

///|
fn host_image_close(ticket : Int32) -> Unit = "host" "image_close"

///|
/// Decodes with the browser's codecs, in the page's `image_decoder.mjs`: an app
/// that links this port needs `connectImages` in its `setup` (`docs/images.md`).
/// A picture goes straight onto a `WebPixelPort` surface; `pixels` copies it out
/// of the page, for one inside of an SVG.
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
    Avif => "image/avif"
    Jxl => "image/jxl"
    Gif => "image/gif"
    // `@graphics.install_svg` draws them.
    Svg => return 0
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
    3 => Failed(Unsupported(self.formats.get_or_default(ticket, Gif)))
    _ => Failed(Corrupt)
  }
}

///|
pub impl @engine.ImagePort for WebImagePort with fn pixels(_, ticket) {
  let packed = host_image_pixels(ticket)
  let pixels = FixedArray::make(packed.length() * 2, b'\x00')
  for i in 0..<packed.length() {
    let unit = packed[i].to_int()
    pixels[2 * i] = unit.to_byte()
    pixels[2 * i + 1] = (unit >> 8).to_byte()
  }
  let w = host_image_w(ticket)
  @engine.PixelBuffer::from_pixels(w, host_image_h(ticket), w * 4, pixels)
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
