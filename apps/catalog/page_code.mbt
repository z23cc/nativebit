///|
/// The app's own threads. The diff view knows only where they are.
priv struct ReviewThread {
  key : UInt64
  place : @signal.Signal[@widgets.DiffComment]
  notes : @signal.Signal[Array[String]]
  resolved : @signal.Signal[Bool]
}

///|
fn review_thread(
  sc : @signal.Scope,
  key : UInt64,
  at : @widgets.DiffRange,
  notes : Array[String],
) -> ReviewThread {
  {
    key,
    place: sc.signal({ key, path: at.path, side: at.side, line: at.last, }),
    notes: sc.signal(notes),
    resolved: sc.signal(false),
  }
}

///|
fn Demo::review_card(
  self : Demo,
  sc : @signal.Scope,
  card : @signal.NodeHandle,
  thread : ReviewThread,
  delete : () -> Unit,
) -> Unit {
  let ui = self.ui
  let link = (scope, row, label, press : () -> Unit) => {
    ui.link(scope, row, ui.next_key(), () => label, press) |> ignore
  }
  @signal.show_in(sc, card, () => thread.resolved.get(), scope => {
    let row = ui.new_box(scope, ui.next_key(), layout={
      ..@engine.LayoutStyle::default(),
      direction: Row,
      align_items: Center,
      flex_shrink: 0.0,
      gap: 8.0,
    })
    ui.badge(scope, row, () => "Resolved", tone=() => Success) |> ignore
    link(scope, row, "Open again", () => thread.resolved.set(false))
    row
  })
  @signal.show_in(sc, card, () => !thread.resolved.get(), scope => {
    let body = ui.new_box(scope, ui.next_key(), layout={
      ..@engine.LayoutStyle::default(),
      direction: Column,
      flex_shrink: 0.0,
      gap: 6.0,
    })
    @signal.for_each_in(
      scope,
      body,
      () => Array::makei(thread.notes.get().length(), i => i.to_uint64()),
      (one, i) => {
        let note = ui.new_box(one, i, layout={
          ..@engine.LayoutStyle::default(),
          direction: Column,
          flex_shrink: 0.0,
        })
        ui.text(
          one,
          note,
          () => thread.notes.get().get(i.to_int()).unwrap_or(""),
          size=13.0,
          color=p => p.text_primary,
          wrap=true,
        )
        |> ignore
        note
      },
    )
    let draft = @signal.TextBuffer::new(scope)
    let send = () => {
      if !draft.text().is_empty() {
        thread.notes.set([..thread.notes.peek(), draft.text()])
        draft.set_text("") |> ignore
      }
    }
    ui.text_input(
      scope,
      body,
      ui.next_key(),
      draft,
      label="Comment",
      show_label=false,
      on_submit=_ => send(),
    )
    |> ignore
    let row = self.line(scope, body)
    link(scope, row, "Send", send)
    link(scope, row, "Resolve", () => thread.resolved.set(true))
    link(scope, row, "Delete", delete)
    body
  })
}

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
    "Select code to copy. Press or drag on the line numbers to pick lines, then comment on them, or accept or revert only those.",
    body => {
      let bar = d.line(sc, body)
      let reset = Ref(() => ())
      ui.checkbox(sc, bar, 4020UL, "Unified", () => unified.get(), () => {
        unified.set(!unified.peek())
      })
      |> ignore
      ui.button(sc, bar, 4021UL, () => "Reset", () => (reset.val)()) |> ignore
      let child = sc
      let col = ui.surface(sc, body, layout={
        ..@engine.LayoutStyle::default(),
        direction: Column,
        flex_shrink: 0.0,
        gap: 8.0,
      })
      let nav = d.line(child, col)
      let threads = sc.signal([
        review_thread(
          sc,
          4040UL,
          { path: "config.mbt", side: After, first: 3, last: 3, },
          ["Is 30 seconds enough for a cold start?"],
        ),
      ])
      let mut next = 4041UL
      let go : Ref[(UInt64) -> Unit] = Ref(_ => ())
      sc.on_cleanup(() => go.val = _ => ())
      let comment_on = (at : @widgets.DiffRange) => {
        threads.set([..threads.peek(), review_thread(sc, next, at, [])])
        let key = next
        next += 1UL
        (go.val)(key)
      }
      // A thread goes where its line goes. On line 0 it is lost, and the page says so.
      let set_pair = (a : String, b : String) => {
        let before = @diff.compare(pair.peek().0, a)
        let after = @diff.compare(pair.peek().1, b)
        for t in threads.peek() {
          let at = t.place.peek()
          let d = if at.side is Before { before } else { after }
          let line = d.follow(at.line - 1, at.line).map_or(0, to => to.1)
          t.place.set({ ..at, line, })
        }
        pair.set((a, b))
      }
      reset.val = () => set_pair(old, new)
      let view = ui.diff_view(
        child,
        col,
        4022UL,
        () => Texts(pair.get().0, pair.get().1),
        name="config.mbt",
        viewport_h=374.0,
        layout=() => if unified.get() { Unified } else { Split },
        soft_wrap=() => true,
        context_lines=2,
        on_change=set_pair,
        open_lines=comment_on,
        comments=() => threads.get().map(t => t.place.get()),
        comment=(owner, card, key) => {
          if threads.peek().iter().find_first(t => t.key == key) is Some(t) {
            d.review_card(owner, card, t, () => {
              threads.set(threads.peek().filter(t => t.key != key))
            })
          }
        },
        actions=(owner, row, h) => {
          ui.link(
            owner,
            row,
            ui.next_key(),
            () => "Accept",
            h.accept,
            embedded=true,
          )
          |> ignore
          ui.link(
            owner,
            row,
            ui.next_key(),
            () => "Revert",
            h.revert,
            embedded=true,
          )
          |> ignore
        },
        highlight=line => {
          match line.text.find(":") {
            Some(i) => [@engine.TextRun::colored(0, i, ui.palette.get().info)]
            None => []
          }
        },
      )
      go.val = key => view.go_to_comment(key, focus=true) |> ignore
      ui.link(child, nav, 4023UL, () => "↑ Previous", () => {
        view.previous_change()
      })
      |> ignore
      ui.link(child, nav, 4024UL, () => "↓ Next", () => view.next_change())
      |> ignore
      ui.link(child, nav, 4025UL, () => "Next comment", () => {
        view.next_comment()
      })
      |> ignore
      let picked = () => view.selected_lines() is Some(_)
      ui.link(
        child,
        nav,
        4026UL,
        () => "Comment",
        () => if view.selected_lines() is Some(at) { comment_on(at) },
        enabled=picked,
      )
      |> ignore
      ui.link(
        child,
        nav,
        4027UL,
        () => "Accept lines",
        () => view.accept_lines(),
        enabled=picked,
      )
      |> ignore
      ui.link(
        child,
        nav,
        4028UL,
        () => "Revert lines",
        () => view.revert_lines(),
        enabled=picked,
      )
      |> ignore
      d.note(child, col, () => {
        let lost = view.lost_comments().length()
        match view.selected_lines() {
          _ if lost > 0 => "Comments that lost their line: \{lost}"
          Some({ side, first, last, .. }) =>
            (if side is Before { "Before" } else { "After" }) +
            (if first == last {
              ": line \{first}"
            } else {
              ": lines \{first} to \{last}"
            }) +
            ". Press Enter to comment."
          None => "No lines selected."
        }
      })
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
        soft_wrap=() => true,
      )
      |> ignore
    },
  )
}
