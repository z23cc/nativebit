///|
fn system_page(d : Demo, sc : @signal.Scope, page : @signal.NodeHandle) -> Unit {
  let last = sc.signal("Choose an action")
  let links = @links.fake((verb, value) => last.set("\{verb} · \{value}"))
  let file = "/demo/notes.txt"
  d.section(
    sc,
    page,
    "System services",
    "Simulation only. Files stay untouched.",
    body => {
      let row = d.line(sc, body)
      d.ui.button(sc, row, 31301UL, () => "Open URL", () => {
        (links.open_url.call)(@links.Url::new("https://example.org"), _ => ())
        |> ignore
      })
      |> ignore
      d.ui.button(sc, row, 31302UL, () => "Open file", () => {
        (links.open.call)(file, _ => ()) |> ignore
      })
      |> ignore
      let files = d.line(sc, body)
      d.ui.button(sc, files, 31303UL, () => "Reveal", () => {
        (links.reveal.call)(file, _ => ()) |> ignore
      })
      |> ignore
      d.ui.button(sc, files, 31304UL, () => "Trash", () => {
        (links.trash.call)(file, _ => ()) |> ignore
      })
      |> ignore
      d.note(sc, body, () => last.get())
    },
  )
  let state = sc.signal("Permission not requested")
  let notes = @notify.fake(Undecided, (_, _) => ())
  let marks = @indicators.fake((_, _) => ())
  sc.on_cleanup(notes.close)
  sc.on_cleanup(marks.close)
  d.section(
    sc,
    page,
    "Notifications",
    "Simulated permission and app indicators.",
    body => {
      let row = d.line(sc, body)
      d.ui.button(sc, row, 31305UL, () => "Allow", () => {
        (notes.permission.call)(Request, _ => state.set("Permission granted"))
        |> ignore
      })
      |> ignore
      d.ui.button(sc, row, 31306UL, () => "Notify", () => {
        (notes.show.call)(
          {
            id: "demo",
            title: "Sync",
            body: "Ready",
            actions: [Button("view", "View")],
          },
          r => {
            state.set(
              if r is Ok(Granted) {
                "Notice sent"
              } else {
                "Allow first"
              },
            )
          },
        )
        |> ignore
      })
      |> ignore
      d.ui.button(sc, row, 31307UL, () => "Update app", () => {
        (marks.badge.call)(3, _ => ()) |> ignore
        (marks.progress.call)(Some(50), _ => {
          state.set("Badge 3 · Progress 50%")
        })
        |> ignore
      })
      |> ignore
      d.note(sc, body, () => state.get())
    },
  )
}
