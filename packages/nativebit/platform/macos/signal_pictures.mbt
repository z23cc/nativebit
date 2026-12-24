///|
/// What a Signal window or snapshot lends its canvases, images and icons
/// (`@signal.SceneDriver::set_surface_host`). It costs nothing until the app shows one.
/// `window` is the window whose resource domain holds the icons, `scale` its pixels per point.
fn signal_surface_host(
  ctx : AppContext,
  scale : () -> Float,
  window? : NativeWindow,
  still~ : Bool = false,
) -> @signal.SurfaceHost {
  let icons = match window {
    Some(win) => MacosIconPort::for_window(ctx, win)
    None => MacosIconPort::new(ctx)
  }
  @signal.SurfaceHost::new(
    MacosSurfacePort::new(ctx, scale~),
    wide=@desktop_wide.port(
      () => ctx.handle,
      window.map(w => w.window_id()).unwrap_or(0U),
    ),
    caps=ctx.caps(),
    video_context=ctx.handle,
    snapshot=still,
    icons~,
    images=MacosImagePort::new(ctx),
    fonts=ctx.fonts(),
    outlines=ctx.outlines(),
    effects=ctx.effect_port(),
    reduced_motion=() => still || prefers_reduced_motion(),
    reduced_transparency=() => !still && prefers_reduced_transparency(),
  )
}

///|
fn window_scale(win : NativeWindow) -> Float {
  let (_, _, scale) = win.metrics()
  if scale > 0.0 {
    scale
  } else {
    1.0
  }
}
