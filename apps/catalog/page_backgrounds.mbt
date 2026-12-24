///|
/// A box with `fill` over it and its name below, in a row that wraps.
fn Demo::swatch(
  self : Demo,
  sc : @signal.Scope,
  row : @signal.NodeHandle,
  name : String,
  fill : (@widgets.Palette) -> @engine.BoxFill,
  key~ : UInt64 = 0UL,
  border~ : Float = 0.0,
  shadows~ : ReadOnlyArray[@engine.Shadow] = [],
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
      border_width: border,
    },
    paint=p => {
      ..@engine.PaintStyle::default(),
      bg: p.bg_hover,
      border_color: p.border,
      radius: @nb.Corners::all(10.0),
      fill: fill(p),
      shadows,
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
/// A box with a soft picture in it, `over` on top and its name below.
fn Demo::soft_swatch(
  self : Demo,
  sc : @signal.Scope,
  row : @signal.NodeHandle,
  name : String,
  picture : (@widgets.Palette) -> @widgets.SoftPicture,
  loop_ms~ : UInt64 = 0UL,
  key~ : UInt64 = 0UL,
  over~ : (@signal.NodeHandle) -> Unit = _ => (),
) -> Unit {
  let ui = self.ui
  let cell = ui.surface(sc, row, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(228.0)),
    direction: Column,
    gap: 6.0,
    flex_shrink: 0.0,
  })
  over(
    ui.soft_picture(sc, cell, picture, loop_ms~, radius=12.0, key~, layout={
      ..@engine.LayoutStyle::default().with_h(Pt(128.0)),
      direction: Column,
      flex_shrink: 0.0,
    }),
  )
  self.note(sc, cell, () => name)
}

