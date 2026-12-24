///|
/// Surfaces and icons for ordinary Signal apps in a page (`docs/images.md`). An
/// entry made with `new` lends none and links none of this.
priv struct SurfaceLoan {
  /// Whether the app's pictures owe the page a frame. The page's loop has no
  /// deadline of its own, so this also arms a timer for the next one they owe.
  owes : () -> Bool
  /// Takes the surfaces back as the session closes.
  end : () -> Unit
}

///|
/// `SignalWebEntry::new` for an app that shows canvases, images or icons.
/// `images` decodes image files: `@web_core.WebImagePort::new()` in a page that
/// calls `connectImages`. Without it `Ui::image` shows its placeholder.
pub fn[A] SignalWebEntry::with_surfaces(
  host : (A) -> @runtime_abi.RuntimeHost,
  images? : &@engine.ImagePort,
) -> SignalWebEntry[A] {
  let self = SignalWebEntry::new(host)
  let icons = @web.WebIconPort::new()
  self.on_session = web => {
    web.lend_surfaces(icons, images)
    web.flush = Some((web, vw, vh, scale) => {
      web.host.flush_ext(
        web.shaper,
        submit=bytes => {
          let res = match web.driver().staged_ext_packet() {
            Some({ sidecar: Some(sidecar), base, .. }) =>
              @web.submit_frame(base, sidecar)
            _ => @web.submit_frame(bytes, [])
          }
          if res is NeedIconRefresh {
            icons.refresh()
          }
          res
        },
        viewport_w=vw,
        viewport_h=vh,
        scale~,
        clear_color=web.clear_color,
      )
    })
  }
  self
}

///|
/// `SignalWebExtEntry::new` for an app that shows canvases or images besides
/// what its own extension draws. `images` is that of
/// `SignalWebEntry::with_surfaces`.
pub fn[A] SignalWebExtEntry::with_surfaces(
  host : (A) -> @runtime_abi.RuntimeHost,
  ext : (A) -> @signal.WorkbenchExt,
  images? : &@engine.ImagePort,
) -> SignalWebExtEntry[A] {
  let self = SignalWebExtEntry::new(host, ext)
  let on_session = self.entry.on_session
  self.entry.on_session = web => {
    web.lend_surfaces(self.icons, images)
    on_session(web)
  }
  self
}

///|
/// Arms the page's timer for the next picture that moves by itself. The timer
/// comes with the image port: without one the page has to keep asking, and this
/// answers `true` for as long as something moves.
fn polls_pictures(
  d : @signal.SceneDriver,
  images : &@engine.ImagePort?,
) -> Bool {
  let wait = d.picture_wait_ms(-1)
  guard wait >= 0 else { return false }
  guard images is Some(images) else { return true }
  images.wake_after(wait)
  false
}

///|
fn SignalWebDriver::lend_surfaces(
  self : SignalWebDriver,
  icons : @web.WebIconPort,
  images : &@engine.ImagePort?,
) -> Unit {
  let d = self.driver()
  self.loan = Some({
    owes: () => polls_pictures(d, images) || d.ext_needs_frame(),
    end: () => {
      ext_session_teardown(d)
      d.set_surface_host(None)
    },
  })
  d.set_surface_host(
    Some(
      @signal.SurfaceHost::new(
        @web.WebPixelPort::new(scale=@web.device_scale),
        caps=@web.web_host_caps,
        icons~,
        images?,
        reduced_motion=@web.prefers_reduced_motion,
        frame_cost_ms=@web.frame_cost_ms,
      ),
    ),
  )
}
