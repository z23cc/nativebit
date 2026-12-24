///|
fn fonts_page(d : Demo, sc : @signal.Scope, page : @signal.NodeHandle) -> Unit {
  let ui = d.ui
  let family = sc.signal(@engine.FontFamily::Ui)
  let compare = sc.signal(false)
  let sample = () => {
    if compare.get() {
      @engine.FontFamily::Ui
    } else {
      family.get()
    }
  }
  let state = sc.signal("Loading → Ui")
  ui.driver.register_font(@fonts.lilex(), done=result => {
    if !sc.is_disposed() {
      match result {
        Ok(f) => {
          family.set(f)
          state.set("Lilex · 2 faces ready")
        }
        Err(_) => state.set("Unavailable → Ui")
      }
    }
  })
  d.section(
    sc,
    page,
    "Parcel labels",
    "First available family, then system fallback.",
    body => {
      let fixed = sc.signal(true)
      let order = sc.signal(@engine.FontFamily::Ui)
      let names = ["Menlo", "Consolas", "DejaVu Sans Mono"]
      ui.driver.register_font([@engine.FontFace::families(names).unwrap()], done=r => {
        if !sc.is_disposed() && r is Ok(f) {
          order.set(f)
        }
      })
      ui.checkbox(
        sc,
        body,
        31410UL,
        "Align tracking numbers",
        () => fixed.get(),
        () => fixed.set(!fixed.peek()),
      )
      |> ignore
      for (code, city) in [("WH 1171", "京都"), ("MW 8049", "Paris")] {
        ui.rich_text(
          sc,
          body,
          () => {
            [
              @widgets.RichRun::new(
                code,
                family=if fixed.get() { order.get() } else { Ui },
              ),
              @widgets.RichRun::new("   " + city),
            ]
          },
          size=21,
          color=p => p.text_primary,
        )
        |> ignore
      }
    },
  )
  d.section(
    sc,
    page,
    "Dispatch notes",
    "Select across columns or resize the window.",
    body => {
      ui.text_columns(
        sc,
        body,
        31411UL,
        "The last train from Kyoto arrives at dusk. Scan each parcel before it leaves the platform and set aside any torn labels. The Paris shipment is due at noon tomorrow. Keep it in the blue crates by the west door until the courier signs for it.",
        columns=2,
        gap=22,
        size=15,
        color=p => p.text_primary,
      )
      |> ignore
    },
  )
  d.section(sc, page, "Roboto Flex", "Width, grade and ligatures", body => {
    let face = @fonts.roboto_flex()
    for
      (label, variant) in [
        ("Default", face),
        ("wdth 25", face.with_settings(axes=[("wdth", 25)]).unwrap()),
        (
          "wdth 151 · GRAD 150 · liga off",
          face
          .with_settings(axes=[("wdth", 151), ("GRAD", 150)], features=[
            ("liga", 0U),
          ])
          .unwrap(),
        ),
      ] {
      let font = sc.signal(@engine.FontFamily::Ui)
      ui.driver.register_font([variant], done=r => {
        if !sc.is_disposed() && r is Ok(f) {
          font.set(f)
        }
      })
      d.note(sc, body, () => label)
      ui.rich_text(
        sc,
        body,
        () => [@widgets.RichRun::new("Flex fi 12", family=font.get())],
        size=24,
        color=p => p.text_primary,
      )
      |> ignore
    }
  })
  d.section(
    sc,
    page,
    "Lilex",
    "A monospaced family bundled with the catalog.",
    body => {
      d.note(sc, body, () => state.get())
      ui.checkbox(
        sc,
        body,
        31403UL,
        "Compare with the interface font",
        () => compare.get(),
        () => compare.set(!compare.peek()),
      )
      |> ignore
      for i, weight in ([Regular, Bold] : Array[@engine.FontWeight]) {
        d.note(sc, body, () => {
          if i == 0 {
            "Regular · 400"
          } else {
            "Bold · 700"
          }
        })
        ui.rich_text(
          sc,
          body,
          () => {
            [
              @widgets.RichRun::new(
                "Aa Bb 0123 {} =>",
                family=sample(),
                weight~,
              ),
            ]
          },
          size=24,
          color=p => p.text_primary,
          key=31401UL + i.to_uint64(),
        )
        |> ignore
      }
    },
  )
  d.section(
    sc,
    page,
    "Mixed scripts",
    "Latin on demand · system fallback for Han and emoji",
    body => {
      let slices = @signal.FontSlices::new(ui.driver, sc)
      slices.add('A', 'z', done => done(Some(@fonts.lilex()[0].bytes)))
      |> ignore
      let line = "Hello, 世界 🌏"
      ui.styled_text(
        sc,
        body,
        () => line,
        runs=() => if compare.get() { [] } else { slices.runs(line) },
        size=23,
        color=p => p.text_primary,
      )
      |> ignore
    },
  )
  d.section(
    sc,
    page,
    "Failed → Ui",
    "A damaged file leaves the interface font in place.",
    body => {
      let fallback = sc.signal(@engine.FontFamily::Ui)
      ui.driver.register_font([@engine.FontFace::new(b"bad")], done=result => {
        if !sc.is_disposed() && result is Ok(f) {
          fallback.set(f)
        }
      })
      ui.rich_text(
        sc,
        body,
        () => [@widgets.RichRun::new("Aa Bb 0123 {} =>", family=fallback.get())],
        size=24,
        color=p => p.text_primary,
      )
      |> ignore
    },
  )
  d.section(
    sc,
    page,
    "Text shadows",
    "A sharp offset and a soft glow on the last word.",
    body => {
      let title = ui.text(sc, body, () => "Light and shade", size=31, color=p => {
        p.text_primary
      })
      let low = () => {
        @engine.Shadow::new(ui.palette.get().border, offset_y_pt=2)
      }
      ui.driver.bind_text_shadows(title, () => [low()], runs=() => {
        [
          (
            @engine.TextRun::new(10, 15),
            [
              low(),
              @engine.Shadow::new(
                ui.palette.get().accent,
                blur_pt=4,
                offset_y_pt=3,
              ),
            ],
          ),
        ]
      })
      |> ignore
    },
  )
}
