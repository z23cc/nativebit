///|
fn labels_page(d : Demo, sc : @signal.Scope, page : @signal.NodeHandle) -> Unit {
  let ui = d.ui
  let paragraphs = () => {
    for
      i, text in [
        "At the edge of the forest the last train slows down. For a moment, every window fills with the evening sky. Then it is dark.",
        "Am Waldrand wird der letzte Zug langsamer. Für einen Augenblick spiegelt sich der Abendhimmel in jedem Fenster. Die Fahrt geht weiter.",
        "列车驶到森林边缘，渐渐慢了下来。短短的一瞬间，每扇车窗都映出了傍晚的天空。远处，第一盏灯亮了。",
      ] {
      d.section(
        sc,
        page,
        ["English", "Deutsch", "中文"][i],
        "Greedy / Pretty",
        body => {
          for
            format in [
              @engine.TextFormat::plain(),
              ui.driver.paragraph_format(Pretty),
            ] {
            ui.text(
              sc,
              body,
              () => text,
              size=17,
              color=p => p.text_primary,
              wrap=true,
              format~,
            )
            |> ignore
          }
        },
      )
    }
  }
  if d.open == "pretty" {
    return paragraphs()
  }
  if d.open == "scan" {
    scan_demo(d, sc, page)
  }
  let mirrored = sc.signal(d.open == "rtl")
  ui.driver.bind_direction(
    sc,
    () => if mirrored.get() { Rtl } else { Ltr },
    root=page,
  )
  d.section(
    sc,
    page,
    "Reading direction",
    "Mirror this page without changing its language.",
    body => {
      let row = d.line(sc, body)
      ui.toggle_switch(sc, row, 1119UL, "Right to left", () => mirrored.get(), () => {
        mirrored.update(on => !on)
      })
      |> ignore
      ui.text(sc, body, () => "Inbox 42 · שלום · مرحبا", size=17, color=p => {
        p.text_primary
      })
      |> ignore
    },
  )
  d.section(
    sc,
    page,
    "Language",
    "Switch languages without resetting the file count.",
    body => {
      let tags = ["en", "de", "zh-Hans", "ar", "fr"]
      let lang = sc.signal(tags.search_by(tag => tag == d.open).unwrap_or(0))
      let count = sc.signal(3)
      let texts = LiveTexts::new(sc, () => tags[lang.get()])
      let pack =
        #|{"greeting":"Bonjour, {name}","Copy":"Copier",
        #| "files":{"one":"{count} fichier prêt","many":"{count} de fichiers prêts","other":"{count} fichiers prêts"}}
      if d.open == "fr" {
        texts.packs.add_translations("fr", pack) |> ignore
      }
      let choices = d.line(sc, body)
      for i, name in ["English", "Deutsch", "中文", "العربية"] {
        ui.button(
          sc,
          choices,
          1110UL + i.to_uint64(),
          () => name,
          () => lang.set(i),
          enabled=() => lang.get() != i,
        )
        |> ignore
      }
      ui.text(
        sc,
        body,
        () => texts.greeting(name="Mina"),
        size=18,
        color=p => p.text_primary,
        key=1114UL,
      )
      |> ignore
      let files = () => texts.files(count=count.get())
      ui.text(sc, body, files, size=14, color=p => p.text_muted, key=1115UL)
      |> ignore
      let row = d.line(sc, body)
      ui.button(sc, row, 1116UL, () => "−", () => count.update(n => n - 1), enabled=() => {
        count.get() > 0
      })
      |> ignore
      ui.button(sc, row, 1117UL, () => "+", () => count.update(n => n + 1))
      |> ignore
      let localized = ui.with_translations(texts.packs)
      ui.button(sc, body, 1109UL, () => "Load French", () => {
        if texts.packs.add_translations("fr", pack) is Ok(_) {
          lang.set(4)
        }
      })
      |> ignore
      d.note(sc, body, () => {
        let l = @widgets.Locale::new(tags[lang.get()])
        if tags[lang.get()] == "fr" {
          return texts.packs.date(demo_day(16)) +
            " · " +
            texts.packs.number(1234.5, precision=2) +
            " €"
        }
        l.date(demo_day(16), style=Long) +
        " · " +
        l.currency(1234.5, "EUR") +
        " · " +
        l.relative(-3, Minutes)
      })
      localized.copy_button(sc, row, 1118UL, files) |> ignore
    },
  )
  d.section(sc, page, "Paragraphs", "Balanced title · justified body", body => {
    ui.text(
      sc,
      body,
      () => "A beginner’s field guide to the stars at night",
      size=23,
      color=p => p.text_primary,
      wrap=true,
      format=ui.driver.paragraph_format(Balance),
    )
    |> ignore
    ui.text(
      sc,
      body,
      () => {
        "After sunset, let your eyes adjust to the dark. Look for the brightest stars first, then trace the lines between them."
      },
      size=16,
      color=p => p.text_primary,
      wrap=true,
      format=ui.driver.paragraph_format(Justify),
    )
    |> ignore
    let label = ui.text(
      sc,
      body,
      () => "OBSERVATION LOG · 21:45 UTC",
      size=24,
      color=p => p.text_muted,
      wrap=false,
    )
    ui.driver.fit_text(label, size=24, min_scale=0.55)
  })
  let tones : Array[(String, @widgets.Tone)] = [
    ("Neutral", Neutral),
    ("Accent", Accent),
    ("Success", Success),
    ("Warning", Warning),
    ("Danger", Danger),
    ("Info", Info),
  ]
  d.section(sc, page, "Grid", "One label spans two columns and two rows.", body => {
    let cells = ui.grid(sc, body, 5, columns=4, gap=6)
    cells[0].bind_layout(() => {
      ..@engine.LayoutStyle::default().with_span(columns=2, rows=2),
      overflow: Clip,
    })
    for i, name in ["Overview", "Draft", "Review", "Approved", "Published"] {
      let cell = cells[i]
      cell.bind_paint(() => {
        Some({ ..@engine.PaintStyle::default(), bg: ui.palette.get().border, })
      })
      ui.text(sc, cell, () => name, size=13, color=p => p.text_primary, layout={
        ..@engine.LayoutStyle::default(),
        pad_l: 6,
        pad_r: 6,
        pad_t: 6,
        pad_b: 6,
      })
      |> ignore
    }
    let base = @engine.LayoutStyle::default()
    let panel = ui.surface(
      sc,
      body,
      layout=base
        .with_w(Pct(100))
        .with_grid(
          Array::make(3, Fraction(1)),
          rows=[Content, Content],
          column_first=true,
        )
        .with_gaps(row=6, column=16),
    )
    let columns : Array[@widgets.Tone] = [Accent, Success, Warning]
    for i in 0..<6 {
      let tone = columns[i / 2]
      let box = ui.surface(
        sc,
        panel,
        layout={
          ..base.with_aspect(3),
          align_items: Center,
          justify_content: Center,
        },
        paint=p => {
          ..@engine.PaintStyle::default(),
          bg: p.tone_soft(tone),
          radius: @nb.Corners::all(6),
        },
      )
      ui.text(sc, box, () => "0\{i+1}", size=14, color=p => p.tone_text(tone))
      |> ignore
    }
  })
  d.section(
    sc,
    page,
    "Letter spacing",
    "A paragraph setting and a wider run.",
    body => {
      ui.rich_text(
        sc,
        body,
        () => {
          [
            @widgets.RichRun::new("NativeBit   "),
            @widgets.RichRun::new(
              "RELEASE",
              letter_spacing=4,
              weight=Semibold,
              underline=true,
            ),
            @widgets.RichRun::new("   01"),
          ]
        },
        size=16,
        color=p => p.text_primary,
        format=@engine.TextFormat::new(letter_spacing=1),
      )
      |> ignore
    },
  )
  d.section(sc, page, "Badge", "A short status or count.", body => {
    let variants : Array[@widgets.ControlVariant] = [Soft, Solid, Outline]
    for variant in variants {
      let row = d.line(sc, body)
      for t in tones {
        let (name, tone) = t
        ui.badge(sc, row, () => name, tone=() => tone, variant~) |> ignore
      }
    }
  })
  d.section(sc, page, "Key caps", "Shortcuts next to what they do.", body => {
    let row = d.line(sc, body)
    for keys in ["⌘K", "Ctrl+Shift+P", "Esc", "↑", "↓"] {
      ui.kbd(sc, row, () => keys) |> ignore
    }
  })
  d.section(sc, page, "Avatar", "Initials on a colour picked by the name.", body => {
    let row = d.line(sc, body)
    for
      name in [
        "Ada Lovelace", "Alan Turing", "Grace Hopper", "李 白", "guest",
      ] {
      ui.avatar(sc, row, () => name) |> ignore
    }
    ui.avatar(sc, row, () => "Ada Lovelace", size_pt=48.0) |> ignore
    let count = sc.signal(3)
    let people = [
      "Ada Lovelace", "Alan Turing", "Grace Hopper", "Edsger Dijkstra", "Barbara Liskov",
      "Tony Hoare", "Donald Knuth",
    ]
    let row = d.line(sc, body)
    ui.avatar_group(sc, row, "Reviewers", () => {
      people.iter().take(count.get()).to_array()
    })
    |> ignore
    ui.button(sc, row, 1101UL, () => "Add", () => {
      count.update(n => (n + 1).min(people.length()))
    })
    |> ignore
    ui.button(sc, row, 1102UL, () => "Remove", () => {
      count.update(n => (n - 1).max(0))
    })
    |> ignore
  })
  d.section(sc, page, "Description list", "Names and values.", body => {
    ui.description_list(sc, body, [
      ("Package", () => "z23cc/nativebit"),
      ("Version", () => "0.2.0-rc.1"),
      (
        "Summary",
        () => {
          "Signals, retained layout and GPU painting for desktop and web apps written in MoonBit. A long value wraps under itself."
        },
      ),
    ])
    |> ignore
  })
  d.section(sc, page, "File paths", "Start, middle and end truncation", body => {
    let path = () => "Documents/Research/Archives/2026/Report.pdf"
    for side in ([Start, Middle, End] : Array[@signal.EllipsisSide]) {
      let name = ui.ellipsized_text(
        sc,
        body,
        path,
        side,
        size=15,
        color=p => p.text_primary,
        layout=@engine.LayoutStyle::default().with_w(Pt(230)),
      )
      ui.driver.physical_scope(sc, name) |> ignore
    }
  })
  d.section(
    sc,
    page,
    "Text marks",
    "Underlines, strikethrough and an inline button",
    body => {
      let samples : Array[@engine.TextLineStyle] = [
        Solid,
        Dotted,
        Dashed,
        Wavy,
        Double,
      ]
      let labels = ["Solid", "Dotted", "Dashed", "Wavy", "Double"]
      let marks = () => {
        let p = ui.palette.get()
        let mut at = 0
        samples.mapi((i, kind) => {
          let end = at + labels[i].length()
          let run = @engine.TextRun::new(at, end)
          at = end + 2
          if i == 2 {
            run.with_strikethrough(kind, thickness=1.5, color=p.text_error)
          } else {
            run.with_underline(kind, thickness=1.5, color=p.accent)
          }
        })
      }
      ui.styled_text(sc, body, () => labels.join("  "), runs=marks, size=16, color=p => {
        p.text_primary
      })
      |> ignore
      let count = sc.signal(0)
      let text = ui.styled_text(
        sc,
        body,
        () => "Press \u{FFFC} to count: " + count.get().to_string(),
        runs=() => {
          [
            @engine.TextRun::inline_box(
              6,
              74,
              ui.metrics.get().control_h() - 10,
              10,
            ),
          ]
        },
        size=16,
        color=p => p.text_primary,
      )
      ui.button(sc, ui.inline_control(sc, text, () => 6), 1199UL, () => "Add", () => {
        count.update(v => v + 1)
      })
      |> ignore
    },
  )
  paragraphs()
  if d.open != "scan" {
    scan_demo(d, sc, page)
  }
}

