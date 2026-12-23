///|
fn labels_page(d : Demo, sc : @signal.Scope, page : @signal.NodeHandle) -> Unit {
  let ui = d.ui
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
        pad_l: 8,
        pad_t: 6,
        pad_b: 6,
      })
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
}
