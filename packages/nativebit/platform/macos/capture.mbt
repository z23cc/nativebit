///|
/// Use the source window for its fonts, icons and surfaces. Omit the
/// window only for a scene using the app's default resource domain.
pub fn AppContext::node_reader(
  self : AppContext,
  window? : NativeWindow,
) -> @engine.NodeReader {
  @bindings.node_reader(self.caps(), () => {
    match window {
      Some(win) => win.resource_domain_handle()
      None => self.handle
    }
  })
}
