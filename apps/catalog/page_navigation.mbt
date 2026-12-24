///|
fn navigation_page(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  d.section(sc, page, "Vertical tabs", "Use Up and Down to change sections.", body => {
    let chosen = sc.signal(202901UL)
    let panel = d.ui.tabs(
      sc,
      body,
      202900UL,
      "Settings",
      [
        @widgets.Choice::new(202901UL, "Profile"),
        @widgets.Choice::new(202902UL, "PIN"),
        @widgets.Choice::new(202903UL, "Notifications"),
      ],
      () => chosen.get(),
      k => chosen.set(k),
      vertical=true,
    )
    d.ui.text(
      sc,
      panel,
      () => {
        if chosen.get() == 202901UL {
          "Name and photo"
        } else if chosen.get() == 202903UL {
          "Email alerts"
        } else {
          "Change PIN"
        }
      },
      size=14.0,
      color=p => p.text_primary,
    )
    |> ignore
  })
  toolbar_section(d, sc, page)
  path_section(d, sc, page)
  strip_section(d, sc, page)
  nav_section(d, sc, page)
  carousel_section(d, sc, page)
  bars_section(d, sc, page)
}

///|
/// A box with a border that stands for a window or a pane.
fn Demo::pane(
  self : Demo,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  height? : Float,
) -> @signal.NodeHandle {
  let base = match height {
    Some(h) => @engine.LayoutStyle::default().with_h(Pt(h))
    None => @engine.LayoutStyle::default()
  }
  self.ui.surface(
    sc,
    parent,
    layout={
      ..base,
      direction: Column,
      flex_shrink: 0.0,
      border_width: 1.0,
      overflow: Clip,
    },
    paint=p => {
      ..@engine.PaintStyle::default(),
      bg: p.bg_surface,
      border_color: p.border,
    },
  )
}

///|
fn toolbar_section(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = d.ui
  d.section(
    sc,
    page,
    "Toolbar",
    "What does not fit goes into a menu. One Tab stop, arrows inside.",
    body => {
      let last = sc.signal("Nothing pressed yet")
      let marks : @signal.Signal[Array[String]] = sc.signal(["Bold"])
      let item = (key : UInt64, label : String, glyph : String) => {
        @widgets.ToolbarItem::new(key, label, () => last.set(label), glyph~)
      }
      let mark = (key : UInt64, label : String, glyph : String) => {
        @widgets.ToolbarItem::new(
          key,
          label,
          () => {
            let on = marks.peek()
            marks.set(
              if on.contains(label) {
                on.filter(m => m != label)
              } else {
                [..on, label]
              },
            )
          },
          glyph~,
          checked=() => marks.get().contains(label),
        )
      }
      ui.toolbar(sc, body, 4100UL, "Text", [
        [
          item(4101UL, "Undo", ""),
          @widgets.ToolbarItem::new(4102UL, "Redo", () => (), enabled=() => {
            false
          }),
        ],
        [
          mark(4103UL, "Bold", "B"),
          mark(4104UL, "Italic", "I"),
          mark(4105UL, "Underline", "U"),
        ],
        [
          item(4106UL, "Insert link", ""),
          item(4107UL, "Insert table", ""),
          item(4108UL, "Comment", ""),
        ],
      ])
      |> ignore
      d.note(sc, body, () => last.get())
    },
  )
}

///|
fn path_section(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = d.ui
  d.section(
    sc,
    page,
    "Breadcrumb and pagination",
    "The middle of a long path folds into a menu.",
    body => {
      let names = [
        "Home", "Projects", "NativeBit", "Packages", "Widgets", "Navigation",
      ]
      let depth = sc.signal(names.length())
      ui.breadcrumb(
        sc,
        body,
        4200UL,
        () => {
          Array::makei(depth.get(), i => {
            @widgets.Choice::new(i.to_uint64() + 1UL, names[i])
          })
        },
        key => depth.set(key.to_int()),
      )
      |> ignore
      let row = d.line(sc, body)
      ui.button(
        sc,
        row,
        4201UL,
        () => "Go back to the end",
        () => depth.set(names.length()),
        enabled=() => depth.get() < names.length(),
      )
      |> ignore
      let at = sc.signal(6)
      ui.pagination(sc, body, 4210UL, "Results", () => at.get(), () => 20, p => {
        at.set(p)
      })
      |> ignore
      let few = sc.signal(1)
      ui.pagination(sc, body, 4220UL, "Few results", () => few.get(), () => 3, p => {
        few.set(p)
      })
      |> ignore
    },
  )
}

