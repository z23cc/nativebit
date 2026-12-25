///|
/// Decodes PNG, JPEG, WebP and GIF files with WIC on the system thread pool. Tickets belong to
/// the `AppContext`, so every port of one context answers for them.
struct WinImagePort {
  inner : @bindings.ImagePort
}

///|
pub fn WinImagePort::new(app : AppContext) -> WinImagePort {
  { inner: @bindings.ImagePort::new(() => app.handle, app.image_formats), }
}

///|
/// Tickets open in the context, for leak checks.
pub fn WinImagePort::open_count(self : WinImagePort) -> Int32 {
  self.inner.open_count()
}

///|
pub impl @engine.ImagePort for WinImagePort with fn open(self, bytes, format) {
  @engine.ImagePort::open(self.inner, bytes, format)
}

///|
pub impl @engine.ImagePort for WinImagePort with fn decode(
  self,
  ticket,
  frame~,
  max_side~,
) {
  @engine.ImagePort::decode(self.inner, ticket, frame~, max_side~)
}

///|
pub impl @engine.ImagePort for WinImagePort with fn poll(self, ticket) {
  @engine.ImagePort::poll(self.inner, ticket)
}

///|
pub impl @engine.ImagePort for WinImagePort with fn pixels(self, ticket) {
  @engine.ImagePort::pixels(self.inner, ticket)
}

///|
pub impl @engine.ImagePort for WinImagePort with fn place(self, ticket, surface) {
  @engine.ImagePort::place(self.inner, ticket, surface)
}

///|
pub impl @engine.ImagePort for WinImagePort with fn close(self, ticket) {
  @engine.ImagePort::close(self.inner, ticket)
}

///|
extern "C" fn nb_win_image_kept(app : Int64, ticket : Int32) -> Int64 = "nb_win_image_kept"

///|
pub impl @engine.ImagePort for WinImagePort with fn kept_bytes(self, ticket) {
  nb_win_image_kept(self.inner.app_handle(), ticket)
}
