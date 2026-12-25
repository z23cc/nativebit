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
      let line = d.line(sc, card)
      ui.button(
        sc,
        line,
        30902UL,
        () => {
          if player.state().error is Some(_) {
            "Retry"
          } else if player.state().ended {
            "Replay"
          } else if wish.get().paused {
            "Play"
          } else {
            "Pause"
          }
        },
        () => {
          if player.state().error is Some(_) {
            player.retry() |> ignore
            wish.set({ ..wish.get(), paused: false, })
          } else if player.state().ended {
            player.seek(0.0) |> ignore
            wish.set({ ..wish.get(), paused: false, })
          } else {
            wish.set({ ..wish.get(), paused: !wish.get().paused, })
          }
        },
        primary=true,
      )
      |> ignore
      ui.toggle_switch(sc, line, 30903UL, "Repeat", () => wish.get().repeat, () => {
        wish.set({ ..wish.get(), repeat: !wish.get().repeat, })
      })
      |> ignore
      ui.slider(
        sc,
        card,
        30904UL,
        "Seconds",
        () => player.state().time,
        t => player.seek(t) |> ignore,
        max=4.0,
        step=0.05,
        width_pt=180.0,
      )
      |> ignore
      ui.video_controls(
        sc,
        card,
        30905UL,
        player,
        () => wish.get(),
        w => wish.set(w),
        video=frame,
        buffered=() => player.state().time,
        on_fullscreen=() => (),
      )
      |> ignore
    },
  )
}