///|
fn strip_section(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = d.ui
  d.section(
    sc,
    page,
    "Tab strip",
    "Drag a tab, or press Alt+Shift with an arrow, to move it. Delete closes it.",
    body => {
      let files = [
        "main.mbt", "sheet.mbt", "menu_bar.mbt", "toolbar.mbt", "breadcrumb.mbt",
        "pagination.mbt", "carousel.mbt",
      ]
      let all = () => {
        files.mapi((i, name) => {
          @widgets.StripTab::new(
            i.to_uint64() + 1UL,
            name,
            dirty=i == 1,
            closable=i > 0,
          )
        })
      }
      let tabs = sc.signal(all())
      let on = sc.signal(2UL)
      let pane = d.pane(sc, body)
      ui.tab_strip(
        sc,
        pane,
        4300UL,
        "Open files",
        () => tabs.get(),
        () => on.get(),
        key => on.set(key),
        on_close=key => {
          let before = tabs.peek()
          guard before.search_by(tab => tab.key == key) is Some(i) else {
            return
          }
          let after = before.filter(tab => tab.key != key)
          tabs.set(after)
          if on.peek() == key && !after.is_empty() {
            on.set(after[i.min(after.length() - 1)].key)
          }
        },
        on_move=(key, to) => {
          let before = tabs.peek()
          guard before.search_by(tab => tab.key == key) is Some(i) else {
            return
          }
          let after = before.filter(tab => tab.key != key)
          after.insert(to, before[i])
          tabs.set(after)
        },
      )
      |> ignore
      let row = d.line(sc, body)
      ui.button(sc, row, 4301UL, () => "Open them all again", () => {
        tabs.set(all())
      })
      |> ignore
    },
  )
}

///|
fn nav_section(d : Demo, sc : @signal.Scope, page : @signal.NodeHandle) -> Unit {
  let ui = d.ui
  let pad = {
    ..@engine.LayoutStyle::default(),
    direction: @engine.FlexDirection::Column,
    gap: 8.0,
    flex_shrink: 0.0,
    pad_l: 12.0,
    pad_r: 12.0,
    pad_t: 8.0,
    pad_b: 12.0,
  }
  d.section(
    sc,
    page,
    "Navigation stack",
    "A covered page keeps its state. Alt+Left goes back, and focus with it.",
    body => {
      let pages = sc.signal([1UL])
      let pane = d.pane(sc, body, height=190.0)
      ui.nav_stack(
        sc,
        pane,
        4400UL,
        () => pages.get(),
        next => pages.set(next),
        id => if id == 1UL { "Settings" } else { "Level \{id}" },
        (s, body, id) => {
          let box = ui.surface(s, body, layout=pad)
          let presses = s.signal(0)
          d.note(s, box, () => "Pressed here: \{presses.get()}")
          let row = d.line(s, box)
          ui.button(s, row, 4410UL + id * 2UL, () => "Count", () => {
            presses.update(n => n + 1)
          })
          |> ignore
          ui.button(
            s,
            row,
            4411UL + id * 2UL,
            () => "Open level \{id + 1UL}",
            () => pages.set(@widgets.nav_push(pages.peek(), id + 1UL)),
            variant=Soft,
          )
          |> ignore
        },
      )
      |> ignore
    },
  )
  d.section(
    sc,
    page,
    "Master and detail",
    "Two panes when there is room, a stack when there is not.",
    body => {
      let mails = ["Welcome", "Your invoice", "Meeting notes"]
      let detail = sc.signal(if d.open == "detail" { 2UL } else { 0UL })
      let pane = d.pane(sc, body, height=190.0)
      ui.master_detail(
        sc,
        pane,
        4500UL,
        () => detail.get(),
        () => detail.set(0UL),
        id => mails.get(id.to_int() - 1).unwrap_or(""),
        (s, body) => {
          let box = ui.surface(s, body, layout=pad)
          ui.nav_list(
            s,
            box,
            4510UL,
            "Mails",
            mails.mapi((i, name) => {
              @widgets.Choice::new(4511UL + i.to_uint64(), name)
            }),
            () => 4510UL + detail.get(),
            key => detail.set(key - 4510UL),
          )
          |> ignore
        },
        (s, body, id) => {
          let box = ui.surface(s, body, layout=pad)
          d.note(s, box, () => "The text of mail \{id}.")
          let row = d.line(s, box)
          ui.button(s, row, 4520UL + id, () => "Reply", () => ()) |> ignore
        },
        master_title=() => "Inbox",
        empty=(s, pane) => {
          ui.empty_state(s, pane, () => "Pick a mail") |> ignore
        },
        split_at=520.0,
        master_width=200.0,
      )
      |> ignore
    },
  )
}

