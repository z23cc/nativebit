///|
/// What a Signal window lends its canvases, images and icons
/// (`SceneDriver::set_surface_host`). It costs nothing until the app shows one.
fn signal_surface_host(
  ctx : @win.AppContext,
  win : @win.NativeWindow,
) -> @signal_core.SurfaceHost {
  let scale = () => {
    match read_metrics(win) {
      Some((_, _, s)) => s
      None => 1.0
    }
  }
  @signal_core.SurfaceHost::new(
    @win.WinSurfacePort::new(ctx, scale~),
    wide=@desktop_wide.port(() => ctx.surface_context(), win.window_id()),
    caps=ctx.caps(),
    caps_now=() => ctx.caps(),
    video_context=ctx.surface_context(),
    icons=@win.WinIconPort::for_window(ctx, win),
    images=@win.WinImagePort::new(ctx),
    fonts=ctx.fonts(),
    outlines=ctx.outlines(),
    effects=ctx.effect_port(),
    reduced_motion=@win.prefers_reduced_motion,
    reduced_transparency=@win.prefers_reduced_transparency,
  )
}
