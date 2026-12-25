///|
let protocol_versions : FixedArray[Int32] = [1, 1, 1, 1, 1, 1]

///|
pub fn protocol_version(index : Int32) -> Int32 {
  if index >= 0 && index < protocol_versions.length() {
    protocol_versions[index]
  } else {
    0
  }
}

///|
pub let web_host_caps : UInt32 = @engine.host_cap_all

///|
fn raw_utf16(units : FixedArray[UInt16]) -> String = "%string.unsafe_from_uint16_fixedarray"

///|
fn pack_u16(len : Int32, at : (Int32) -> Byte) -> String {
  raw_utf16(
    FixedArray::makei(len / 2 + len % 2, i => {
      let j = i * 2
      let lo = at(j).to_int()
      let hi = if j + 1 < len { at(j + 1).to_int() } else { 0 }
      (lo | (hi << 8)).to_uint16()
    }),
  )
}

///|
pub fn pack_bytes_u16(bytes : FixedArray[Byte]) -> String {
  pack_u16(bytes.length(), i => bytes[i])
}

///|
pub fn pack_bytes_view_u16(bytes : BytesView) -> String {
  pack_u16(bytes.length(), i => bytes[i])
}

///|
fn unpack_u16(packed : String) -> FixedArray[Byte] {
  let bytes = FixedArray::make(packed.length() * 2, b'\x00')
  for i in 0..<packed.length() {
    let unit = packed[i].to_int()
    bytes[2 * i] = unit.to_byte()
    bytes[2 * i + 1] = (unit >> 8).to_byte()
  }
  bytes
}

///|
fn packed_u32(s : String, byte_offset : Int32) -> UInt32 {
  let i = byte_offset / 2
  s.code_unit_at(i).to_uint() | (s.code_unit_at(i + 1).to_uint() << 16)
}

///|
fn packed_f32(s : String, byte_offset : Int32) -> Float {
  Float::reinterpret_from_uint(packed_u32(s, byte_offset))
}

///|
fn decode_shape_metrics(
  s : String,
  shape_id : UInt32,
  font_epoch : UInt32,
) -> @engine.ShapedParagraph {
  guard s.length() >= 6 else { abort("missing Web shape metrics header") }
  let count = packed_u32(s, 8).reinterpret_as_int()
  guard count >= 0 &&
    (s.length() - 6) % 24 == 0 &&
    count == (s.length() - 6) / 24 else {
    abort("invalid Web shape metrics length")
  }
  let lines : Array[@engine.ShapedLine] = Array::makei(count, i => {
    let off = 12 + i * 48
    {
      utf16_start: packed_u32(s, off).reinterpret_as_int(),
      utf16_len: packed_u32(s, off + 4).reinterpret_as_int(),
      width_pt: packed_f32(s, off + 8),
      ascent_pt: packed_f32(s, off + 12),
      descent_pt: packed_f32(s, off + 16),
      leading_pt: packed_f32(s, off + 20),
      baseline_y_pt: packed_f32(s, off + 24),
      ink_left_pt: packed_f32(s, off + 28),
      ink_top_pt: packed_f32(s, off + 32),
      ink_right_pt: packed_f32(s, off + 36),
      ink_bottom_pt: packed_f32(s, off + 40),
      gap_after_pt: 0,
      x_pt: 0.0,
      y_pt: 0.0,
      cut: @engine.LineCut::from_code(
        packed_u32(s, off + 44).reinterpret_as_int(),
      ),
    }
  })
  {
    shape_id,
    font_epoch,
    width_pt: packed_f32(s, 0),
    height_pt: packed_f32(s, 4),
    lines,
  }
}
