///|
fn feedback_page(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = d.ui
  d.section(
    sc,
    page,
    "Team seats",
    "Try adding a member when all three seats are taken.",
    body => {
      let used = sc.signal(3)
      let full = sc.signal(false)
      let meter = ui.surface(
        sc,
        body,
        layout={
          ..@engine.LayoutStyle::default(),
          pad_t: 12,
          pad_b: 12,
          pad_l: 14,
          pad_r: 14,
          gap: 8,
        },
        paint=_ => {
          ..@engine.PaintStyle::default(),
          bg: @nb.Color::transparent(),
          radius: @nb.Corners::all(10),
        },
      )
      d.note(sc, meter, () => "\{used.get()} of 3 seats in use")
      ui.progress(
        sc,
        meter,
        1360UL,
        "Seats",
        () => Float::from_int(used.get()) / 3,
        layout=s => s.with_w(Auto),
      )
      |> ignore
      let pulse = ui.driver.surface_ext().motion_value(sc, 0)
      if pulse is Some(v) {
        let red = @nb.Color::rgba(234, 70, 55, 60)
        v.bind(meter, TranslateX, gain=5) |> ignore
        v.bind_color(meter, Bg, [
          (-1, red, Linear),
          (0, @nb.Color::transparent(), Out),
          (1, red, In),
        ])
        |> ignore
      }
      let row = d.line(sc, body)
      let add = () => {
        if used.peek() == 3 {
          full.set(true)
          if pulse is Some(v) {
            let stops : Array[(Int32, Double, @engine.Ease)] = [
              (60, 1, Out),
              (150, -1, InOut),
              (220, 0, In),
            ]
            v.jump(0) |> ignore
            v.frames(stops, plays=2, alternate=true) |> ignore
          }
        } else {
          used.update(n => n + 1)
        }
      }
      let remove = () => {
        full.set(false)
        used.update(n => n - 1)
        if pulse is Some(v) {
          v.jump(0) |> ignore
        }
      }
      ui.button(sc, row, 1361UL, () => "Add member", add, primary=true)
      |> ignore
      ui.button(sc, row, 1362UL, () => "Remove", remove, enabled=() => {
        used.get() > 0
      })
      |> ignore
      d.note(sc, body, () => {
        if full.get() {
          "Limit reached. Remove a member first."
        } else {
          "Available seats · \{3-used.get()}"
        }
      })
    },
  )
  d.section(
    sc,
    page,
    "Progress",
    "Show an estimate to try the actions below.",
    body => {
      let motion = ui.driver.surface_ext()
      let busy = sc.signal(true)
      let unknown = () => busy.get()
      let value = () => (0.64 : Float)
      ui.progress(
        sc,
        body,
        1350UL,
        "Upload",
        value,
        indeterminate=unknown,
        layout=s => s.with_w(Auto),
        motion~,
      )
      |> ignore
      let row = d.line(sc, body)
      ui.progress_circle(
        sc,
        row,
        1351UL,
        "Upload",
        value,
        indeterminate=unknown,
        motion~,
        text=() => if busy.get() { "…" } else { "64%" },
      )
      |> ignore
      ui.progress_circle(sc, row, 1352UL, "Download", value, text=() => "64%")
      |> ignore
      ui.spinner(sc, row, label="Refreshing", size_pt=28, motion~) |> ignore
      let actions = d.line(sc, body)
      let submit = () => busy.set(true)
      ui.busy_button(
        sc,
        actions,
        1353UL,
        () => "Save",
        unknown,
        submit,
        primary=true,
        motion~,
      )
      |> ignore
      ui.busy_button(
        sc,
        actions,
        1355UL,
        () => "Sync",
        unknown,
        submit,
        motion~,
      )
      |> ignore
      ui.busy_button(
        sc,
        actions,
        1356UL,
        () => "Delete",
        unknown,
        submit,
        variant=Solid,
        tone=Danger,
        motion~,
      )
      |> ignore
      ui.button(
        sc,
        d.line(sc, body),
        1354UL,
        () => if busy.get() { "Show estimate" } else { "Hide estimate" },
        () => busy.set(!busy.get()),
      )
      |> ignore
    },
  )
  let answer = sc.signal("No answer yet")
  d.section(sc, page, "Callout", "A note in the page.", body => {
    let tones : Array[(String, String, @widgets.Tone)] = [
      ("New version", "0.2.0 is ready to install.", Info),
      ("Saved", "All files are on disk.", Success),
      ("Low disk space", "Less than 1 GB is left on this volume.", Warning),
      ("Build failed", "2 errors in apps/studio.", Danger),
    ]
    for t in tones {
      let (title, text, tone) = t
      ui.callout(sc, body, () => title, text=() => text, tone~) |> ignore
    }
    let shown = sc.signal(true)
    @signal.show_in(sc, body, () => shown.get(), s => {
      let host = ui.new_box(s, 0UL, layout={
        ..@engine.LayoutStyle::default(),
        direction: Column,
        flex_shrink: 0.0,
      })
      ui.callout(
        s,
        host,
        () => "Tip",
        text=() => "This one can be dismissed.",
        tone=Accent,
        on_dismiss=() => shown.set(false),
        build=b => {
          ui.link(s, b, 1301UL, () => "Show me", () => {
            answer.set("Tip followed")
          })
          |> ignore
        },
      )
      |> ignore
      host
    })
  })
  let two = sc.signal(false)
  let three = sc.signal(false)
  d.section(
    sc,
    page,
    "Alert dialog",
    "A question that must be answered. Escape cancels.",
    body => {
      let row = d.line(sc, body)
      ui.button(
        sc,
        row,
        1311UL,
        () => "Delete file…",
        () => two.set(true),
        variant=Soft,
        tone=Danger,
      )
      |> ignore
      ui.button(sc, row, 1312UL, () => "Close with changes…", () => {
        three.set(true)
      })
      |> ignore
      d.note(sc, body, () => answer.get())
    },
  )
  ui.alert_dialog(
    sc,
    1320UL,
    () => two.get(),
    "Delete the file?",
    () => {
      "“notes.txt” will be removed from this Mac. This cannot be undone."
    },
    [
      @widgets.AlertAction::new(1321UL, "Delete", role=Destructive),
      @widgets.AlertAction::new(1322UL, "Cancel", role=Cancel),
    ],
    key => {
      two.set(false)
      answer.set(if key == 1321UL { "Deleted" } else { "Kept" })
    },
  )
  |> ignore
  ui.alert_dialog(
    sc,
    1330UL,
    () => three.get(),
    "Save your changes?",
    () => "The document has changes that are not on disk.",
    [
      @widgets.AlertAction::new(1331UL, "Save"),
      @widgets.AlertAction::new(1332UL, "Discard", role=Destructive),
      @widgets.AlertAction::new(1333UL, "Cancel", role=Cancel),
    ],
    key => {
      three.set(false)
      answer.set(
        match key {
          1331UL => "Saved"
          1332UL => "Discarded"
          _ => "Kept editing"
        },
      )
    },
  )
  |> ignore
  d.section(sc, page, "Skeleton", "Blocks the size of what is loading.", body => {
    let motion = ui.driver.surface_ext()
    let row = d.line(sc, body)
    ui.skeleton(sc, row, height_pt=40.0, width_pt=40.0, round=true, motion~)
    |> ignore
    let lines = ui.column(sc, row, gap=8.0)
    ui.skeleton(sc, lines, height_pt=12.0, width_pt=220.0, motion~) |> ignore
    ui.skeleton(sc, lines, height_pt=12.0, width_pt=160.0, motion~) |> ignore
  })
  d.section(sc, page, "Empty state", "What an empty list shows.", body => {
    ui.empty_state(
      sc,
      body,
      () => "No projects yet",
      text=() => "Projects you open appear here.",
      build=b => {
        ui.button(
          sc,
          b,
          1341UL,
          () => "Open project",
          () => answer.set("Project opened"),
          primary=true,
        )
        |> ignore
      },
    )
    |> ignore
  })
}
