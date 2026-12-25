///|
/// Decodes PNG, JPEG, WebP and GIF files with ImageIO on a background queue. Tickets belong to
/// the `AppContext`, so every port of one context answers for them.
struct MacosImagePort {
  inner : @bindings.ImagePort
}

///|
pub fn MacosImagePort::new(app : AppContext) -> MacosImagePort {
  { inner: @bindings.ImagePort::new(() => app.handle, app.image_formats), }
}

///|
/// Tickets open in the context, for leak checks.
pub fn MacosImagePort::open_count(self : MacosImagePort) -> Int32 {
  self.inner.open_count()
}

///|
pub impl @engine.ImagePort for MacosImagePort with fn open(self, bytes, format) {
  @engine.ImagePort::open(self.inner, bytes, format)
}

///|
pub impl @engine.ImagePort for MacosImagePort with fn decode(
  self,
  ticket,
  frame~,
  max_side~,
) {
  @engine.ImagePort::decode(self.inner, ticket, frame~, max_side~)
}

///|
pub impl @engine.ImagePort for MacosImagePort with fn poll(self, ticket) {
  @engine.ImagePort::poll(self.inner, ticket)
}

///|
pub impl @engine.ImagePort for MacosImagePort with fn pixels(self, ticket) {
  @engine.ImagePort::pixels(self.inner, ticket)
}

///|
pub impl @engine.ImagePort for MacosImagePort with fn place(
  self,
  ticket,
  surface,
) {
  @engine.ImagePort::place(self.inner, ticket, surface)
}

///|
pub impl @engine.ImagePort for MacosImagePort with fn close(self, ticket) {
  @engine.ImagePort::close(self.inner, ticket)
}