///|
fn scan_demo(d : Demo, sc : @signal.Scope, page : @signal.NodeHandle) -> Unit {
  let ui = d.ui
  d.section(
    sc,
    page,
    "Find in a scan",
    "Drag to select. Double-click a word or triple-click a line.",
    body => {
      let bar = d.line(sc, body)
      let room = ui.surface(sc, body, layout={
        ..@engine.LayoutStyle::default(),
        pad_t: 22,
        pad_b: 22,
        align_items: Center,
      })
      let sheet = ui.surface(
        sc,
        room,
        layout=@engine.LayoutStyle::default().with_w(Pt(272)).with_h(Pt(244)),
        paint=_ => {
          ..@engine.PaintStyle::default(),
          bg: @nb.Color::rgb(252, 245, 222),
          shadows: [
            @engine.Shadow::new(
              @nb.Color::rgba(0, 0, 0, 65),
              blur_pt=9,
              offset_y_pt=4,
            ),
          ],
        },
      )
      ui.driver
      .surface_ext()
      .bind_transform(sheet, () => {
        ..@engine.TransformStyle::default(),
        rotate: -6,
      })
      let boxes = []
      for
        i, line in [
          "NORTH COAST RAIL", "BOARDING PASS   08:15", "-------------------------",
          "FROM     West Station", "TO       Lake View", "SEAT     12A    CAR 04",
          "-------------------------", "LAKE LINE    /   0724",
        ] {
        let y : Float = 19 + Float::from_int(i) * 26
        let ink = if i == 0 || i == 7 {
          @nb.Color::rgb(17, 99, 88)
        } else {
          @nb.Color::rgb(51, 47, 37)
        }
        let image = ui.text(
          sc,
          sheet,
          () => line,
          format=@engine.TextFormat::new(family=Mono),
          size=15,
          color=_ => ink,
          layout=@engine.LayoutStyle::default().with_absolute(
            top=Pt(y),
            left=Pt(20),
          ),
        )
        ui.driver.set_ax_hidden(image, true) |> ignore
        boxes.push(
          @widgets.PositionedBox::new(
            line,
            @nb.Rect::new(20, y - 1, Float::from_int(line.length()) * 9.03, 20),
            before="\n",
          ),
        )
      }
      let view = ui.positioned_text(
        sc,
        sheet,
        1161UL,
        @widgets.PositionedPage::new(boxes),
      )
      if d.open == "scan" {
        view.region.select({ key: 4UL, offset: 9, }, { key: 4UL, offset: 21, })
        |> ignore
      }
      let find = view.finder
      let query = @signal.TextBuffer::new(sc, initial="Lake")
      sc.effect(() => {
        let text = query.display()
        sc
        .graph()
        .untrack(() => {
          find.find(text, ignore_case=true)
          find.step() |> ignore
        })
      })
      ui.text_input(
        sc,
        bar,
        1162UL,
        query,
        label="Find in a scan",
        show_label=false,
        width=132,
        on_submit=_ => find.step() |> ignore,
      )
      |> ignore
      ui.button(sc, bar, 1163UL, () => "Next", () => find.step() |> ignore)
      |> ignore
      d.note(sc, bar, () => {
        let at = find.current().map_or(0, i => i + 1)
        let n = find.matches().length()
        "\{at} / \{n}"
      })
    },
  )
}
