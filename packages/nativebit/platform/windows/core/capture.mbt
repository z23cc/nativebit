///|
/// Use the source window for its fonts, icons and surfaces. Omit the
/// window only for a scene using the app's default resource domain.
pub fn AppContext::node_reader(
  self : AppContext,
  window? : NativeWindow,
) -> @engine.NodeReader {
  @engine.NodeReader::new(self.caps(), (w, h, base, side) => {
    let target = try {
      match window {
        Some(win) => OffscreenTarget::new_for_window(win, w, h)
        None => OffscreenTarget::new(self, w, h)
      }
    } catch {
      _ => return None
    }
    defer target.destroy()
    guard target.submit_packet_ext(base, side) is Accepted else { return None }
    Some(target.read_all_rgba())
  })
}
