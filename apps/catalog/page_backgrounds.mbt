///|
/// A box with `fill` over it and its name below, in a row that wraps.
fn Demo::swatch(
  self : Demo,
  sc : @signal.Scope,
  row : @signal.NodeHandle,
  name : String,
  fill : (@widgets.Palette) -> @engine.BoxFill,
  key~ : UInt64 = 0UL,
) -> @signal.NodeHandle {
  let ui = self.ui
  let cell = ui.surface(sc, row, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(148.0)),
    direction: Column,
    gap: 6.0,
    flex_shrink: 0.0,
  })
  let box = ui.surface(
    sc,
    cell,
    key~,
    layout={
      ..@engine.LayoutStyle::default().with_h(Pt(84.0)),
      flex_shrink: 0.0,
    },
    paint=p => {
      ..@engine.PaintStyle::default(),
      bg: p.bg_hover,
      radius: @nb.Corners::all(10.0),
      fill: fill(p),
    },
  )
  self.note(sc, cell, () => name)
  box
}

///|
fn Demo::swatches(
  self : Demo,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
) -> @signal.NodeHandle {
  self.ui.surface(sc, parent, layout={
    ..@engine.LayoutStyle::default(),
    direction: Row,
    flex_wrap: true,
    flex_shrink: 0.0,
    gap: 14.0,
  })
}

///|
fn backgrounds_page(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = d.ui
  // The window draws fills, and moves them, once it has an extension.
  let motion = ui.driver.surface_ext()
  let blend = (c : @nb.Color, alpha : Int32) => {
    @nb.Color::rgba(c.r(), c.g(), c.b(), alpha)
  }
  let rainbow : Array[@nb.Stop] = [
    "#e04d58", "#f68c3f", "#ebbd43", "#17a77c", "#2786da", "#7651cf", "#bd47ad",
    "#e04d58",
  ].mapi((i, s) => {
    offset: i.to_double() / 7.0,
    color: @widgets.parse_color(s).unwrap(),
  })
  let ends = (from : @nb.Color, to : @nb.Color) => {
    (
      [{ offset: 0.0, color: from, }, { offset: 1.0, color: to, }] :
      Array[@nb.Stop])
  }
  d.section(
    sc,
    page,
    "Gradients",
    "Linear, radial and conic, with two to eight stops.",
    body => {
      let row = d.swatches(sc, body)
      d.swatch(
        sc,
        row,
        "Linear, 135°",
        p => @engine.BoxFill::gradient(Linear(135.0, ends(p.accent, p.success))),
        key=30401UL,
      )
      |> ignore
      d.swatch(sc, row, "Eight stops", _ => {
        @engine.BoxFill::gradient(Linear(90.0, rainbow))
      })
      |> ignore
      d.swatch(sc, row, "Hard edges", p => {
        @engine.BoxFill::gradient(
          Linear(90.0, [
            { offset: 0.5, color: p.info, },
            { offset: 0.5, color: p.warning, },
          ]),
        )
      })
      |> ignore
      d.swatch(sc, row, "Accent to clear", p => {
        @engine.BoxFill::gradient(
          Linear(180.0, ends(p.accent, blend(p.accent, 0))),
        )
      })
      |> ignore
      d.swatch(sc, row, "Radial", _ => {
        @engine.BoxFill::gradient(
          Radial(
            center_x=0.5,
            center_y=0.5,
            circle=false,
            ends(rainbow[2].color, rainbow[0].color),
          ),
        )
      })
      |> ignore
      d.swatch(sc, row, "Circle at a corner", p => {
        @engine.BoxFill::gradient(
          Radial(
            center_x=0.0,
            center_y=0.0,
            circle=true,
            ends(blend(p.accent, 200), blend(p.accent, 0)),
          ),
        )
      })
      |> ignore
      d.swatch(sc, row, "Conic", _ => {
        @engine.BoxFill::gradient(
          Conic(center_x=0.5, center_y=0.5, from=0.0, rainbow),
        )
      })
      |> ignore
    },
  )
  d.section(
    sc,
    page,
    "Slanted lines",
    "Line width, gap and color. The background shows between them.",
    body => {
      let row = d.swatches(sc, body)
      d.swatch(sc, row, "1 pt, gap 7", p => {
        @engine.BoxFill::stripes(1.0, 7.0, blend(p.text_muted, 130))
      })
      |> ignore
      d.swatch(sc, row, "4 pt, gap 4", p => {
        @engine.BoxFill::stripes(4.0, 4.0, blend(p.warning, 150))
      })
      |> ignore
      d.swatch(sc, row, "12 pt, gap 20", p => {
        @engine.BoxFill::stripes(12.0, 20.0, blend(p.accent, 90))
      })
      |> ignore
    },
  )
  d.section(
    sc,
    page,
    "Moving a fill",
    "One number shifts it, without layout. Loops rest when motion is reduced.",
    body => {
      let shift = sc.signal(0.25)
      let row = d.swatches(sc, body)
      let light = d.swatch(sc, row, "Follows the slider", p => {
        @engine.BoxFill::gradient(
          Linear(90.0, [
            { offset: -0.2, color: blend(p.accent, 0), },
            { offset: 0.0, color: p.accent, },
            { offset: 0.2, color: blend(p.accent, 0), },
          ]),
        )
      })
      motion.bind_fill_phase(light, () => shift.get())
      let turning = d.swatch(sc, row, "One turn in 4 s", _ => {
        @engine.BoxFill::gradient(
          Conic(center_x=0.5, center_y=0.5, from=0.0, rainbow),
        )
      })
      motion.loop_fill_phase(turning, from=0.0, to=1.0, period_ms=4000UL)
      |> ignore
      let marching = d.swatch(sc, row, "One line in 0.6 s", p => {
        @engine.BoxFill::stripes(8.0, 8.0, blend(p.accent, 110))
      })
      motion.loop_fill_phase(marching, from=0.0, to=1.0, period_ms=600UL)
      |> ignore
      ui.slider(
        sc,
        body,
        30411UL,
        "Shift",
        () => shift.get(),
        v => shift.set(v),
        step=0.01,
      )
      |> ignore
    },
  )
}
