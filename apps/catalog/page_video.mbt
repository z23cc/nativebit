///|
fn video_page(d : Demo, sc : @signal.Scope, page : @signal.NodeHandle) -> Unit {
  let ui = d.ui
  let wish = sc.signal(@signal.MediaWish::new("apps/catalog/sunrise.mp4"))
  d.section(
    sc,
    page,
    "First light",
    "A four-second silent clip. Scrub while paused to inspect a frame.",
    card => {
      let (frame, player) = ui.video(
        sc,
        card,
        d.video,
        () => wish.get(),
        alt="Sunrise over three ridges",
        key=30901UL,
        poster=() => sceneries[0].source(320, 180),
        radius=12.0,
        layout={
          ..@engine.LayoutStyle::default().with_h(Pt(210.0)),
          align_self: Stretch,
        },
        fit=Cover,
      )
      ui.video_controls(
        sc,
        card,
        30905UL,
        player,
        () => wish.get(),
        w => wish.set(w),
        video=frame,
        motion=ui.driver.surface_ext(),
      )
      |> ignore
      ui.toggle_switch(sc, card, 30903UL, "Repeat", () => wish.get().repeat, () => {
        wish.set({ ..wish.get(), repeat: !wish.get().repeat, })
      })
      |> ignore
    },
  )
}