///|
fn carousel_section(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = d.ui
  d.section(
    sc,
    page,
    "Carousel",
    "Goes round, and moves by itself only when asked to.",
    body => {
      let names = ["Harbour", "Dunes", "Glacier", "Forest"]
      let tones : Array[@widgets.Tone] = [Info, Warning, Accent, Success]
      let at = sc.signal(0)
      let auto = sc.signal(false)
      ui.carousel(
        sc,
        body,
        4600UL,
        "Places",
        () => names.length(),
        () => at.get(),
        i => at.set(i),
        (s, slide, i) => {
          let box = ui.surface(
            s,
            slide,
            layout={
              ..@engine.LayoutStyle::default(),
              direction: Column,
              align_items: Center,
              justify_content: Center,
              flex_grow: 1.0,
            },
            paint=p => {
              ..@engine.PaintStyle::default(),
              bg: p.tone_soft(tones[i]),
              radius: @nb.Corners::all(8.0),
            },
          )
          ui.text(s, box, () => names[i], size=20.0, color=p => p.tone(tones[i]))
          |> ignore
        },
        name=i => names[i],
        height=140.0,
        wrap=true,
        auto_ms=() => if auto.get() { 3000 } else { 0 },
      )
      |> ignore
      let row = d.line(sc, body)
      ui.toggle_switch(sc, row, 4601UL, "Play", () => auto.get(), () => {
        auto.update(on => !on)
      })
      |> ignore
    },
  )
}

///|
fn bars_section(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = d.ui
  d.section(
    sc,
    page,
    "Title bar and status bar",
    "The centre stays in the middle while the sides leave room for it.",
    body => {
      let pane = d.pane(sc, body)
      let label = (parent : @signal.NodeHandle, text : String, strong : Bool) => {
        ui.text(sc, parent, () => text, size=12.0, color=p => {
          if strong {
            p.text_primary
          } else {
            p.text_muted
          }
        })
        |> ignore
      }
      ui.title_bar(sc, pane, 4700UL, slots => {
        ui.button(sc, slots.start, 4701UL, () => "‹", () => (), variant=Ghost)
        |> ignore
        label(slots.center, "Untitled document", true)
        ui.button(sc, slots.end, 4702UL, () => "Share", () => (), variant=Soft)
        |> ignore
      })
      |> ignore
      ui.surface(
        sc,
        pane,
        layout=@engine.LayoutStyle::default().with_h(Pt(56.0)),
      )
      |> ignore
      ui.status_bar(sc, pane, 4710UL, slots => {
        label(slots.start, "Ln 12, Col 4", false)
        label(slots.center, "main", false)
        label(slots.end, "UTF-8", false)
        label(slots.end, "MoonBit", false)
      })
      |> ignore
    },
  )
}
