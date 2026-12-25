///|
fn buttons_page(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = d.ui
  let last = sc.signal("Nothing pressed yet")
  let say = (text : String) => () => last.set(text)
  d.section(sc, page, "Button", "Surfaces and tones of one control.", body => {
    let row = d.line(sc, body)
    let variants : Array[(UInt64, String, @widgets.ControlVariant)] = [
      (1001UL, "Outline", Outline),
      (1002UL, "Solid", Solid),
      (1003UL, "Soft", Soft),
      (1004UL, "Ghost", Ghost),
    ]
    for v in variants {
      let (key, name, variant) = v
      ui.button(sc, row, key, () => name, say(name), variant~) |> ignore
    }
    ui.button(sc, row, 1005UL, () => "Disabled", say("Disabled"), enabled=() => {
      false
    })
    |> ignore
    ui.custom_button(
      sc,
      row,
      1006UL,
      () => "Starred",
      say("Custom"),
      (s, parent, st) => {
        ui.text(s, parent, () => "★", size=14.0, color=_ => (st.foreground)())
        |> ignore
        ui.text(s, parent, () => "Custom", size=14.0, color=_ => {
          (st.foreground)()
        })
        |> ignore
      },
      variant=Soft,
      tone=Warning,
    )
    |> ignore
    let row = d.line(sc, body)
    let tones : Array[(UInt64, String, @widgets.Tone)] = [
      (1011UL, "Success", Success),
      (1012UL, "Warning", Warning),
      (1013UL, "Danger", Danger),
      (1014UL, "Info", Info),
      (1015UL, "Neutral", Neutral),
    ]
    for t in tones {
      let (key, name, tone) = t
      ui.button(sc, row, key, () => name, say(name), variant=Solid, tone~)
      |> ignore
    }
    let row = d.line(sc, body)
    for t in tones {
      let (key, name, tone) = t
      ui.button(sc, row, key + 10UL, () => name, say(name), variant=Soft, tone~)
      |> ignore
    }
    d.note(sc, body, () => last.get())
  })
  d.section(
    sc,
    page,
    "Toggle",
    "A button that stays on. In a group, Left and Right move without changing any.",
    body => {
      let marks : @signal.Signal[Array[UInt64]] = sc.signal([1031UL])
      let flip = (key : UInt64) => {
        marks.update(on => @widgets.accordion_toggle(on, key, multiple=true))
      }
      let row = d.line(sc, body)
      ui.toggle_group(
        sc,
        row,
        1030UL,
        "Text style",
        [
          @widgets.Choice::new(1031UL, "Bold"),
          @widgets.Choice::new(1032UL, "Italic"),
          @widgets.Choice::new(1033UL, "Underline"),
          @widgets.Choice::new(1034UL, "Strikethrough", disabled=true),
        ],
        k => marks.get().contains(k),
        flip,
        texts=["B", "I", "U", "S"],
      )
      |> ignore
      let starred = sc.signal(false)
      ui.toggle(
        sc,
        row,
        1035UL,
        "Star this page",
        () => starred.get(),
        () => starred.update(v => !v),
        text="★ Star",
      )
      |> ignore
      d.note(sc, body, () => "Text styles on: \{marks.get().length()}")
    },
  )
  d.section(
    sc,
    page,
    "Link and copy",
    "Text that goes somewhere, and a copy that reports back.",
    body => {
      let row = d.line(sc, body)
      ui.link(sc, row, 1041UL, () => "Read the docs", say("Opened the docs"))
      |> ignore
      ui.link(sc, row, 1042UL, () => "Not available", say(""), enabled=() => {
        false
      })
      |> ignore
      ui.copy_button(sc, row, 1043UL, () => "moon add z23cc/nativebit")
      |> ignore
    },
  )
}
