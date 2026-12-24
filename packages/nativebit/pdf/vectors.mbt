///|
/// Printer display list. Path strings use the same m, l, c, h and re operators as the PDF.
/// Glyph ID is insertion order. Freeze the dictionary at finish, even if the builder grows.
pub fn PreparedPdf::vectors(self : PreparedPdf) -> Bytes? {
  let b = @buffer.Buffer()
  fn path(data : String) {
    let bytes = @utf8.encode(data)
    b.write_int_le(bytes.length())
    b.write_bytesview(bytes[:])
  }
  b.write_int_le(self.glyphs.length())
  for g in self.glyphs {
    path(g.1)
    b.write_float_le(Float::from_double(g.3))
  }
  for page in self.pages {
    b.write_float_le(page.w)
    b.write_float_le(page.h)
    for m in page.marks {
      match m {
        Shape(data, c, even) => {
          b.write_byte(if even { b'2' } else { b'1' })
          b.write_uint_le(c.to_uint())
          path(data)
        }
        Pen(data, c, s, k) => {
          b.write_byte(b'7')
          b.write_uint_le(c.to_uint())
          path(data)
          for n in [s.width * k, s.dash * k, s.gap * k, s.phase * k] {
            b.write_float_le(Float::from_double(n))
          }
          b.write_byte(if s.round { b'1' } else { b'0' })
        }
        Clip(data) => {
          b.write_byte(b'3')
          path(if data.contains("!") { "" } else { data })
        }
        Pop => b.write_byte(b'4')
        Image(r, image) => {
          b.write_byte(b'5')
          for n in [r.x, r.y, r.w, r.h] {
            b.write_float_le(n)
          }
          b.write_int_le(image.width_px)
          b.write_int_le(image.height_px)
          let row = image.width_px * 4
          b.write_int_le(row)
          guard image.height_px <= (67108864 - b.length()) / row else {
            return None
          }
          for y in 0..<image.height_px {
            for x in 0..<row {
              b.write_byte(image.pixels[y * image.stride + x])
            }
          }
        }
        Line(ids, x, y, _, c) => {
          b.write_byte(b'6')
          b.write_uint_le(c.to_uint())
          b.write_float_le(Float::from_double(x))
          b.write_float_le(Float::from_double(y))
          b.write_int_le(ids.length())
          for id in ids {
            b.write_int_le(id)
          }
        }
        Link(_, _) => ()
      }
      guard b.length() <= 67108864 else { return None }
    }
    b.write_byte(b'0')
  }
  Some(b.to_bytes())
}
