///|
fn color_page(
  demo : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = demo.ui
  let swatches = [
    "#e04d58", "#f68c3f", "#ebbd43", "#17a77c", "#2786da", "#7651cf", "#bd47ad80",
  ].map(s => @widgets.parse_color(s).unwrap())
  let color = sc.signal(swatches[4])
  let committed = sc.signal(color.peek())
  let picker = @widgets.ColorPicker::new(
    sc,
    () => color.get(),
    c => color.set(c),
    on_commit=c => committed.set(c),
  )
  demo.section(
    sc,
    page,
    "Color picker",
    "Drag to preview. Escape restores the starting color.",
    body => {
      ui.color_picker(sc, body, 30301UL, "Accent", picker, swatches=() =>
        swatches)
      |> ignore
      demo.note(sc, body, () => {
        "Saved  " + @widgets.format_color(committed.get())
      })
    },
  )
  demo.section(
    sc,
    page,
    "OKLCH",
    "Adjust lightness, chroma and hue. Out-of-gamut colors keep their coordinates.",
    body => {
      for
        i, pair in (
          [("Lightness", Lightness), ("Chroma", Chroma), ("Hue", Hue)] :
          Array[(String, @widgets.ColorChannel)]) {
        let key = 30310UL + i.to_uint64() * 2UL
        ui.color_field(
          sc,
          body,
          key,
          pair.0,
          picker,
          space=Oklch,
          channel=pair.1,
          width=136,
        )
        |> ignore
        ui.color_slider(
          sc,
          body,
          key + 1UL,
          pair.0,
          picker,
          pair.1,
          space=Oklch,
        )
        |> ignore
      }
    },
  )
  demo.section(
    sc,
    page,
    "RGB and opacity",
    "Red and green on the plane, blue on the vertical track.",
    body => {
      let row = ui.row(sc, body, gap=12)
      ui.color_area(
        sc,
        row,
        30320UL,
        "RGB",
        picker,
        space=Rgb,
        x=Red,
        y=Green,
        width=206,
        height=128,
      )
      |> ignore
      ui.color_slider(
        sc,
        row,
        30321UL,
        "Blue",
        picker,
        Blue,
        space=Rgb,
        vertical=true,
        length=128,
      )
      |> ignore
      ui.color_field(sc, body, 30322UL, "CSS", picker, format=Rgb, width=240)
      |> ignore
    },
  )
  demo.section(sc, page, "Popover", "The same color in a compact button.", body => {
    ui.color_button(sc, body, 30330UL, "Accent", picker, swatches=() => swatches)
    |> ignore
    let disabled = @widgets.ColorPicker::new(sc, () => color.get(), _ => (), enabled=() => {
      false
    })
    ui.color_button(sc, body, 30331UL, "Disabled", disabled) |> ignore
  })
  demo.section(
    sc,
    page,
    "Display P3 and HDR",
    "P3 red, green, blue, diffuse white and four times white.",
    body => {
      let display = @wide.request(ui.driver, sc, () => Hdr)
      let row = ui.row(sc, body, gap=6)
      for
        i, color in [
          @wide.LinearColor::p3(1, 0, 0),
          @wide.LinearColor::p3(0, 1, 0),
          @wide.LinearColor::p3(0, 0, 1),
          @wide.LinearColor::linear(1, 1, 1),
          @wide.LinearColor::linear(4, 4, 4),
        ] {
        let swatch = @signal.NodeHandle::box(
          sc,
          ui.driver.scene(),
          30340UL + i.to_uint64(),
          layout={
            ..@engine.LayoutStyle::default().with_w(Pt(40)).with_h(Pt(40)),
            border_width: 1,
          },
        )
        swatch.bind_paint(() => {
          Some({
            ..@engine.PaintStyle::default(),
            border_color: ui.palette.get().border,
          })
        })
        row.append(swatch) |> ignore
        @wide.fill(ui.driver, swatch, () => color)
      }
      demo.note(sc, body, () => {
        let d = display()
        let mode = match d.active {
          Hdr => "HDR"
          Wide => "Wide"
          Srgb => "sRGB"
        }
        mode +
        "   ·   Headroom " +
        d.headroom.map(x => x.to_string() + "×").unwrap_or("unknown")
      })
    },
  )
}
