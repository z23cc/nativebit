///|
fn navigation_page(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  if d.open == "groups" {
    return strip_section(d, sc, page)
  }
  d.section(
    sc,
    page,
    "Dock",
    "Drag a tab to a side to split. Shift+F10 opens its menu.",
    body => {
      let ui = d.ui
      let tabs = ["Notes", "Review", "Tasks", "Files"]
      let model = @dock.DockLayout::new(Tabs("work", tabs, Some("Notes")))
        .drop_tab("Files", ToEdge(Left))
        .set_edge(Left, size=150) catch {
          _ => return
        }
      let start = @dock.DockState::new(model)
      let state = sc.signal(
        match d.open {
          "zoom" if model.edge(Left) is Some({ root: Tabs(g, _, _), .. }) =>
            start.zoom(Some(g))
          "drag" =>
            start.preview_drop("Tasks", Some(Beside("work", Horizontal, false)))
          _ => start
        },
      )
      let sheet : @signal.Signal[@dock.Edge?] = sc.signal(None)
      if d.open == "sheet" {
        sheet.set(Some(Left))
      }
      let pane = d.pane(sc, body, height=282)
      let area = ui.driver.watch_layout(pane)
      let narrow = () => area().w < 442
      let open = () => {
        if narrow() {
          sheet.get() == Some(Left)
        } else {
          state.get().layout().edge(Left) is Some({ open: true, .. })
        }
      }
      ui.toggle_switch(sc, body, 202881UL, "Left dock", open, () => {
        let next = !open()
        state.update(s => s.zoom(None))
        if narrow() {
          sheet.set(if next { Some(Left) } else { None })
        } else {
          state.update(s => {
            s.with_layout(s.layout().set_edge(Left, open=next)) catch {
              _ => s
            }
          })
        }
      })
      |> ignore
      @graphics.install_svg(ui.driver) |> ignore
      @dock.dock_view(
        ui,
        sc,
        pane,
        202880UL,
        state,
        () => @nb.Rect::new(0, 0, area().w - 2, 280),
        id => id,
        (c, b, id) => {
          let text = match id {
            "Files" => "Outline.md\nNotes.md\nTasks.md"
            "Tasks" => "Send draft\nUpdate schedule"
            "Review" => "Check the new layout"
            _ => "Reminders\n\nTeam meeting at 10:30\nReview release notes"
          }
          let buffer = @signal.TextBuffer::new(c, initial=text, multiline=true)
          let field = ui.driver
            .mount_text_field(c, b, id.hash().to_uint64(), buffer, layout={
              ..@engine.LayoutStyle::default(),
              flex_grow: 1,
              pad_t: 12,
              pad_l: 12,
              overflow: Clip,
            })
            .unwrap()
          ui.driver.set_ax_label(field, id) |> ignore
          c.effect(() => {
            field
            .scene()
            .set_text_style(field.id(), {
              ..@engine.TextStyle::default(),
              font_size_pt: 14,
              color: ui.palette.get().text_primary,
            })
            |> ignore
          })
        },
        narrow_at=440,
        sheet~,
        policy=id => { close: id != "Files", zoom: true, hidden: false, },
        on_tear_out=(id, x, y) => {
          println("catalog dock: torn out \{id} at \{x}, \{y}")
        },
      )
      |> ignore
    },
  )
  d.section(
    sc,
    page,
    "Resizable panels",
    "Drag a divider or double-click to reset. Use ↑ and ↓ in Tools.",
    body => {
      let panes = sc.signal([
        @widgets.Panel::new(size=92, min=72),
        @widgets.Panel::new(min=80),
        @widgets.Panel::new(size=110, min=76),
      ])
      let tool = sc.signal("Select")
      d.ui.panels(
        sc,
        d.pane(sc, body, height=156),
        4760UL,
        () => panes.get(),
        v => panes.set(v),
        (s, p, i) => {
          if i == 0 {
            let tools = ["Select", "Move", "Crop", "Draw", "Text"].mapi((j, t) => {
              @widgets.ToolbarItem::new(
                4770UL + j.to_uint64(),
                t,
                () => tool.set(t),
                separator_before=j == 2,
              )
            })
            d.ui.toolbar(s, p, 4761UL, "Tools", [tools], vertical=true)
            |> ignore
          } else {
            let rect = d.ui.driver.watch_layout(p)
            let box = d.ui.surface(s, p, layout={
              ..@engine.LayoutStyle::default(),
              pad_l: 10,
              pad_t: 10,
            })
            let width = () => "\{rect().w.to_int()} pt"
            let text = if i == 1 { () => tool.get() } else { width }
            d.note(s, box, text)
          }
        },
      )
      |> ignore
    },
  )
  nav_section(d, sc, page)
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
  carousel_section(d, sc, page)
  bars_section(d, sc, page)
  stepper_section(d, sc, page)
  tour_section(d, sc, page)
}

