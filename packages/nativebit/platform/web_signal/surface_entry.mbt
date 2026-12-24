///|
/// Surfaces and icons for ordinary Signal apps in a page (`docs/images.md`). An
/// entry made with `new` lends none and links none of this.
priv struct SurfaceLoan {
  /// Whether the app's pictures owe the page a frame. The page's loop has no
  /// deadline of its own, so this also arms a timer for the next one they owe.
  fonts : WebFonts?
  owes : () -> Bool
  /// Takes the surfaces back as the session closes.
  end : () -> Unit
}

///|
/// `SignalWebEntry::new` for an app that shows canvases, images or icons.
/// `images` decodes image files: `@web_core.WebImagePort::new()` in a page that
/// calls `connectImages`. Without it `Ui::image` shows its placeholder.
/// `effects` draws `Ui::effect`: `@web_core.WebEffectPort::new()` in a page that
/// calls `connectEffects`. Without it an effect shows its `paint`.
/// `outlines` is for text in SVG pictures: `@web_core.web_outlines` in a page that
/// calls `connectOutlines`. Without it that text is left out.
pub fn[A] SignalWebEntry::with_surfaces(
  host : (A) -> @runtime_abi.RuntimeHost,
  images? : &@engine.ImagePort,
  effects? : &@engine.EffectPort,
  outlines? : @signal.Outlines,
  wide? : @signal.WidePort,
  fonts? : (@web.WebTextShaper) -> WebFonts,
) -> SignalWebEntry[A] {
  let self = SignalWebEntry::new(host)
  let icons = @web.WebIconPort::new()
  self.on_session = web => {
    web.lend_surfaces(icons, images, effects, outlines, fonts, wide)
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
/// what its own extension draws. `images`, `effects` and `outlines`
/// are those of `SignalWebEntry::with_surfaces`.
pub fn[A] SignalWebExtEntry::with_surfaces(
  host : (A) -> @runtime_abi.RuntimeHost,
  ext : (A) -> @signal.WorkbenchExt,
  images? : &@engine.ImagePort,
  effects? : &@engine.EffectPort,
  outlines? : @signal.Outlines,
  wide? : @signal.WidePort,
  fonts? : (@web.WebTextShaper) -> WebFonts,
) -> SignalWebExtEntry[A] {
  let self = SignalWebExtEntry::new(host, ext)
  let on_session = self.entry.on_session
  self.entry.on_session = web => {
    web.lend_surfaces(self.icons, images, effects, outlines, fonts, wide)
    on_session(web)
  }
  self
}

///|
/// Whether pictures owe a frame now. Otherwise arms the page's timer for the
/// next one that moves by itself.
fn polls_pictures(
  d : @signal.SceneDriver,
  wake_after : (Int32) -> Unit,
) -> Bool {
  if d.ext_needs_frame() {
    return true
  }
  let wait = d.picture_wait_ms(-1)
  if wait >= 0 {
    wake_after(wait)
  }
  false
}

///|
fn SignalWebDriver::lend_surfaces(
  self : SignalWebDriver,
  icons : @web.WebIconPort,
  images : &@engine.ImagePort?,
  effects : &@engine.EffectPort?,
  outlines : @signal.Outlines?,
  make_fonts : ((@web.WebTextShaper) -> WebFonts)?,
  wide : @signal.WidePort?,
) -> Unit {
  let d = self.driver()
  let fonts = make_fonts.map(make => make(self.shaper))
  self.loan = Some({
    fonts,
    owes: () => polls_pictures(d, @web.wake_after),
    end: () => {
      ext_session_teardown(d)
      d.set_surface_host(None)
      if fonts is Some(f) {
        (f.clear)()
      }
    },
  })
  d.set_surface_host(
    Some(
      @signal.SurfaceHost::new(
        @web.WebPixelPort::new(scale=@web.device_scale),
        caps=@web.web_host_caps,
        wide?,
        icons~,
        fonts?=fonts.map(f => f.host),
        images?,
        effects?,
        outlines?,
        reduced_motion=@web.prefers_reduced_motion,
        reduced_transparency=@web.prefers_reduced_transparency,
        frame_cost_ms=@web.frame_cost_ms,
      ),
    ),
  )
}

///|
fn wide_probe(mode : Int32, index : Int32) -> Float = "host" "wide_probe"

///|
fn wide_upload(w : Int32, h : Int32, data : String) -> UInt64 = "host" "wide_upload"

///|
fn words(data : FixedArray[UInt16]) -> String = "%string.unsafe_from_uint16_fixedarray"

///|
/// Pass to with_surfaces when the page installs platform/web/wide.mjs.
pub fn wide_port() -> @signal.WidePort {
  {
    probe: m => FixedArray::makei(7, i => wide_probe(m, i)),
    upload: (w, h, data) => wide_upload(w, h, words(data)),
  }
}
