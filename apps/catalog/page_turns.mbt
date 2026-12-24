///|
fn turns_page(d : Demo, sc : @signal.Scope, page : @signal.NodeHandle) -> Unit {
  let ui = d.ui
  @graphics.install_svg(ui.driver) |> ignore
  let sized = (w : Float, h : Float) => {
    ..@engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h)),
    flex_shrink: 0.0,
  }
  // A turned box keeps its upright place, so what is around it leaves it room.
  let room = (parent : @signal.NodeHandle, pad : Float) => {
    ui.surface(sc, parent, layout={
      ..@engine.LayoutStyle::default(),
      pad_t: pad,
      pad_b: pad,
      direction: Row,
      flex_wrap: true,
      flex_shrink: 0.0,
      align_items: Center,
      justify_content: Center,
      gap: 36.0,
    })
  }
  let sheet = (
    parent : @signal.NodeHandle,
    w : Float,
    h : Float,
    border : Float,
    paint : (@widgets.Palette) -> @engine.PaintStyle,
  ) => {
    ui.surface(
      sc,
      parent,
      layout={
        ..sized(w, h),
        direction: Column,
        gap: 10.0,
        border_width: border,
        pad_l: 18.0,
        pad_r: 18.0,
        pad_t: 16.0,
        pad_b: 16.0,
      },
      paint~,
    )
  }
  let raised = (p : @widgets.Palette) => {
    ..@engine.PaintStyle::default(),
    bg: p.bg_surface,
    border_color: p.border,
    radius: @nb.Corners::all(14.0),
    shadows: [
      @engine.Shadow::new(
        @nb.Color::rgba(0, 0, 0, 70),
        blur_pt=12.0,
        offset_y_pt=6.0,
      ),
    ],
  }
  let words = (to : @signal.NodeHandle, text : () -> String, size : Float) => {
    ui.text(sc, to, text, size~, color=p => p.text_primary) |> ignore
  }
  d.section(
    sc,
    page,
    "Straighten a scan",
    "Compare the original receipt with the corrected copy.",
    body => {
      let fixed = sc.signal(false)
      let receipt = sheet(room(body, 24), 210, 116, 1, raised)
      words(receipt, () => "Station Café", 18)
      d.note(sc, receipt, () => "2 flat whites  ·  1 croissant")
      words(receipt, () => "Total    $12.50", 15)
      let adjust = ui.driver.surface_ext().motion_value(sc, 0)
      if adjust is Some(v) {
        v.bind(receipt, Rotate, gain=8, bias=-8) |> ignore
        v.bind(receipt, ShadowBlur, gain=-10, bias=12) |> ignore
      } else {
        ui.turn(receipt, () => if fixed.get() { 0 } else { -8 })
      }
      let bar = d.line(sc, body)
      ui.button(
        sc,
        bar,
        31231UL,
        () => if fixed.get() { "Show original" } else { "Straighten" },
        () => {
          fixed.set(!fixed.peek())
          if adjust is Some(v) {
            v.to(if fixed.peek() { 1 } else { 0 }, Timed(360, InOut)) |> ignore
          }
        },
        primary=true,
      )
      |> ignore
      d.note(sc, bar, () => {
        if fixed.get() {
          "Corrected · 0°"
        } else {
          "Original · −8°"
        }
      })
    },
  )
  d.section(
    sc,
    page,
    "Turn and lean",
    "What is on the card works where it shows.",
    body => {
      let (angle, lean, level, on) = (
        sc.signal(-8.0),
        sc.signal(0.0),
        sc.signal(40.0),
        sc.signal(true),
      )
      let stage = room(body, 64.0)
      let card = sheet(stage, 280.0, 176.0, 1.0, raised)
      ui.turn(card, () => Float::from_double(angle.get()), skew=() => {
        Float::from_double(lean.get())
      })
      words(card, () => "Volume", 20.0)
      ui.slider(
        sc,
        card,
        31201UL,
        "Volume",
        () => level.get(),
        v => level.set(v),
        max=100.0,
      )
      |> ignore
      ui.checkbox(sc, card, 31202UL, "Follow the system", () => on.get(), () => {
        on.set(!on.get())
      })
      |> ignore
      let bar = d.line(sc, body)
      let degrees = (v : Double) => "\{v.to_int()}°"
      d.note(sc, bar, () => "Turn \{degrees(angle.get())}")
      ui.slider(
        sc,
        bar,
        31203UL,
        "Turn",
        () => angle.get(),
        v => angle.set(v),
        min=-180.0,
        max=180.0,
        step=1.0,
        format_value=degrees,
      )
      |> ignore
      d.note(sc, bar, () => "Lean \{degrees(lean.get())}")
      ui.slider(
        sc,
        bar,
        31204UL,
        "Lean",
        () => lean.get(),
        v => lean.set(v),
        min=-45.0,
        max=45.0,
        step=1.0,
        format_value=degrees,
      )
      |> ignore
    },
  )
  d.section(
    sc,
    page,
    "On a spring",
    "A new angle turns the arrow from where it is.",
    body => {
      let angle = sc.signal((0.0 : Float))
      let dial = sheet(room(body, 28.0), 90.0, 90.0, 0.0, p => {
        ..raised(p),
        bg: p.accent,
        radius: @nb.Corners::all(45.0),
      })
      ui.turn(dial, () => angle.get(), spring=@engine.SpringConfig::bouncy())
      ui.strokes(
        sc,
        dial,
        () => {
          let ink = ui.palette.get().bg_surface
          let part = (x0, y0, x1, y1) => {
            @engine.Stroke::line(x0, y0, x1, y1, width=5.0, color=ink).round_ends()
          }
          [
            part(27.0, 48.0, 27.0, 8.0),
            part(27.0, 8.0, 12.0, 23.0),
            part(27.0, 8.0, 42.0, 23.0),
          ]
        },
        layout=sized(54.0, 56.0),
      )
      |> ignore
      let bar = d.line(sc, body)
      for i, by in ([-90.0, 45.0, 90.0, 360.0] : Array[Float]) {
        ui.button(
          sc,
          bar,
          31211UL + i.to_uint64(),
          () => if by > 0.0 { "+\{by.to_int()}°" } else { "\{by.to_int()}°" },
          () => angle.update(v => v + by),
        )
        |> ignore
      }
    },
  )
  d.section(
    sc,
    page,
    "Pictures and effects",
    "They turn with the card, and a card can turn in another.",
    body => {
      let stage = room(body, 40.0)
      let photo = ui.image(
        sc,
        stage,
        () => Data("catalog/badge.svg", badge_svg),
        alt="A card that says Scalable",
        layout=sized(208.0, 130.0),
      )
      ui.turn(photo, () => -14.0)
      let note = ui.effect(
        sc,
        stage,
        paper,
        inputs=() => [Color(@nb.Color::rgb(255, 226, 120)), Number(1.0)],
        paint=_ => {
          ..@engine.PaintStyle::default(),
          bg: @nb.Color::rgb(255, 226, 120),
          radius: @nb.Corners::all(10.0),
        },
        key=31221UL,
        layout={
          ..sized(190.0, 190.0),
          direction: Column,
          gap: 22.0,
          pad_l: 20.0,
          pad_t: 22.0,
        },
      )
      ui.turn(note, () => 7.0, skew=() => 6.0)
      ui.text(sc, note, () => "Back on Sunday", size=18.0, color=_ => {
        @nb.Color::rgb(70, 52, 16)
      })
      |> ignore
      let stamp = sheet(note, 128.0, 60.0, 3.0, _ => {
        ..@engine.PaintStyle::default(),
        border_color: @nb.Color::rgb(190, 40, 40),
        radius: @nb.Corners::all(8.0),
      })
      ui.turn(stamp, () => -21.0)
      ui.text(sc, stamp, () => "RECEIVED", size=17.0, color=_ => {
        @nb.Color::rgb(190, 40, 40)
      })
      |> ignore
      let square = ui.surface(sc, stage, layout={
        ..sized(130.0, 130.0),
        justify_content: Center,
        direction: Column,
      })
      let axis = ui.text(
        sc,
        square,
        () => "Requests per second",
        size=13.0,
        color=p => p.text_muted,
        layout=sized(130.0, 18.0),
      )
      ui.turn(axis, () => -90.0)
    },
  )
  d.section(
    sc,
    page,
    "Two seconds, one turn",
    "Compare six equal jumps with a sweep capped at 12 frames per second.",
    body => {
      let row = room(body, 8)
      let hands = []
      for i in 0..<2 {
        let column = ui.surface(sc, row, layout={
          ..@engine.LayoutStyle::default(),
          direction: Column,
          align_items: Center,
          gap: 10,
        })
        let dial = sheet(column, 90, 90, 0, p => {
          ..raised(p),
          radius: @nb.Corners::all(45),
        })
        ui.strokes(
          sc,
          dial,
          () => {
            let ink = ui.palette.get().accent
            [
              @engine.Stroke::line(27, 29, 27, 4, width=4, color=ink).round_ends(),
              @engine.Stroke::line(26, 29, 28, 29, width=9, color=ink).round_ends(),
            ]
          },
          layout=sized(54, 58),
        )
        |> ignore
        d.note(sc, column, () => if i == 0 { "6 steps" } else { "12 fps" })
        if ui.driver.surface_ext().motion_value(sc, 0) is Some(v) {
          v.bind(dial, Rotate) |> ignore
          hands.push(v)
        }
      }
      ui.button(
        sc,
        d.line(sc, body),
        31241UL,
        () => "Spin both",
        () => {
          for i, v in hands {
            v.jump(0) |> ignore
            if i == 0 {
              v.to(360, Timed(2000, Steps(6, JumpEnd)), max_fps=3) |> ignore
            } else {
              v.to(360, Timed(2000, Linear), max_fps=12) |> ignore
            }
          }
        },
        primary=true,
      )
      |> ignore
    },
  )
  d.section(
    sc,
    page,
    "Station stops",
    "Scroll down to hide the route. Scroll up to bring it back.",
    body => {
      let ext = ui.driver.surface_ext()
      let stage = ui.surface(sc, body, layout={
        ..@engine.LayoutStyle::default().with_h(Pt(224)),
        overflow: Clip,
        flex_shrink: 0,
      })
      let area = ui.scroll_area(
        sc,
        stage,
        31251UL,
        height=224,
        label="Stations",
      )
      ui.surface(sc, area.viewport, layout=sized(1, 64)) |> ignore
      for
        i, name in [
          "Harbor", "Market", "Arts District", "Civic Center", "University", "Maple Park",
          "Lake Street", "North Hill", "Summit", "Terminal",
        ] {
        let row = ui.surface(sc, area.viewport, layout={
          ..@engine.LayoutStyle::default().with_h(Pt(40)),
          flex_shrink: 0,
          pad_l: 16,
          justify_content: Center,
        })
        words(row, () => "\{i+1}   ·   \{name}", 15)
        if ext.scroll_value(
            sc,
            area.scroll,
            Progress(row),
            input=(0, 0.25),
            output=(0.2, 1),
          )
          is Ok(v) {
          v.bind(row, Opacity) |> ignore
        }
      }
      let header = ui.surface(
        sc,
        stage,
        layout={
          ..@engine.LayoutStyle::default()
          .with_h(Pt(64))
          .with_absolute(left=Pt(0), right=Pt(14), top=Pt(0)),
          pad_l: 16,
          justify_content: Center,
        },
        paint=p => {
          ..@engine.PaintStyle::default(),
          bg: p.tone_soft(Accent),
          radius: @nb.Corners::all(8),
        },
      )
      words(header, () => "Blue line   /   Northbound", 16)
      if ext.scroll_value(
          sc,
          area.scroll,
          Offset,
          input=(0, 64),
          output=(64, 40),
        )
        is Ok(height) {
        height.bind_size(header) |> ignore
      }
      if ext.scroll_value(
          sc,
          area.scroll,
          Difference,
          input=(0, 40),
          output=(0, -40),
        )
        is Ok(shift) {
        shift.bind(header, TranslateY) |> ignore
      }
      for y in [0, 8, 16, 24, 32, 40, 80, 140] {
        if d.open == "stops-\{y}" {
          ui.driver
          .scene()
          .set_scroll_offset_d(area.viewport.id(), 0, y.to_double())
        }
      }
    },
  )
  d.section(sc, page, "Two sides", "Flip the pass to see where to board.", body => {
    let stage = ui.surface(sc, body, layout={
      ..@engine.LayoutStyle::default().with_h(Pt(180)),
      align_items: Center,
      justify_content: Center,
      flex_shrink: 0,
    })
    let holder = ui.surface(sc, stage, layout=sized(248, 138))
    let scene = ui.driver.scene()
    scene.set_perspective(holder.id(), 550) |> ignore
    let mut angle = if d.open == "reverse" {
      180.0
    } else if d.open == "mid" {
      38.0
    } else {
      0.0
    }
    guard ui.driver.surface_ext().motion_value(sc, angle) is Some(v) else {
      return
    }
    for i in 0..<2 {
      let face = ui.surface(
        sc,
        holder,
        layout={
          ..sized(248, 138).with_absolute(left=Pt(0), top=Pt(0)),
          pad_t: 17,
          pad_l: 20,
          gap: 6,
        },
        paint=_ => {
          ..@engine.PaintStyle::default(),
          bg: if i == 0 {
            @nb.Color::rgb(32, 71, 151)
          } else {
            @nb.Color::rgb(6, 96, 88)
          },
          radius: @nb.Corners::all(16),
        },
      )
      let on_card = (text : String, size : Float) => {
        ui.text(sc, face, () => text, size~, color=_ => {
          @nb.Color::rgb(245, 250, 255)
        })
        |> ignore
      }
      on_card(
        if i == 0 {
          "HARBOR   /   DAY PASS"
        } else {
          "NORTHBOUND   /   08:45"
        },
        12,
      )
      on_card(if i == 0 { "Blue line" } else { "Pier 3" }, 30)
      on_card(
        if i == 0 {
          "Market   →   Summit"
        } else {
          "Board at the east gate"
        },
        14,
      )
      v.bind_pose(face, a => {
        x: 0,
        y: a - i.to_double() * 180,
        z: 0,
        depth: 0,
        show_back: false,
      })
      |> ignore
    }
    ui.button(
      sc,
      d.line(sc, body),
      31260UL,
      () => "Flip pass",
      () => {
        angle = if angle == 180 { 0.0 } else { 180.0 }
        v.to(angle, Timed(580, Linear)) |> ignore
      },
      primary=true,
    )
    |> ignore
  })
}
