///|
fn host_capture(
  base : String,
  base_len : Int32,
  ext : String,
  ext_len : Int32,
) -> String = "host" "nb_capture"

///|
/// Exports nodes of the window (`NodeHandle::capture`). Pair with
/// `setup: connectNodeReader` from `node_reader.mjs`. Where a browser refused
/// something of the window, pass what is left:
/// `caps=driver.surface_ext().effective_caps()`.
pub fn node_reader(caps~ : UInt32 = web_host_caps) -> @engine.NodeReader {
  // `capture` refuses the empty answer of a failed draw.
  @engine.NodeReader::straight(caps, (_, _, base, ext) => {
    Some(
      unpack_u16(
        host_capture(
          pack_bytes_u16(base),
          base.length(),
          pack_bytes_u16(ext),
          ext.length(),
        ),
      ),
    )
  })
}
