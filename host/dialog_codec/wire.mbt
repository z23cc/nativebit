///|
fn push_len_prefixed_utf8(out : Array[Byte], s : String) -> Unit {
  let b = @utf8.encode(s)
  write_u32_le(out, b.length().reinterpret_as_uint())
  for i = 0; i < b.length(); i = i + 1 {
    out.push(b[i])
  }
}

///|
/// Encode `FileDialogSpec` into little-endian `NBDG` v1 binary wire format for `nb_host_dialog_begin`.
pub fn encode_file_dialog_spec(spec : @host.FileDialogSpec) -> FixedArray[Byte] {
  let out : Array[Byte] = Array(capacity=64)
  write_u32_le(out, @host.dialog_spec_magic)
  write_u32_le(out, @host.dialog_spec_version)
  let flags : UInt32 = if spec.can_choose_directories { 1U } else { 0U }
  write_u32_le(out, flags)
  write_u32_le(out, spec.allowed_extensions.length().reinterpret_as_uint())
  push_len_prefixed_utf8(out, spec.title)
  push_len_prefixed_utf8(out, spec.prompt)
  push_len_prefixed_utf8(out, spec.default_name)
  push_len_prefixed_utf8(out, spec.default_dir)
  for ext in spec.allowed_extensions {
    push_len_prefixed_utf8(out, ext)
  }
  FixedArray::makei(out.length(), fn(i) { out[i] })
}

///|
fn write_u32_le(out : Array[Byte], v : UInt32) -> Unit {
  out.push((v & 0xFFU).to_byte())
  out.push(((v >> 8) & 0xFFU).to_byte())
  out.push(((v >> 16) & 0xFFU).to_byte())
  out.push(((v >> 24) & 0xFFU).to_byte())
}
