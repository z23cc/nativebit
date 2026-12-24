///|
/// A curve from the right side of one box to the left side of another, with an arrow head.
fn connection(
  x0 : Double,
  y0 : Double,
  x1 : Double,
  y1 : Double,
  color : @nb.Color,
  dashed~ : Bool = false,
) -> Array[@engine.Stroke] {
  let tip = x1 - 8.0
  let bend = (tip - x0) * 0.5
  let line = @engine.Stroke::curve(
    x0,
    y0,
    x0 + bend,
    y0,
    tip - bend,
    y1,
    tip,
    y1,
    width=2.0,
    color~,
  )
  [
    if dashed {
      line.dashed(5.0, 4.0)
    } else {
      line
    },
    @engine.Stroke::line(tip, y1, x1, y1, width=9.0, color~).tapered(0.0),
  ]
}

///|
/// One wave across 300 pt with its middle at `y`.
fn wave(y : Double, width : Double, color : @nb.Color) -> @engine.Stroke {
  @engine.Stroke::curve(
    4.0,
    y,
    104.0,
    y - 40.0,
    196.0,
    y + 40.0,
    296.0,
    y,
    width~,
    color~,
  )
}

///|
fn strokes_section(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = d.ui
  let sized = (w : Float, h : Float) => {
    ..@engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h)),
    flex_shrink: 0.0,
  }
  d.section(
    sc,
    page,
    "Lines and curves",
    "Sharp at every scale. Move over a connection to pick it out.",
    body => {
      let over : @signal.Signal[Int32?] = sc.signal(None)
      let names = [
        "Source to Build", "Source to Test", "Build to Ship", "Test to Ship",
      ]
      // Two strokes for each connection: the line and its head.
      let layer = ui.strokes(
        sc,
        body,
        () => {
          let p = ui.palette.get()
          let ink = (i : Int32) => {
            if over.get() is Some(at) && at == i {
              p.accent
            } else {
              p.text_muted
            }
          }
          [
            ..connection(68.0, 70.0, 116.0, 20.0, ink(0)),
            ..connection(68.0, 70.0, 116.0, 120.0, ink(1), dashed=true),
            ..connection(184.0, 20.0, 232.0, 70.0, ink(2)),
            ..connection(184.0, 120.0, 232.0, 70.0, ink(3), dashed=true),
          ]
        },
        alt="Source goes to Build and Test, and both go to Ship",
        key=3081UL,
        layout={
          ..sized(300.0, 140.0),
          direction: Row,
          align_items: Center,
          gap: 48.0,
        },
      )
      let at = ui.driver.watch_pointer(layer.node())
      sc.effect(() => {
        let hit = match at() {
          Some((x, y)) => layer.hit(x.to_double(), y.to_double())
          None => None
        }
        over.set_if_changed(hit.map(i => i / 2)) |> ignore
      })
      let node = (parent : @signal.NodeHandle, name : String) => {
        let box = ui.surface(
          sc,
          parent,
          layout={
            ..sized(68.0, 40.0),
            align_items: Center,
            justify_content: Center,
          },
          paint=p => {
            ..@engine.PaintStyle::default(),
            bg: p.bg_hover,
            radius: @nb.Corners::all(8.0),
          },
        )
        ui.text(sc, box, () => name, size=13.0, color=p => p.text_primary)
        |> ignore
      }
      node(layer.node(), "Source")
      let middle = ui.surface(sc, layer.node(), layout={
        ..sized(68.0, 140.0),
        direction: Column,
        justify_content: SpaceBetween,
      })
      node(middle, "Build")
      node(middle, "Test")
      node(layer.node(), "Ship")
      d.note(sc, body, () => {
        match over.get() {
          Some(i) => names[i]
          None => "No connection under the pointer"
        }
      })
      ui.strokes(
        sc,
        body,
        () => {
          let p = ui.palette.get()
          [
            wave(24.0, 0.5, p.text_primary),
            wave(44.0, 6.0, p.accent).round_ends(),
            wave(64.0, 3.0, p.success).dashed(10.0, 6.0),
            wave(84.0, 4.0, p.warning).dashed(1.0, 5.0),
            wave(108.0, 12.0, p.accent).tapered(0.0),
          ]
        },
        alt="Curves of different widths, one with round ends and two dashed",
        layout=sized(300.0, 132.0),
      )
      |> ignore
    },
  )
}
