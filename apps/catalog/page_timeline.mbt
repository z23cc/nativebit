///|
fn timeline_page(
  demo : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = demo.ui
  let dense = demo.open == "dense"
  let mut next = 1000UL
  let doc = sc.signal(
    @timeline.Document::new(
      [
        @timeline.Track::new(1UL, "Picture", height=72),
        @timeline.Track::new(
          2UL,
          "Titles",
          height=52,
          color=Custom(@nb.Color::rgb(162, 83, 224)),
        ),
        @timeline.Track::new(
          3UL,
          "Dialogue",
          height=60,
          color=Semantic(Success),
          locked=true,
        ),
        @timeline.Track::new(
          4UL,
          "Music",
          height=52,
          color=Semantic(Warning),
          muted=true,
        ),
      ],
      if dense {
        Array::makei(200, i => {
          @timeline.Clip::new(
            i.to_uint64() + 1UL,
            (i / 50 + 1).to_uint64(),
            "Shot",
            (i % 50).to_int64() * 300L,
            270L,
          )
        })
      } else {
        [
          @timeline.Clip::new(1UL, 1UL, "Arrival", 0L, 50L),
          @timeline.Clip::new(
            2UL,
            1UL,
            "The bridge",
            54L,
            62L,
            source_in=15L,
            source_length=150L,
          ),
          @timeline.Clip::new(
            3UL,
            1UL,
            "Harbor",
            135L,
            50L,
            color=Custom(@nb.Color::rgb(12, 161, 192)),
          ),
          @timeline.Clip::new(4UL, 1UL, "Departure", 185L, 70L),
          @timeline.Clip::new(5UL, 2UL, "Prologue", 9L, 44L),
          @timeline.Clip::new(6UL, 2UL, "Lower third", 88L, 61L),
          @timeline.Clip::new(7UL, 2UL, "Credits", 204L, 46L),
          @timeline.Clip::new(8UL, 3UL, "Interview", 0L, 71L),
          @timeline.Clip::new(9UL, 3UL, "Voiceover", 80L, 83L),
          @timeline.Clip::new(10UL, 3UL, "Ambience", 172L, 83L),
          @timeline.Clip::new(11UL, 4UL, "Opening", 0L, 59L),
          @timeline.Clip::new(12UL, 4UL, "Piano", 63L, 100L),
          @timeline.Clip::new(13UL, 4UL, "Finale", 180L, 75L),
        ]
      },
      length=320L,
      markers=if dense {
        []
      } else {
        [
          { key: 1UL, name: "Intro", frame: 9L, },
          { key: 2UL, name: "Bridge", frame: 135L, },
          { key: 3UL, name: "Outro", frame: 204L, },
        ]
      },
    ) catch {
      _ => abort("invalid demo")
    },
  )
  let head = sc.signal(48L)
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
      let picks = sc.signal(
        if dense {
          Array::makei(200, i => i.to_uint64() + 1UL)
        } else if demo.open == "selection" {
          [2UL, 6UL]
        } else {
          []
        },
      )
      @timeline.timeline(
        ui,
        sc,
        body,
        305001UL,
        () => doc.get(),
        selection=() => picks.get(),
        on_selection=ks => picks.set(ks),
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
        height=308,
        scale=if dense { 0.038 } else { 2.5 },
        new_key=() => {
          next += 1UL
          next
        },
      )
      |> ignore
      demo.note(sc, body, () => {
        "Arrows select · Alt + arrows move · [ or ] trims with arrows · Enter exits trim · Tab for playhead · 0 fits"
      })
    },
  )
}
