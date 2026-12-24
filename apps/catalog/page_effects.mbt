///|
/// Three colours that drift through each other over a ground, for behind a header.
let aurora : @effect.Effect = @effect.Effect::new(p => {
  let ground = p.color()
  let (first, second, third) = (p.color(), p.color(), p.color())
  let { x, y, } = p.uv()
  let size = p.size()
  let t = p.time() * 0.05
  let at = @effect.V2::new(x * size.x / size.y * 0.6, y * 0.9)
  let bend = @effect.V2::new(
    (at + @effect.V2::new(t, 3.0)).noise() - 0.5,
    (at + @effect.V2::new(7.0, -t)).noise() - 0.5,
  )
  let part = (from : Double, low : Double, high : Double) => {
    let drift = @effect.V2::new(t * 0.7 + from, t * -0.4 + from)
    (at + bend.scale(1.6) + drift).noise().smoothstep(low, high)
  }
  let color = ground
    .mix(first, part(11.0, 0.3, 0.85) * 0.75)
    .mix(second, part(23.0, 0.4, 0.9) * 0.7)
    .mix(third, part(41.0, 0.45, 0.95) * 0.6)
    .mix(ground, y.smoothstep(0.35, 1.05) * 0.8)
  // A level of noise from pixel to pixel, or so slow a change shows its steps.
  let grain = ((x * size.x).hash(y * size.y) - 0.5) / 128.0
  @effect.V4::rgb(color.r + grain, color.g + grain, color.b + grain)
})

///|
/// Light on the ground of a pool. Rings run out from a place, as high as a number says.
let water : @effect.Effect = @effect.Effect::new(p => {
  let (deep, shallow) = (p.color(), p.color())
  let (touch, force) = (p.place(), p.number())
  let size = p.size()
  let wide = @effect.V2::new(size.x / size.y, 1.0)
  let t = p.time()
  let from = (p.uv() - touch) * wide
  let far = from.length()
  let ring = (far * 42.0 - t * 6.0).sin() * (far * -3.5).exp() * force
  let at = (p.uv() * wide).scale(4.5) + from.scale(ring / (far + 0.04) * 0.5)
  let sway = @effect.V2::new(
    (at.scale(0.7) + @effect.V2::new(t * 0.35, 4.0)).noise() - 0.5,
    (at.scale(0.7) + @effect.V2::new(9.0, t * -0.3)).noise() - 0.5,
  )
  // The light gathers in a net of lines, where the noise is a half. Two nets drift against each
  // other.
  let net = (at : @effect.V2, drift : @effect.F) => {
    let n = (at + sway.scale(1.8) + @effect.V2::new(drift, drift * 0.6)).noise()
    (@effect.F(1.0) - (n - 0.5).abs() * 3.2).max(0.0)
  }
  let one = net(at, t * 0.18)
  let two = net(
    @effect.V2::new(at.x * 1.1 - at.y * 0.8, at.x * 0.8 + at.y * 1.1),
    t * -0.15 + 30.0,
  )
  let glow = one * one * 0.45 + two * two * 0.35
  let knots = one * two
  let spark = knots * knots * knots * 0.65
  let color = deep.mix(shallow, glow + ring * 0.3 + 0.1)
  @effect.V4::rgb(color.r + spark, color.g + spark, color.b + spark)
})

///|
/// Laid paper: soft clouds in the pulp, fibres, and a rough face lit from the top left.
let paper : @effect.Effect = @effect.Effect::new(p => {
  let sheet = p.color()
  let depth = p.number()
  let at = p.uv() * p.size().scale(@effect.F(1.0) / p.scale())
  let face = (at : @effect.V2) => {
    at.scale(0.55).noise() + at.scale(0.21).noise() * 1.4
  }
  let relief = face(at + @effect.V2::new(0.8, 0.8)) - face(at)
  let pulp = at.scale(0.012).clouds(3) - 0.5
  let fibre = @effect.V2::new(at.x * 0.05 + at.y * 0.02, at.y * 0.9).noise() -
    0.5
  let shade = (relief * 0.09 + pulp * 0.1 + fibre * 0.05) * depth + 1.0
  @effect.V4::rgb(sheet.r * shade, sheet.g * shade, sheet.b * shade)
})