///|
fn backgrounds_page(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = d.ui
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
    "Filters and blending",
    "The same gradient, with a circle blended over the left half.",
    body => {
      let row = d.swatches(sc, body)
      let samples : Array[(String, @engine.BlendMode, Array[@engine.Filter])] = [
        ("Original", Normal, []),
        ("Multiply", Multiply, []),
        ("Screen", Screen, []),
        ("Hue + blur", Normal, [Hue(110), Blur(3)]),
        ("Soft light + sepia", SoftLight, [Sepia(0.6)]),
        ("Path clip", Multiply, []),
      ]
      for (label, mode, filters) in samples {
        let card = d.swatch(sc, row, label, _ => {
          ui.gradient(Linear(90, rainbow))
        })
        let dot = ui.surface(
          sc,
          card,
          layout={
            ..@engine.LayoutStyle::default().with_w(Pt(68)).with_h(Pt(68)),
            margin_t: 8,
            margin_l: 8,
          },
          paint=_ => {
            ..@engine.PaintStyle::default(),
            bg: @nb.Color::rgba(255, 176, 64, 255),
            radius: @nb.Corners::all(34),
          },
        )
        ui.driver
        .surface_ext()
        .bind_group(dot, () => @engine.Group::new(blend=mode))
        |> ignore
        let mask = if label == "Path clip" {
          let path = @vector.Path::new()
          path.move_to(74, 82)
          path.cubic_to(46, 64, 8, 44, 14, 22)
          path.cubic_to(19, 1, 51, -5, 74, 17)
          path.cubic_to(97, -5, 129, 1, 134, 22)
          path.cubic_to(140, 44, 102, 64, 74, 82)
          path.close()
          Some(@graphics.clip_path(path, width=148, height=84))
        } else {
          None
        }
        ui.driver
        .surface_ext()
        .bind_group(card, () => @engine.Group::new(filters~, mask?))
        |> ignore
      }
    },
  )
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
        p => ui.gradient(Linear(135.0, ends(p.accent, p.success))),
        shadows=[
          @engine.Shadow::new(
            @nb.Color::rgba(255, 255, 255, 130),
            inset=true,
            spread_pt=1.0,
          ),
          @engine.Shadow::new(
            @nb.Color::rgba(0, 0, 0, 100),
            inset=true,
            blur_pt=5.0,
            offset_y_pt=-4.0,
          ),
          @engine.Shadow::new(
            @nb.Color::rgba(0, 0, 0, 78),
            blur_pt=5.0,
            spread_pt=-2.0,
            offset_y_pt=4.0,
          ),
        ],
        key=30601UL,
      )
      |> ignore
      d.swatch(sc, row, "Eight stops", _ => ui.gradient(Linear(90.0, rainbow)))
      |> ignore
      d.swatch(sc, row, "Hard edges", p => {
        ui.gradient(
          Linear(90.0, [
            { offset: 0.5, color: p.info, },
            { offset: 0.5, color: p.warning, },
          ]),
        )
      })
      |> ignore
      d.swatch(sc, row, "Accent to clear", p => {
        ui.gradient(Linear(180.0, ends(p.accent, blend(p.accent, 0))))
      })
      |> ignore
      d.swatch(sc, row, "Radial", _ => {
        ui.gradient(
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
        ui.gradient(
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
        ui.gradient(Conic(center_x=0.5, center_y=0.5, from=0.0, rainbow))
      })
      |> ignore
    },
  )
  d.section(
    sc,
    page,
    "Borders",
    "The corners join the widths of adjacent sides.",
    body => {
      let row = d.swatches(sc, body)
      let sample = (
        border : (@widgets.Palette) -> @widgets.Border,
        name : String,
        radius : Float,
      ) => {
        ui.bordered(
          sc,
          row,
          border,
          layout={
            ..@engine.LayoutStyle::default().with_w(Pt(148)).with_h(Pt(84)),
            flex_shrink: 0,
            align_items: Center,
            justify_content: Center,
          },
          paint=p => {
            ..@engine.PaintStyle::default(),
            bg: p.bg_hover,
            radius: @nb.Corners::all(radius),
          },
          content=node => d.note(sc, node, () => name),
        )
        |> ignore
      }
      sample(p => @widgets.Border::all(4, p.accent), "Equal sides", 0)
      sample(
        p => {
          @widgets.Border::new(
            top=(6, p.accent),
            right=(9, p.warning),
            bottom=(12, p.success),
            left=(4, p.border_error),
          )
        },
        "Four sides",
        0,
      )
      sample(p => @widgets.Border::all(3, p.accent).dashed(10, 5), "Dashed", 14)
      sample(p => @widgets.Border::all(5, p.accent).dotted(5), "Dotted", 16)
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
        ui.stripes(1.0, 7.0, blend(p.text_muted, 130))
      })
      |> ignore
      d.swatch(sc, row, "4 pt, gap 4", p => {
        ui.stripes(4.0, 4.0, blend(p.warning, 150))
      })
      |> ignore
      d.swatch(sc, row, "12 pt, gap 20", p => {
        ui.stripes(12.0, 20.0, blend(p.accent, 90))
      })
      |> ignore
    },
  )
  d.section(
    sc,
    page,
    "Text and borders",
    "The same fills over the letters or in the ring of the border.",
    body => {
      let motion = ui.driver.surface_ext()
      let bold = @engine.TextFormat::new(weight=Bold)
      let lines = d.swatches(sc, body)
      let title = ui.text(
        sc,
        lines,
        () => "Gradient text",
        size=34.0,
        color=p => p.accent,
        format=bold,
        key=30621UL,
      )
      title.bind_paint(() => {
        Some({
          ..@engine.PaintStyle::default(),
          fill: ui.gradient(Linear(90.0, rainbow)).on_text(),
        })
      })
      let shimmer = ui.text(
        sc,
        lines,
        () => "Working on it…",
        size=34.0,
        color=p => p.text_muted,
        format=bold,
      )
      shimmer.bind_paint(() => {
        let p = ui.palette.get()
        Some({
          ..@engine.PaintStyle::default(),
          fill: ui
          .gradient(
            Linear(100.0, [
              { offset: -0.2, color: blend(p.text_primary, 0), },
              { offset: 0.0, color: p.text_primary, },
              { offset: 0.2, color: blend(p.text_primary, 0), },
            ]),
          )
          .on_text(),
        })
      })
      motion.loop_fill_phase(shimmer, from=-0.25, to=1.25, period_ms=1800UL)
      |> ignore
      let start = "One gradient runs on through every line of a paragraph. A run with "
      let own = "its own color"
      let middle = " keeps it, and so does the 🚀 emoji. An "
      let under = "underline"
      let words = ui.text(
        sc,
        body,
        () => start + own + middle + under + " stays flat.",
        size=17.0,
        color=p => p.accent,
        wrap=true,
        layout=@engine.LayoutStyle::default().with_w(Pt(300.0)),
      )
      words.bind_text_runs(() => {
        let color = ui.palette.get().text_error
        let at = start.length() + own.length()
        let line = at + middle.length()
        [
          @engine.TextRun::new(start.length(), at, color~, weight=Bold),
          @engine.TextRun::new(line, line + under.length(), underline=true),
        ]
      })
      words.bind_paint(() => {
        let p = ui.palette.get()
        Some({
          ..@engine.PaintStyle::default(),
          fill: ui.gradient(Linear(135.0, ends(p.accent, p.success))).on_text(),
        })
      })
      let row = d.swatches(sc, body)
      d.swatch(
        sc,
        row,
        "Border, 3 pt",
        p => ui.gradient(Linear(135.0, ends(p.accent, p.success))).on_border(),
        border=3.0,
      )
      |> ignore
      d.swatch(
        sc,
        row,
        "Striped border, 8 pt",
        p => ui.stripes(5.0, 5.0, p.warning).on_border(),
        border=8.0,
      )
      |> ignore
      let ring = d.swatch(
        sc,
        row,
        "One turn in 3 s",
        p => {
          ui
          .gradient(
            Conic(center_x=0.5, center_y=0.5, from=0.0, [
              { offset: 0.0, color: blend(p.accent, 0), },
              { offset: 0.5, color: blend(p.accent, 0), },
              { offset: 1.0, color: p.accent, },
            ]),
          )
          .on_border()
        },
        border=2.0,
      )
      motion.loop_fill_phase(ring, from=0.0, to=1.0, period_ms=3000UL) |> ignore
    },
  )
  d.section(
    sc,
    page,
    "Moving a fill",
    "One number shifts it, without layout. Loops rest when motion is reduced.",
    body => {
      let motion = ui.driver.surface_ext()
      let shift = sc.signal(0.25)
      let row = d.swatches(sc, body)
      let light = d.swatch(sc, row, "Follows the slider", p => {
        ui.gradient(
          Linear(90.0, [
            { offset: -0.2, color: blend(p.accent, 0), },
            { offset: 0.0, color: p.accent, },
            { offset: 0.2, color: blend(p.accent, 0), },
          ]),
        )
      })
      motion.bind_fill_phase(light, () => shift.get()) |> ignore
      let turning = d.swatch(sc, row, "One turn in 4 s", _ => {
        ui.gradient(Conic(center_x=0.5, center_y=0.5, from=0.0, rainbow))
      })
      motion.loop_fill_phase(turning, from=0.0, to=1.0, period_ms=4000UL)
      |> ignore
      let marching = d.swatch(sc, row, "One line in 0.6 s", p => {
        ui.stripes(8.0, 8.0, blend(p.accent, 110))
      })
      motion.loop_fill_phase(marching, from=0.0, to=1.0, period_ms=600UL)
      |> ignore
      ui.slider(
        sc,
        body,
        30611UL,
        "Shift",
        () => shift.get(),
        v => shift.set(v),
        step=0.01,
      )
      |> ignore
    },
  )
  d.section(
    sc,
    page,
    "Soft pictures and grain",
    "Colors that run into each other, or clouds. Grain breaks up the bands.",
    body => {
      let mesh = (p : @widgets.Palette) => {
        @widgets.SoftPicture::Mesh([
          { x: 0.1, y: 0.1, color: p.accent, },
          { x: 0.9, y: 0.0, color: p.info, },
          { x: 0.6, y: 0.6, color: p.bg_surface, },
          { x: 0.0, y: 1.0, color: p.success, },
          { x: 1.0, y: 0.9, color: p.accent, },
        ])
      }
      let clouds = (p : @widgets.Palette) => {
        @widgets.SoftPicture::Noise(
          [p.bg_surface, p.accent, p.bg_hover, p.info],
          scale=2.0,
          seed=4U,
        )
      }
      let row = d.swatches(sc, body)
      d.soft_swatch(sc, row, "Five colors", mesh, key=30631UL)
      d.soft_swatch(
        sc,
        row,
        "The same, one turn in 20 s",
        mesh,
        loop_ms=20000UL,
      )
      d.soft_swatch(sc, row, "Clouds", clouds)
      d.soft_swatch(
        sc,
        row,
        "Clouds, one turn in 24 s",
        clouds,
        loop_ms=24000UL,
      )
      let dusk = (_ : @widgets.Palette) => {
        @widgets.SoftPicture::Mesh([
          { x: 0.0, y: 0.0, color: @nb.Color::rgb(24, 26, 38), },
          { x: 1.0, y: 1.0, color: @nb.Color::rgb(52, 48, 78), },
        ])
      }
      let film = @widgets.grain()
      d.soft_swatch(sc, row, "Two dark colors", dusk)
      d.soft_swatch(sc, row, "With grain", dusk, over=box => {
        ui.tiled(sc, box, _ => film, radius=12.0, layout={
          ..@engine.LayoutStyle::default(),
          flex_grow: 1.0,
        })
        |> ignore
      })
    },
  )
  d.section(
    sc,
    page,
    "Blur what lies behind",
    "The color of a panel lies over what is behind it, blurred. With less transparency it is opaque.",
    body => {
      let motion = ui.driver.surface_ext()
      let sigma = sc.signal(12.0)
      let layer = (parent : @signal.NodeHandle, layout) => {
        ui.surface(sc, parent, layout={ ..layout, flex_shrink: 0.0, })
      }
      let fixed = (w : Float, h : Float) => {
        @engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h))
      }
      let glass = (p : @widgets.Palette) => {
        ..@engine.PaintStyle::default(),
        bg: p.bg_surface,
        border_color: blend(p.text_primary, 36),
        radius: @nb.Corners::all(14.0),
        shadows: [
          @engine.Shadow::new(
            @nb.Color::rgba(0, 0, 0, 70),
            blur_pt=18.0,
            offset_y_pt=6.0,
          ),
        ],
        backdrop_blur_pt: Float::from_double(sigma.get()),
        backdrop_tint: blend(p.bg_surface, 150),
      }
      let stage = layer(body, {
        ..fixed(540.0, 260.0),
        direction: Column,
        overflow: Clip,
      })
      let under = layer(stage, {
        ..fixed(540.0, 260.0),
        direction: Row,
        margin_b: -260.0,
      })
      let moving = (width : Float, fill, from, to, period_ms) => {
        let box = ui.surface(
          sc,
          under,
          layout={ ..fixed(width, 260.0), flex_shrink: 0.0, },
          paint=p => {
            ..@engine.PaintStyle::default(),
            bg: p.bg_hover,
            fill: fill(p),
          },
        )
        motion.loop_fill_phase(box, from~, to~, period_ms~) |> ignore
      }
      moving(
        270.0,
        _ => ui.gradient(Conic(center_x=0.5, center_y=0.5, from=0.0, rainbow)),
        0.0,
        1.0,
        6000UL,
      )
      moving(270.0, p => ui.stripes(16.0, 16.0, p.accent), 0.0, 1.0, 900UL)
      let lines = layer(stage, {
        ..fixed(540.0, 260.0),
        direction: Column,
        gap: 14.0,
        pad_t: 12.0,
        pad_l: 12.0,
        margin_b: -260.0,
      })
      for i in 0..<8 {
        ui.text(
          sc,
          lines,
          () => {
            "Line \{i + 1} runs on behind the panel and past both of its edges"
          },
          size=17.0,
          color=p => p.text_primary,
          format=@engine.TextFormat::new(weight=Bold),
        )
        |> ignore
      }
      let panel = ui.surface(
        sc,
        stage,
        key=30641UL,
        layout={
          ..fixed(330.0, 170.0),
          direction: Column,
          flex_shrink: 0.0,
          gap: 8.0,
          border_width: 1.0,
          margin_t: 45.0,
          margin_l: 105.0,
          pad_t: 20.0,
          pad_l: 22.0,
          pad_r: 22.0,
        },
        paint=glass,
      )
      ui.text(
        sc,
        panel,
        () => "Delete 3 files?",
        size=20.0,
        color=p => p.text_primary,
        format=@engine.TextFormat::new(weight=Bold),
      )
      |> ignore
      ui.text(
        sc,
        panel,
        () => {
          "What moves behind the panel is blurred again in every frame. A change in the panel itself blurs nothing."
        },
        size=14.0,
        color=p => p.text_primary,
        wrap=true,
      )
      |> ignore
      ui.slider(
        sc,
        body,
        30642UL,
        "Blur",
        () => sigma.get(),
        v => sigma.set(v),
        min=1.0,
        max=40.0,
        step=1.0,
      )
      |> ignore
    },
  )
  d.section(
    sc,
    page,
    "Continuous corners",
    "Smoothing at the same radius, with an outline and shadow.",
    body => {
      let row = d.swatches(sc, body)
      for (s, label) in [(0.0F, "0"), (0.6F, "0.6"), (1.0F, "1")] {
        let col = ui.surface(sc, row, layout={
          ..@engine.LayoutStyle::default().with_w(Pt(78)),
          direction: Column,
          gap: 12,
          flex_shrink: 0,
        })
        d.note(sc, col, () => label)
        for (length, radius) in [(42.0F, 18.0F), (78.0F, 30.0F)] {
          let tile = ui.surface(
            sc,
            col,
            layout={
              ..@engine.LayoutStyle::default()
              .with_w(Pt(length))
              .with_h(Pt(length)),
              border_width: 2,
              flex_shrink: 0,
            },
            paint=p => {
              ..@engine.PaintStyle::default(),
              bg: blend(p.accent, 80),
              border_color: p.accent,
              radius: @nb.Corners::all(radius),
              shadows: [
                @engine.Shadow::new(
                  @nb.Color::rgba(0, 0, 0, 90),
                  offset_y_pt=3,
                  blur_pt=6,
                ),
              ],
            },
          )
          ui.driver.bind_corner_smoothing(tile, () => s) |> ignore
        }
      }
    },
  )
}
