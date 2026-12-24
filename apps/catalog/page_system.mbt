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
}