///|
fn effects_page(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = d.ui
  let tall = (h : Float, pad : Float) => {
    ..@engine.LayoutStyle::default().with_h(Pt(h)),
    direction: Column,
    flex_shrink: 0.0,
    gap: 8.0,
    pad_l: pad,
    pad_r: pad,
    pad_t: pad,
    pad_b: pad,
  }
  // What stands in for an effect: its colours as a gradient.
  let still = (p : @widgets.Palette, angle, from, to) => {
    ..@engine.PaintStyle::default(),
    bg: p.bg_hover,
    radius: @nb.Corners::all(14.0),
    fill: ui.gradient(
      Linear(angle, [{ offset: 0.0, color: from, }, { offset: 1.0, color: to, }]),
    ),
  }
  let blend = (a : @nb.Color, b : @nb.Color, t : Double) => {
    let at = (a : Int32, b : Int32) => {
      (a.to_double() + (b - a).to_double() * t).to_int()
    }
    @nb.Color::rgb(at(a.r(), b.r()), at(a.g(), b.g()), at(a.b(), b.b()))
  }
  d.section(
    sc,
    page,
    "Behind a header",
    "The colors come from the theme. It is drawn at half the size and 30 times a second.",
    body => {
      let violet = @nb.Color::rgb(139, 92, 246)
      let header = ui.effect(
        sc,
        body,
        aurora,
        inputs=() => {
          let p = ui.palette.get()
          [
            Color(p.bg_surface),
            Color(p.accent),
            Color(blend(p.success, p.info, 0.4)),
            Color(violet),
          ]
        },
        detail=0.5,
        paint=p => {
          still(
            p,
            160.0,
            blend(p.bg_surface, p.accent, 0.45),
            blend(p.bg_surface, violet, 0.08),
          )
        },
        key=31101UL,
        layout=tall(210.0, 28.0),
      )
      ui.text(
        sc,
        header,
        () => "Everything in one place",
        size=30.0,
        color=p => p.text_primary,
        wrap=true,
        format=@engine.TextFormat::new(weight=Bold),
      )
      |> ignore
      ui.text(
        sc,
        header,
        () => "Projects, notes and files, on every device you own.",
        size=15.0,
        color=p => p.text_primary,
        wrap=true,
      )
      |> ignore
    },
  )
  d.section(
    sc,
    page,
    "Water",
    "Move the pointer over it. Its place is an input, so to follow it compiles nothing.",
    body => {
      let pool = ui.new_box(sc, 0UL, layout=tall(240.0, 0.0))
      body.append(pool) |> ignore
      let pointer = ui.driver.watch_pointer(pool)
      let size = ui.driver.watch_node_size(pool)
      ui.effect(
        sc,
        pool,
        water,
        inputs=() => {
          let (w, h) = size()
          let (touch, force) : (@effect.EffectInput, Double) = match pointer() {
            Some((x, y)) =>
              (Place((x / w).to_double(), (y / h).to_double()), 1.0)
            None => (Place(0.5, 0.5), 0.0)
          }
          [
            Color(@nb.Color::rgb(8, 72, 110)),
            Color(@nb.Color::rgb(64, 190, 206)),
            touch,
            Number(force),
          ]
        },
        paint=p => {
          still(
            p,
            180.0,
            @nb.Color::rgb(52, 158, 180),
            @nb.Color::rgb(12, 84, 122),
          )
        },
        alt="Light on the ground of a pool",
        key=31102UL,
        layout=tall(240.0, 0.0),
      )
      |> ignore
    },
  )
  d.section(
    sc,
    page,
    "Paper",
    "It does not read the time, so it is drawn when an input changes and costs nothing between.",
    body => {
      let depth = sc.signal(1.0)
      let dark = (p : @widgets.Palette) => p.bg_surface.r() < 128
      let sheet = (p : @widgets.Palette) => {
        if dark(p) {
          @nb.Color::rgb(58, 56, 54)
        } else {
          @nb.Color::rgb(246, 240, 226)
        }
      }
      let note = ui.effect(
        sc,
        body,
        paper,
        inputs=() => {
          let p = ui.palette.get()
          let light = if dark(p) { 1.6 } else { 1.0 }
          [Color(sheet(p)), Number(depth.get() * light)]
        },
        paint=p => {
          let sheet = sheet(p)
          still(p, 180.0, sheet, blend(sheet, @nb.Color::rgb(0, 0, 0), 0.05))
        },
        key=31103UL,
        layout=tall(180.0, 24.0),
      )
      let ink = (p : @widgets.Palette) => {
        if dark(p) {
          @nb.Color::rgb(236, 230, 218)
        } else {
          @nb.Color::rgb(58, 48, 38)
        }
      }
      ui.text(
        sc,
        note,
        () => "Shopping",
        size=22.0,
        color=ink,
        format=@engine.TextFormat::new(weight=Bold),
      )
      |> ignore
      ui.text(
        sc,
        note,
        () => "Bread, olives, two lemons, coffee, and something for Sunday.",
        size=16.0,
        color=ink,
        wrap=true,
      )
      |> ignore
      ui.slider(
        sc,
        body,
        31104UL,
        "Depth",
        () => depth.get(),
        v => depth.set(v),
        max=3.0,
        step=0.1,
      )
      |> ignore
    },
  )
  d.section(
    sc,
    page,
    "Ripple",
    "Change pages again while the wave is moving.",
    body => {
      let next = sc.signal(false)
      let progress = sc.signal(1.0)
      let ext = ui.driver.surface_ext()
      guard ext.motion_value(sc, 1.0) is Some(t) else { return }
      ext.attach(
        @signal.ExtPart::new(before_layout=_ => progress.set(t.read().0)),
        owner=sc,
      )
      let leaf = ui.surface(sc, body, layout=tall(155, 22), paint=p => {
        let lake = next.get()
        still(
          p,
          115,
          if lake {
            @nb.Color::rgb(6, 75, 87)
          } else {
            @nb.Color::rgb(69, 43, 131)
          },
          if lake {
            @nb.Color::rgb(14, 123, 124)
          } else {
            @nb.Color::rgb(136, 59, 116)
          },
        )
      })
      let line = (a : String, b : String, size : Float) => {
        ui.text(sc, leaf, () => if next.get() { b } else { a }, size~, color=_ => {
          @nb.Color::rgb(248, 249, 255)
        })
        |> ignore
      }
      line("01   /   DUSK", "02   /   DAWN", 12)
      line("Night ferry", "The blue lake", 27)
      line("Harbor   →   Isle", "Isle   →   North shore", 15)
      let ripple = @effect.Effect::new(p => {
        let t = p.progress()
        let uv = p.uv()
        let delta = uv - @effect.V2::new(0.75, 0.5)
        let r = delta.length()
        let edge = (r - t * 1.3 + 0.2).smoothstep(0.0, 0.2)
        let wave = (r * 42.0 - t * 22.0).sin() *
          edge *
          (@effect.F(1.0) - edge) *
          0.09
        let old = p.sample(From, uv + delta.scale(wave))
        let new_page = p.sample(To, uv - delta.scale(wave))
        let mixed = new_page.mix(old, edge)
        { ..mixed, a: p.sample(To, uv).a, }
      })
      ui.driver.bind_effect(
        leaf,
        ripple,
        page=() => if next.get() { 2UL } else { 1UL },
        progress=() => progress.get(),
      )
      ui.button(
        sc,
        d.line(sc, body),
        31105UL,
        () => "Next page",
        () => {
          next.set(!next.peek())
          t.jump(0) |> ignore
          progress.set(0)
          t.to(1, Timed(1050, Linear)) |> ignore
        },
        primary=true,
      )
      |> ignore
    },
  )
  d.section(sc, page, "Afterglow", "The last frame fades as the light moves.", body => {
    let moving = sc.signal(true)
    let field = ui.surface(
      sc,
      body,
      layout={ ..tall(176, 0), align_items: Center, justify_content: Center, },
      paint=_ => {
        ..@engine.PaintStyle::default(),
        bg: @nb.Color::rgb(10, 21, 46),
        radius: @nb.Corners::all(14),
      },
    )
    ui.surface(
      sc,
      field,
      layout=@engine.LayoutStyle::default().with_w(Pt(22)).with_h(Pt(22)),
      paint=_ => {
        ..@engine.PaintStyle::default(),
        bg: @nb.Color::rgb(92, 236, 223),
        radius: @nb.Corners::all(11),
      },
    )
    |> ignore
    let light = @effect.Effect::new(p => {
      let uv = p.uv()
      let t = p.time() * 1.6
      let at = (t : @effect.F) => {
        @effect.V2::new(t.cos() * 0.35, (t * 2.0).sin() * 0.31)
      }
      let old = p.sample(Previous, uv)
      let ground = p.sample(Content, { x: 0.2, y: 0.25, })
      let trail = old.mix(ground, 0.075)
      let cut = p.sample(Content, uv)
      let mut c = ground.mix(trail, old.a)
      for j in 0..<4 {
        let spot = p.sample(Content, uv - at(t - (3 - j).to_double() * 0.012))
        c = c.mix(spot, spot.g.smoothstep(0.09, 0.9))
      }
      { ..c, a: cut.a, }
    })
    ui.driver.bind_effect(field, light, running=() => moving.get(), fps=45)
    ui.button(
      sc,
      d.line(sc, body),
      31106UL,
      () => if moving.get() { "Pause" } else { "Resume" },
      () => moving.set(!moving.peek()),
    )
    |> ignore
  })
}
