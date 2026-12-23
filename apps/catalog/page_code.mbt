///|
fn diff_page(d : Demo, sc : @signal.Scope, page : @signal.NodeHandle) -> Unit {
  let ui = d.ui
  let middle = "\n  retries: 3,\n  region: \"west\",\n  port: 443,\n  codec: \"json\",\n  keep_alive: true,\n  verify: true,\n  trace: false,\n  cache: true,\n  version: 2,\n"
  let old = "let config = {\n  host: \"staging\",\n  timeout: 15," +
    middle +
    "  workers: 2,\n}\n"
  let new = "let config = {\n  host: \"release\",\n  timeout: 30," +
    middle +
    "  workers: 8,\n  queue: \"fast\",\n}\n"
  let pair = sc.signal((old, new))
  let unified = sc.signal(false)
  let narrow = sc.memo(() => ui.is_compact(700.0))
  sc.effect(() => unified.set(narrow.get()))
  d.section(
    sc,
    page,
    "Review changes",
    "Select code to copy. Accept or revert each change independently.",
    body => {
      let bar = d.line(sc, body)
      ui.checkbox(sc, bar, 4020UL, "Unified", () => unified.get(), () => {
        unified.set(!unified.peek())
      })
      |> ignore
      ui.button(sc, bar, 4021UL, () => "Reset", () => pair.set((old, new)))
      |> ignore
      let slot = ui.surface(sc, body, layout={
        ..@engine.LayoutStyle::default(),
        direction: Column,
        flex_shrink: 0.0,
      })
      @signal.for_each_in(
        sc,
        slot,
        () => [if unified.get() { 1UL } else { 2UL }],
        (child, id) => {
          let col = ui.new_box(child, ui.next_key(), layout={
            ..@engine.LayoutStyle::default(),
            direction: Column,
            flex_shrink: 0.0,
            gap: 8.0,
          })
          let nav = d.line(child, col)
          let view = ui.diff_view(
            child,
            col,
            4022UL,
            () => Texts(pair.get().0, pair.get().1),
            name="config.mbt",
            viewport_h=510.0,
            layout=if id == 1UL { Unified } else { Split },
            soft_wrap=true,
            context_lines=2,
            on_change=(a, b) => pair.set((a, b)),
            actions=(owner, row, h) => {
              ui.link(owner, row, ui.next_key(), () => "Accept", h.accept)
              |> ignore
              ui.link(owner, row, ui.next_key(), () => "Revert", h.revert)
              |> ignore
            },
            highlight=text => {
              match text.find(":") {
                Some(i) =>
                  [@engine.TextRun::colored(0, i, ui.palette.get().info)]
                None => []
              }
            },
          )
          ui.link(child, nav, 4023UL, () => "↑ Previous", () => {
            view.previous_change()
          })
          |> ignore
          ui.link(child, nav, 4024UL, () => "↓ Next", () => view.next_change())
          |> ignore
          col
        },
      )
    },
  )
}

///|
fn log_page(d : Demo, sc : @signal.Scope, page : @signal.NodeHandle) -> Unit {
  let ui = d.ui
  let buffer = @terminal.LogBuffer::new(line_limit=500)
  let search = @signal.TextBuffer::new(sc)
  let samples = [
    "\u001b[1;36mBUILD\u001b[0m  Compiling core", "\u001b[32mPASS \u001b[0m  Model tests",
    "\u001b[32mPASS \u001b[0m  Layout tests", "\u001b[33mWARN \u001b[0m  Retry in 2s",
    "\u001b[34mFETCH\u001b[0m  Cache ready", "\u001b[35mTRACE\u001b[0m  \u001b[3mRestored state\u001b[0m",
    "\u001b[1;32mDONE \u001b[0m  \u001b[4mReport saved\u001b[0m", "\u001b[2m─────  Waiting for edits\u001b[0m",
  ]
  let mut n = 0
  let append = () => {
    buffer.append_text(samples[n % samples.length()] + "\n")
    n += 1
  }
  for _ in 0..<24 {
    append()
  }
  let timer : Ref[@signal.Timer?] = Ref(None)
  let stream = ui.driver.timer(sc, () => {
    append()
    if timer.val is Some(t) {
      t.start(750)
    }
  })
  timer.val = Some(stream)
  sc.on_cleanup(() => timer.val = None)
  stream.start(750)
  d.section(
    sc,
    page,
    "Build stream",
    "Scroll up to pause following. Filter by a word such as PASS.",
    body => {
      ui.text_input(sc, body, 4030UL, search, label="Filter", width=192.0)
      |> ignore
      ui.log_view(
        sc,
        body,
        4031UL,
        buffer,
        viewport_h=420.0,
        line_numbers=true,
        filter=() => search.display(),
        soft_wrap=true,
      )
      |> ignore
    },
  )
}
