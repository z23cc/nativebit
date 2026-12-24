///|
fn timeline_page(
  demo : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = demo.ui
  let doc = sc.signal(
    @timeline.Document::new(
      [
        @timeline.Track::new(1UL, "Picture"),
        @timeline.Track::new(2UL, "Titles"),
        @timeline.Track::new(3UL, "Dialogue", locked=true),
        @timeline.Track::new(4UL, "Music", muted=true),
      ],
      [
        @timeline.Clip::new(1UL, 1UL, "Arrival", 0L, 64L),
        @timeline.Clip::new(
          2UL,
          1UL,
          "The bridge",
          80L,
          85L,
          source_in=15L,
          source_length=150L,
        ),
        @timeline.Clip::new(3UL, 1UL, "Departure", 180L, 110L),
        @timeline.Clip::new(4UL, 2UL, "Opening title", 15L, 76L),
        @timeline.Clip::new(5UL, 3UL, "Interview", 50L, 150L),
        @timeline.Clip::new(6UL, 4UL, "Piano", 0L, 310L),
      ],
      length=540L,
      markers=[{ key: 1UL, name: "Cut", frame: 165L, }],
    ) catch {
      _ => abort("invalid demo")
    },
  )
  let head = sc.signal(42L)
  let snap = sc.signal(true)
  let ripple = sc.signal(false)
  let undo : @signal.Signal[@timeline.Edit?] = sc.signal(None)
  demo.section(
    sc,
    page,
    "Timeline",
    "Drag clips or their edges. Shift-click adds to the selection. Drag empty space to select a group.",
    body => {
      let tools = ui.row(sc, body, gap=8)
      ui.checkbox(sc, tools, 305002UL, "Snap", () => snap.get(), () => {
        snap.set(!snap.peek())
      })
      |> ignore
      ui.checkbox(sc, tools, 305003UL, "Ripple", () => ripple.get(), () => {
        ripple.set(!ripple.peek())
      })
      |> ignore
      ui.button(
        sc,
        tools,
        305004UL,
        () => "Undo",
        () => {
          if undo.peek() is Some(edit) {
            try {
              doc.set(doc.peek().apply(edit))
              undo.set(None)
            } catch {
              _ => ()
            }
          }
        },
        enabled=() => undo.get() is Some(_),
      )
      |> ignore
      @timeline.timeline(
        ui,
        sc,
        body,
        305001UL,
        () => doc.get(),
        playhead=() => head.get(),
        on_seek=f => head.set(f),
        on_edit=edit => {
          try {
            doc.set(doc.peek().apply(edit))
            undo.set(Some(edit.inverse()))
            None
          } catch {
            _ => Some("Project changed")
          }
        },
        snapping=() => snap.get(),
        ripple=() => ripple.get(),
        height=210,
      )
      |> ignore
      demo.note(sc, body, () => {
        "Arrows select · Alt + arrows move · [ or ] trims with arrows · Enter exits trim · Tab for playhead · 0 fits"
      })
    },
  )
}
