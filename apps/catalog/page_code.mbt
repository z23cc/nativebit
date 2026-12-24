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
/// The text with these lines replaced by `put`, or without them when `put` is empty.
fn put_lines(text : String, at : @widgets.DiffRange, put : String) -> String {
  let lines = text.split("\n").map(l => l.to_owned()).collect()
  let middle = if put.is_empty() { [] } else { [put] }
  [..lines[:at.first - 1], ..middle, ..lines[at.last:]].join("\n")
}

///|
/// A small field for a few lines, in the place of a comment.
fn Demo::edit_card(
  self : Demo,
  sc : @signal.Scope,
  card : @signal.NodeHandle,
  key : UInt64,
  text : String,
  done : (String?) -> Unit,
) -> Unit {
  let ui = self.ui
  let draft = @signal.TextBuffer::new(sc, initial=text, multiline=true)
  let style = () => {
    ..@engine.TextStyle::default().with_family(Mono),
    font_size_pt: 12.0,
    color: ui.palette.get().text_primary,
  }
  let line = ui.surface(sc, card, layout={
    ..@engine.LayoutStyle::default().with_w(Pct(100.0)),
    direction: Row,
    flex_shrink: 0.0,
  })
  let field = ui.driver
    .mount_text_field(sc, line, key, draft, style=sc.graph().untrack(style), layout={
      ..@engine.LayoutStyle::default().with_w(Pt(0.0)),
      flex_grow: 1.0,
      border_width: 1.0,
      pad_l: 8.0,
      pad_r: 8.0,
      pad_t: 6.0,
      pad_b: 6.0,
    })
    .unwrap()
  field.bind_paint(() => Some(ui.palette.get().input_style().paint(6.0)))
  sc.effect(() => field.scene().set_text_style(field.id(), style()) |> ignore)
  ui.bind_focus_ring(field)
  ui.driver.set_ax_label(field, "Edited lines") |> ignore
  ui.driver.set_ax_role(field, Some(TextArea)) |> ignore
  let row = self.line(sc, card)
  ui.link(sc, row, ui.next_key(), () => "Apply", () => done(Some(draft.text())))
  |> ignore
  ui.link(sc, row, ui.next_key(), () => "Cancel", () => done(None)) |> ignore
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
    "Select code to copy. Press or drag on the line numbers to pick lines, then comment on them, accept or revert only those, or edit the new ones.",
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
      // One edit at a time. It ends when its lines change under it.
      let edit : @signal.Signal[(UInt64, @widgets.DiffRange)?] = sc.signal(None)
      let edit_lines = (at : @widgets.DiffRange) => {
        edit.set(Some((next, at)))
        next += 1UL
        (go.val)(next - 1UL)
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
        if edit.peek() is Some((key, at)) {
          edit.set(
            after
            .follow(at.first - 1, at.last)
            .map(to => (key, { ..at, first: to.0 + 1, last: to.1, })),
          )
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
        overview=true,
        layout=() => if unified.get() { Unified } else { Split },
        soft_wrap=() => true,
        context_lines=2,
        on_change=set_pair,
        open_lines=comment_on,
        comments=() => {
          let places = threads.get().map(t => t.place.get())
          if edit.get() is Some((key, { path, side, last, .. })) {
            places.push({ key, path, side, line: last, })
          }
          places
        },
        comment=(owner, card, key) => {
          if edit.peek() is Some((id, at)) && id == key {
            let lines = pair.peek().1
              .split("\n")
              .map(l => l.to_owned())
              .collect()
            let text = lines[at.first - 1:at.last].join("\n")
            d.edit_card(owner, card, key, text, put => {
              let now = edit.peek()
              edit.set(None)
              if put is Some(put) && now is Some((_, at)) {
                let (a, b) = pair.peek()
                set_pair(a, put_lines(b, at, put))
              }
            })
          }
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
      if d.open == "diff-focus" {
        let mut pending = true
        ui.driver.on_layout(col, _ => {
          guard pending else { return false }
          pending = false
          ui.driver.focus_id(view.left.region.node.id())
        })
        |> ignore
      }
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
      let editable = () => {
        edit.get() is None && view.selected_lines() is Some({ side: After, .. })
      }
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
      ui.link(
        child,
        nav,
        4029UL,
        () => "Edit lines",
        () => if view.selected_lines() is Some(at) { edit_lines(at) },
        enabled=editable,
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
  let only_warnings = sc.signal(false)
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
      let tools = ui.row(sc, body, gap=12.0)
      ui.checkbox(
        sc,
        tools,
        4032UL,
        "Warnings only",
        () => only_warnings.get(),
        () => only_warnings.set(!only_warnings.peek()),
      )
      |> ignore
      ui.button(sc, tools, 4033UL, () => "Clear", () => buffer.clear())
      |> ignore
      ui.log_view(
        sc,
        body,
        4031UL,
        buffer,
        viewport_h=222.0,
        line_numbers=true,
        include_line=line => {
          !only_warnings.get() || line.text.has_prefix("WARN")
        },
        filter=() => search.display(),
        soft_wrap=() => true,
      )
      |> ignore
    },
  )
  d.section(
    sc,
    page,
    "Terminal output",
    "Type at the prompt to echo text. Ctrl+Tab leaves the terminal.",
    body => {
      let term = @terminal.Terminal::new(7, 64, scrollback=40)
      for _ in 0..<3 {
        term.feed(
          b"\x1b[36m$\x1b[0m moon check\r\n\x1b[32mOK\x1b[0m  No warnings\r\n",
        )
      }
      term.feed(
        b"\x1b[36m$\x1b[0m moon test\r\n  \x1b[2mRunning tests...\x1b[0m\r\x1b[2K\x1b[32mPASS\x1b[0m  parser\r\n\x1b[32mPASS\x1b[0m  layout\r\n\x1b[32mPASS\x1b[0m  widgets\r\n\x1b[1;32m3 passed\x1b[0m  0 failed",
      )
      term.feed(b"\r\n\x1b[36m$\x1b[0m ")
      let editor = sc.signal(false)
      let toggle = () => {
        editor.set(!editor.peek())
        if editor.peek() {
          term.feed(
            @utf8.encode(
              "\u001b[?1049h\u001b[H\u001b[1;36m  NOTES.md\u001b[0m\r\n\r\n  周四计划\r\n  - 检查日志\r\n  - 运行测试\r\n\r\n\u001b[7m NORMAL  3:3  \u001b[0m\u001b[3;3H",
            ),
          )
        } else {
          term.feed(b"\x1b[?1049l")
        }
      }
      if d.open == "terminal-editor" {
        toggle()
      }
      let view = ui.terminal_input(
        sc,
        body,
        4034UL,
        term,
        viewport_h=154.0,
        on_input=bytes => {
          if editor.peek() {
            if bytes == b"\x1b" {
              toggle()
            } else if bytes == b"\x1b[A" || bytes == b"\x1b[B" {
              term.feed(bytes)
            }
          } else if bytes == b"\r" {
            term.feed(b"\r\n$ ")
          } else if bytes == b"\x7f" {
            term.feed(b"\x08 \x08")
          } else if !bytes.iter().any(b => b == b'\x1b') {
            term.feed(bytes)
          }
        },
        on_resize=(_, _) => (),
        palette=@widgets.AnsiPalette::new(indexed=[
          @nb.Color::rgb(24, 27, 35),
          @nb.Color::rgb(185, 38, 64),
          @nb.Color::rgb(20, 142, 89),
        ]),
      )
      if d.open == "terminal-selection" {
        let key = term.first_key() + (term.length() - 3).to_uint64()
        view.pane.region.select({ key, offset: 0, }, { key, offset: 13, })
        |> ignore
      }
      ui.button(
        sc,
        body,
        4035UL,
        () => if editor.get() { "Back to shell" } else { "Open editor" },
        toggle,
      )
      |> ignore
    },
  )
}
