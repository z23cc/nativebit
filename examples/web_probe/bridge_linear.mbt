///|
#borrow(packet)
extern "wasm" fn packet_address(packet : FixedArray[Byte]) -> Int32 =
  #| (func (param i32) (result i32) (local.get 0))

///|
#export_name("packet_ptr_len")
pub fn packet_ptr_len() -> UInt64 {
  let packet = accepted_packet()
  (packet_address(packet).reinterpret_as_uint().to_uint64() << 32) |
  packet.length().to_uint64()
}
