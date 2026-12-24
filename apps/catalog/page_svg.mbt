///|
let badge_svg : Bytes = @utf8.encode(
  (
    #|<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 240 150">
    #|  <style>
    #|    .card { fill: url(#sky); filter: url(#shadow) }
    #|    text { font-family: system-ui, sans-serif; fill: white }
    #|  </style>
    #|  <linearGradient id="sky" gradientTransform="rotate(60)">
    #|    <stop stop-color="#5b8def"/><stop offset="1" stop-color="#8e4ec6"/>
    #|  </linearGradient>
    #|  <filter id="shadow" x="-20%" y="-20%" width="140%" height="150%">
    #|    <feDropShadow dy="4" stdDeviation="5" flood-opacity=".4"/>
    #|  </filter>
    #|  <clipPath id="round"><rect x="16" y="12" width="208" height="118" rx="18"/></clipPath>
    #|  <rect class="card" x="16" y="12" width="208" height="118" rx="18"/>
    #|  <g clip-path="url(#round)" fill="#fff" fill-opacity=".16">
    #|    <circle cx="196" cy="34" r="46"/><circle cx="214" cy="112" r="34"/>
    #|  </g>
    #|  <path d="M34 98l22-26 18 16 26-36 22 24" fill="none" stroke="#fff" stroke-width="5"
    #|        stroke-linecap="round" stroke-linejoin="round"/>
    #|  <text x="34" y="42" font-size="17" font-weight="700">Scalable</text>
    #|  <text x="34" y="118" font-size="9" letter-spacing=".4">Vectors, text and filters</text>
    #|</svg>
  ),
)

///|
let endless_svg : Bytes = @utf8.encode(
  "<svg viewBox='0 0 9 9'><path id='a0' d='M0 0h9v9z'/>" +
  Array::makei(12, i => {
    "<g id='a\{i + 1}'>" + "<use href='#a\{i}'/>".repeat(10) + "</g>"
  }).join("") +
  "</svg>",
)

///|
fn svg_page(d : Demo, sc : @signal.Scope, page : @signal.NodeHandle) -> Unit {
  let ui = d.ui
  @graphics.install_svg(ui.driver) |> ignore
  let picture = (
    s : @signal.Scope,
    to : @signal.NodeHandle,
    w : () -> Float,
    source : @signal.ImageSource,
    alt : String,
  ) => {
    let frame = ui.surface(s, to, layout={
      ..@engine.LayoutStyle::default(),
      flex_shrink: 0.0,
    })
    frame.bind_layout(() => {
      @engine.LayoutStyle::default().with_w(Pt(w())).with_h(Pt(w() * 0.625))
    })
    ui.image(
      s,
      frame,
      () => source,
      alt~,
      layout=@engine.LayoutStyle::default()
        .with_w(Pct(100.0))
        .with_h(Pct(100.0)),
    )
    |> ignore
  }
  let badge = @signal.ImageSource::Data("catalog/badge.svg", badge_svg)
  d.section(
    sc,
    page,
    "SVG as an image",
    "Drawn again for every size, so it stays sharp.",
    body => {
      let width = sc.signal(320.0F)
      let row = d.line(sc, body)
      for i, w in [80.0F, 160.0F, 320.0F, 560.0F] {
        ui.button(sc, row, 307001UL + i.to_uint64(), () => "\{w.to_int()} pt", () => {
          width.set(w)
        })
        |> ignore
      }
      picture(sc, body, () => width.get(), badge, "A card that says Scalable")
    },
  )
  d.section(
    sc,
    page,
    "Zoom",
    "The last picture stays until the sharp one is ready.",
    body => {
      let view = @widgets.ZoomPan::new(sc)
      ui.zoom_controls(sc, body, 307100UL, view) |> ignore
      ui.zoom_pan(
        sc,
        body,
        307101UL,
        () => "The card",
        view,
        (s, plan) => {
          picture(s, plan, () => 480.0, badge, "A card that says Scalable")
        },
        size=() => (480.0, 300.0),
        layout={
          ..@engine.LayoutStyle::default().with_h(Pt(240.0)),
          flex_shrink: 0.0,
        },
      )
      |> ignore
    },
  )
  d.section(
    sc,
    page,
    "A file that asks for too much",
    "Its references unfold into a billion shapes. It ends as TooComplex.",
    body => {
      picture(
        sc,
        body,
        () => 240.0,
        Data("catalog/endless.svg", endless_svg),
        "Too much to draw",
      )
    },
  )
}