///|
fn stepper_section(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = d.ui
  d.section(
    sc,
    page,
    "Stepper",
    "Wizard steps, across and down; narrow room folds to the current step.",
    body => {
      let steps = () => {
        [
          @widgets.Step::new(1UL, "Cart", description="2 items"),
          @widgets.Step::new(2UL, "Payment", description="Card"),
          @widgets.Step::new(3UL, "Confirm", description="Review"),
          @widgets.Step::new(4UL, "Done", disabled=true),
        ]
      }
      let at = sc.signal(1)
      ui.stepper(sc, body, 5600UL, "Checkout", steps, () => at.get(), on_open=k => {
        let i = steps().search_by(s => s.key == k).unwrap_or(1)
        at.set(i)
      })
      |> ignore
      ui.stepper(
        sc,
        body,
        5610UL,
        "Checkout",
        steps,
        () => at.get(),
        vertical=true,
      )
      |> ignore
    },
  )
}

///|
fn tour_section(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = d.ui
  d.section(
    sc,
    page,
    "Tour",
    "A spotlight over real controls, with a card beside the target.",
    body => {
      let step = sc.signal(None)
      if d.open == "tour" {
        step.set(Some(1))
      }
      let start = ui.button(sc, body, 5620UL, () => "Start tour", () => {
        step.set(Some(0))
      })
      let other = ui.button(sc, body, 5621UL, () => "Second stop", () => ())
      ui.tour(
        sc,
        5630UL,
        () => {
          [
            @widgets.TourStep::new(
              start, "Start here", "This button opens the tour.",
            ),
            @widgets.TourStep::new(
              other, "Second stop", "The card follows its target.",
            ),
          ]
        },
        step,
      )
      |> ignore
    },
  )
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
      let members = sc.signal([2UL, 3UL, 4UL])
      let folded = sc.signal(false)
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
        groups=@widgets.TabGroups::new(
          k => if members.get().contains(k) { Some(80UL) } else { None },
          _ => ("Controls", folded.get()),
          _ => folded.update(v => !v),
          (keys, to, group) => {
            let before = tabs.peek()
            let moving = before.filter(t => keys.contains(t.key))
            let after = before.filter(t => !keys.contains(t.key))
            for i, t in moving {
              after.insert(to + i, t)
            }
            let keep = members.peek().filter(k => !keys.contains(k))
            members.set(if group is Some(_) { keep + keys } else { keep })
            tabs.set(after)
          },
        ),
      )
      |> ignore
      let row = d.line(sc, body)
      ui.button(sc, row, 4301UL, () => "Open them all again", () => {
        members.set([2UL, 3UL, 4UL])
        folded.set(false)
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
    "Master and detail",
    "Folders, messages and detail share a stack on small screens.",
    body => {
      let mails = ["Welcome", "Your invoice", "Meeting notes"]
      let folder = sc.signal(1UL)
      let detail = sc.signal(if d.open == "detail" { 2UL } else { 0UL })
      let pane = d.pane(sc, body, height=220)
      let folders = () => folder.set(0UL)
      ui.master_detail(
        sc,
        pane,
        4500UL,
        () => folder.get(),
        folders,
        _ => "Inbox",
        (s, p) => {
          ui.button(s, p, 4501UL, () => "Inbox", () => folder.set(1UL))
          |> ignore
        },
        (s, p, _) => {
          ui.master_detail(
            s,
            p,
            4510UL,
            () => detail.get(),
            () => detail.set(0UL),
            _ => "Message",
            (t, list) => {
              ui.button(t, list, 4511UL, () => "Folders", folders) |> ignore
              for i, name in mails {
                ui.button(
                  t,
                  list,
                  4512UL + i.to_uint64(),
                  () => name,
                  () => detail.set(i.to_uint64() + 1UL),
                  variant=Ghost,
                )
                |> ignore
              }
            },
            (t, msg, id) => {
              let box = ui.surface(t, msg, layout=pad)
              d.note(t, box, () => mails[id.to_int() - 1])
            },
            master_title=() => "Inbox",
            split_at=480,
            master_width=165,
          )
          |> ignore
        },
        header=false,
        split_at=640,
        master_width=125,
      )
      |> ignore
    },
  )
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
        height=156.0,
        wrap=true,
        visible=2,
        peek=20.0,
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
