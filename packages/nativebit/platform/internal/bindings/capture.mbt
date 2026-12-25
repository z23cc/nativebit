///|
/// Resolve the domain on each read because the captured window may be destroyed.
pub fn node_reader(caps : UInt32, domain : () -> Int64) -> @engine.NodeReader {
  @engine.NodeReader::new(caps, (w, h, base, side) => {
    let target = create_target(domain(), w, h)
    guard target != 0L else { return None }
    defer destroy_target(target)
    guard submit_packet_ext(target, base, side) is Accepted else { return None }
    Some(read_all_rgba(target, w, h))
  })
}
