///|
/// Snapshot mode has no system view. It draws the same image and data using
/// scene nodes, so it neither starts the browser nor needs a visible window.
pub fn Catalog::set_web_pages(
  self : Catalog,
  views : @signal.HostViews,
  port : (@signal.Scope) -> @signal.WebPort,
) -> Unit {
  self.web = Some((views, port))
}

///|
fn web_page(d : Demo, sc : @signal.Scope, page : @signal.NodeHandle) -> Unit {
  let ui = d.ui
  let evening = sc.signal(false)
  let scene = () => sceneries[if evening.get() { 4 } else { 0 }]
  let summary = () => {
    if evening.get() {
      "18:45   •   16 °C   •   Wind NW 8 kn"
    } else {
      "06:15   •   12 °C   •   Wind SE 4 kn"
    }
  }
  let image_width = sc.memo(() => {
    let (width, _) = ui.driver.watch_viewport()
    if width < breakpoint {
      316
    } else {
      696
    }
  })
  let layout : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default().with_w(Pct(100)).with_h(Pt(182)),
    align_self: Stretch,
  }
  d.section(
    sc,
    page,
    "Coastal observations",
    "An offline HTML report with a picture embedded in the document.",
    card => {
      if d.web is Some((views, port)) &&
        @signal.WebPage::new(sc, port(sc)) is Ok(doc) {
        views.host_view(
          sc,
          card,
          31001UL,
          doc.factory(),
          label="Weather report",
          layout=layout.with_h(Pt(272)),
          radius=12,
        )
        |> ignore
        sc.effect(() => {
          let picture = @base64.encode(scene().png(image_width.get(), 182))
          let colors = if ui.palette.get().bg_surface.g() < 128 {
            "#1c2230;color:#f3f6fc"
          } else {
            "#edf4fa;color:#152939"
          }
          let html =
            $|<style>body{margin:0;background:\{colors};font:14px system-ui}img{width:100%;height:182px;object-fit:cover}h2,p{margin:8px 16px 0}</style>
            $|<img alt="\{scene().name}" src="data:image/png;base64,\{picture}"><h2>\{scene().name}</h2><p>\{summary()}</p>
          doc.inline_html(html) |> ignore
        })
      } else {
        ui.image(
          sc,
          card,
          () => scene().source(image_width.get(), 182),
          alt="Coastal landscape",
          fit=Cover,
          radius=12,
          key=31001UL,
          layout=layout.with_w(Auto).with_max_w(Pct(100)),
        )
        |> ignore
        ui.text(sc, card, () => scene().name, size=22, color=p => p.text_primary)
        |> ignore
        d.note(sc, card, summary)
      }
      let line = d.line(sc, card)
      ui.button(
        sc,
        line,
        31002UL,
        () => if evening.get() { "Show morning" } else { "Show evening" },
        () => evening.update(x => !x),
        primary=true,
      )
      |> ignore
      ui.badge(sc, line, () => "Offline") |> ignore
    },
  )
}
