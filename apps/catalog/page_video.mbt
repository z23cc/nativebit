///|
fn video_page(d : Demo, sc : @signal.Scope, page : @signal.NodeHandle) -> Unit {
  let ui = d.ui
  let paused = sc.signal(true)
  let repeat = sc.signal(false)
  d.section(
    sc,
    page,
    "First light",
    "A four-second silent clip. Scrub while paused to inspect a frame.",
    card => {
      let (_, player) = ui.video(
        sc,
        card,
        d.video,
        () => {
          @signal.VideoWish::new(
            "apps/catalog/sunrise.mp4",
            paused=paused.get(),
            repeat=repeat.get(),
          )
        },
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
          } else if paused.get() {
            "Play"
          } else {
            "Pause"
          }
        },
        () => {
          if player.state().error is Some(_) {
            player.retry() |> ignore
            paused.set(false)
          } else if player.state().ended {
            player.seek(0.0) |> ignore
            paused.set(false)
          } else {
            paused.set(!paused.get())
          }
        },
        primary=true,
      )
      |> ignore
      ui.toggle_switch(sc, line, 30903UL, "Repeat", () => repeat.get(), () => {
        repeat.set(!repeat.get())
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
    },
  )
}
