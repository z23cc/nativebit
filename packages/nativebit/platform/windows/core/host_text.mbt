///|
/// DirectWrite scale-independent logical `pt` implementation of `@engine.TextLayoutPort`.
/// Reuses internal FFI scratch buffers across `shape_paragraph` calls to avoid per-shape allocations.
struct WinTextShaper {
  inner : @bindings.TextShaper
}

///|
pub fn WinTextShaper::new(app : AppContext) -> WinTextShaper {
  { inner: @bindings.TextShaper::new(() => app.handle), }
}

///|
/// Create a `WinTextShaper` bound to a window's isolated `NbResourceDomain` (e.g. Inspector panel).
/// Resolves the live window on every call and safely returns unavailable after `win.destroy()` or `app.destroy()`.
pub fn WinTextShaper::for_window(
  app : AppContext,
  win : NativeWindow,
) -> WinTextShaper {
  {
    inner: @bindings.TextShaper::new(() => {
      if app.handle == 0L {
        0L
      } else {
        win.resource_domain_handle()
      }
    }),
  }
}

///|
pub impl @engine.TextLayoutPort for WinTextShaper with fn font_epoch(self) {
  @engine.TextLayoutPort::font_epoch(self.inner)
}

///|
pub impl @engine.TextLayoutPort for WinTextShaper with fn shape_paragraph(
  self,
  text,
  font_size_pt,
  max_w_pt,
) {
  @engine.TextLayoutPort::shape_paragraph(
    self.inner,
    text,
    font_size_pt,
    max_w_pt,
  )
}

///|
pub impl @engine.TextLayoutPort for WinTextShaper with fn shape_styled(
  self,
  req,
) {
  @engine.TextLayoutPort::shape_styled(self.inner, req)
}

///|
pub impl @engine.TextLayoutPort for WinTextShaper with fn line_spans(self, q) {
  @engine.TextLayoutPort::line_spans(self.inner, q)
}

///|
pub impl @engine.TextLayoutPort for WinTextShaper with fn release_shape(
  self,
  shape_id,
) {
  @engine.TextLayoutPort::release_shape(self.inner, shape_id)
}

///|
pub impl @engine.TextLayoutPort for WinTextShaper with fn caret_x_for_utf16(
  self,
  shape_id,
  line_idx,
  abs_utf16,
) {
  @engine.TextLayoutPort::caret_x_for_utf16(
    self.inner,
    shape_id,
    line_idx,
    abs_utf16,
  )
}

///|
pub impl @engine.TextLayoutPort for WinTextShaper with fn utf16_for_x(
  self,
  shape_id,
  line_idx,
  x_pt,
) {
  @engine.TextLayoutPort::utf16_for_x(self.inner, shape_id, line_idx, x_pt)
}

///|
pub impl @engine.TextLayoutPort for WinTextShaper with fn glyph_utf16_for_x(
  self,
  shape_id,
  line_idx,
  x_pt,
) {
  @engine.TextLayoutPort::glyph_utf16_for_x(
    self.inner,
    shape_id,
    line_idx,
    x_pt,
  )
}

///|
/// Query logical-`pt` horizontal caret offset for paragraph-absolute `abs_utf16` on `line_idx`.
/// Returns `None` on stale `shape_id`, `font_epoch` mismatch, or out-of-range indices.
pub fn WinTextShaper::caret_x_for_utf16(
  self : WinTextShaper,
  shape_id : UInt32,
  line_idx : Int32,
  abs_utf16 : Int32,
) -> Float? {
  self.inner.caret_x_for_utf16(shape_id, line_idx, abs_utf16)
}

///|
/// Query paragraph-absolute UTF-16 offset nearest to horizontal `x_pt` on `line_idx`.
/// Returns `None` on stale `shape_id`, `font_epoch` mismatch, or out-of-range `line_idx`.
pub fn WinTextShaper::utf16_for_x(
  self : WinTextShaper,
  shape_id : UInt32,
  line_idx : Int32,
  x_pt : Float,
) -> Int32? {
  self.inner.utf16_for_x(shape_id, line_idx, x_pt)
}

///|
/// Query paragraph-absolute UTF-16 offset of the visual glyph/cluster directly under `x_pt`
/// on `line_idx` using DirectWrite cluster positions and advances (exact for LTR, RTL, and BiDi).
pub fn WinTextShaper::glyph_utf16_for_x(
  self : WinTextShaper,
  shape_id : UInt32,
  line_idx : Int32,
  x_pt : Float,
) -> Int32? {
  self.inner.glyph_utf16_for_x(shape_id, line_idx, x_pt)
}
