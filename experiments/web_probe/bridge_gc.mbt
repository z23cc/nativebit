///|
// Same representation intrinsic used by core's UTF decoders. JS reads raw code units.
fn raw_utf16(units : FixedArray[UInt16]) -> String = "%string.unsafe_from_uint16_fixedarray"

///|
fn pack_as_utf16(packet : FixedArray[Byte]) -> String {
  let units = FixedArray::makei(packet.length() / 2, i => {
    let j = i * 2
    (packet[j].to_int() | (packet[j + 1].to_int() << 8)).to_uint16()
  })
  raw_utf16(units)
}

///|
#export_name("packet_string")
pub fn packet_string() -> String {
  pack_as_utf16(accepted_packet())
}

///|
#export_name("packet_len")
pub fn packet_len() -> Int32 {
  accepted_packet().length()
}

///|
#export_name("packet_u32")
pub fn packet_u32(word : Int32) -> Int32 {
  let packet = accepted_packet()
  if word < 0 || word >= packet.length() / 4 {
    return 0
  }
  packet_word(packet, word)
}

///|
fn packet_word(packet : FixedArray[Byte], word : Int32) -> Int32 {
  let i = word * 4
  packet[i].to_int() |
  (packet[i + 1].to_int() << 8) |
  (packet[i + 2].to_int() << 16) |
  (packet[i + 3].to_int() << 24)
}
