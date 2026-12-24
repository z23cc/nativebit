///|
fn overlays_page(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  menus_section(d, sc, page)
  sheet_section(d, sc, page)
  hover_section(d, sc, page)
  toasts_section(d, sc, page)
}

///|
fn menus_section(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = d.ui
  d.section(
    sc,
    page,
    "Menu bar and menu button",
    "Rows follow a command registry, so disabled and checked agree everywhere. F10 moves focus into the bar.",
    body => {
      let last = sc.signal("Nothing picked yet")
      let wrap = sc.signal(true)
      let registry = @widgets.CommandRegistry::new(
        sc,
        (text : String) => {
          if text == "Wrap lines" {
            wrap.update(on => !on)
          }
          last.set(text)
        },
        driver=ui.driver,
      )
      let pm = ui.driver.primary_mod()
      let command = (
        id : UInt32,
        title : String,
        group : String,
        key : Char,
        next : Char,
      ) => {
        @widgets.Command::new(
          id,
          title,
          title,
          group~,
          enabled=() => id != 2U,
          shortcut?=@widgets.Shortcut::primary(pm, key, id),
          second=@engine.chord_char(pm, next),
        )
      }
      registry.register(sc, [
        command(1U, "New file", "File", 'n', ' '),
        command(2U, "Save", "File", ' ', ' '),
        command(3U, "Copy link", "Share", 'k', 'c'),
        command(4U, "Send by mail", "Share", 'k', 's'),
        @widgets.Command::new(5U, "Wrap lines", "Wrap lines", group="View", checked=() => {
          wrap.get()
        }),
        command(6U, "Zoom in", "View", '+', ' '),
        command(7U, "About", "View", ' ', ' '),
      ])
      |> ignore
      let commands = sc.signal({
        ..@widgets.CommandPaletteModel::closed(),
        open: d.open == "commands",
      })
      registry.palette(ui, sc, 3190UL, commands, details=id => {
        @widgets.CommandDetails::new(
          keywords=if id == 5U { ["break"] } else { [] },
        )
      })
      |> ignore
      let editor = sc.signal(d.open == "shortcuts")
      registry.shortcut_sheet(ui, sc, 3192UL, editor) |> ignore
      let actions = d.line(sc, body)
      ui.button(sc, actions, 3193UL, () => "Keyboard shortcuts", () => {
        editor.set(true)
      })
      |> ignore
      ui.button(sc, actions, 3191UL, () => "Commands", () => {
        commands.set({ ..@widgets.CommandPaletteModel::closed(), open: true, })
      })
      |> ignore
      let items = (id : UInt64) => {
        match id {
          3101UL | 3111UL =>
            [
              registry.menu_item(1U),
              registry.menu_item(2U),
              @widgets.menu_separator(90UL),
              @widgets.menu_submenu(91UL, "Share", id + 1UL),
            ]
          3102UL | 3112UL => [registry.menu_item(3U), registry.menu_item(4U)]
          3103UL => [registry.menu_item(5U), registry.menu_item(6U)]
          3105UL => [registry.menu_item(7U)]
          _ => []
        }
      }
      let pick = (id : UInt32) => registry.run(id) |> ignore
      let opened = (id : UInt64) => {
        @widgets.menu_update(@widgets.MenuModel::closed(), Open(id), items).0
      }
      let bar_model = sc.signal(
        if d.open == "menubar" {
          opened(3103UL)
        } else {
          @widgets.MenuModel::closed()
        },
      )
      let bar = ui.menu_bar(
        sc,
        body,
        3100UL,
        [
          @widgets.Choice::new(3101UL, "File"),
          @widgets.Choice::new(3104UL, "Edit", disabled=true),
          @widgets.Choice::new(3103UL, "View"),
          @widgets.Choice::new(3105UL, "Help"),
        ],
        bar_model,
        items,
        pick,
      )
      d.window_keys.val = () => [..bar.bindings(), ..registry.bindings()]
      sc.on_cleanup(() => d.window_keys.val = () => [])
      let row = d.line(sc, body)
      let button_model = sc.signal(
        if d.open == "menu" {
          opened(3111UL)
        } else {
          @widgets.MenuModel::closed()
        },
      )
      ui.menu_button(
        sc,
        row,
        3110UL,
        () => "Actions",
        3111UL,
        button_model,
        items,
        pick,
      )
      |> ignore
      ui.menu_button(
        sc,
        row,
        3120UL,
        () => "Disabled",
        3121UL,
        sc.signal(@widgets.MenuModel::closed()),
        items,
        pick,
        enabled=() => false,
      )
      |> ignore
      d.note(sc, body, () => last.get())
    },
  )
}

///|
fn sheet_section(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = d.ui
  d.section(
    sc,
    page,
    "Sheet",
    "A modal panel from any edge. Drag the bottom grip between three heights.",
    body => {
      let open = sc.signal(
        match d.open {
          "sheet" => 3202UL
          "sheet-bottom" => 3204UL
          _ => 0UL
        },
      )
      let row = d.line(sc, body)
      let sides : Array[(UInt64, String, @widgets.SheetSide)] = [
        (3201UL, "Left", Left),
        (3202UL, "Right", Right),
        (3203UL, "Top", Top),
        (3204UL, "Bottom", Bottom),
      ]
      for entry in sides {
        let (key, name, side) = entry
        ui.button(sc, row, key, () => name, () => open.set(key)) |> ignore
        ui.sheet(
          sc,
          key + 10UL,
          () => open.get() == key,
          "\{name} sheet",
          (s, panel) => {
            ui.text(
              s,
              panel,
              () => "Escape, a click outside or the button closes it.",
              size=14.0,
              color=p => p.text_primary,
              wrap=true,
            )
            |> ignore
            let foot = d.line(s, panel)
            ui.button(
              s,
              foot,
              key + 20UL,
              () => "Done",
              () => open.set(0UL),
              primary=true,
            )
            |> ignore
          },
          _ => open.set(0UL),
          side~,
          size=() => {
            if side is (Top | Bottom) {
              Fraction(0.4)
            } else {
              Fixed(300.0)
            }
          },
          heights=[200, 400, 600],
        )
        |> ignore
      }
    },
  )
}

///|
fn hover_section(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = d.ui
  d.section(
    sc,
    page,
    "Hover card",
    "Rest the pointer on the name, or move focus to it.",
    body => {
      let open = sc.signal(d.open == "hover")
      let row = d.line(sc, body)
      let name = ui.link(sc, row, 3301UL, () => "Ada Lovelace", () => ())
      ui.hover_card(
        sc,
        3302UL,
        name,
        () => open.get(),
        v => open.set(v),
        (s, card) => {
          ui.text(s, card, () => "Ada Lovelace", size=15.0, color=p => {
            p.text_primary
          })
          |> ignore
          d.note(s, card, () => "Wrote the first program, in 1843.")
          let foot = d.line(s, card)
          ui.button(s, foot, 3303UL, () => "Follow", () => (), variant=Soft)
          |> ignore
        },
        label="Ada Lovelace",
        width=() => 240.0,
      )
      |> ignore
    },
  )
}

///|
fn toasts_section(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = d.ui
  d.section(
    sc,
    page,
    "Toasts",
    "Hover or focus to unfold the stack and pause its timers.",
    body => {
      let toasts = @widgets.Toasts::new(sc)
      ui.toast_stack(sc, 3400UL, toasts, folded=true) |> ignore
      let saved = () => {
        toasts.push(
          @widgets.ToastSpec::new(
            "Draft deleted",
            tone=Success,
            action=("Undo", () => ()),
          ),
        )
        |> ignore
      }
      let failed = () => {
        toasts.push(
          @widgets.ToastSpec::new(
            "Could not send",
            detail="The server did not answer. The message is kept as a draft.",
            tone=Danger,
          ),
        )
        |> ignore
      }
      let upload = (part : Float) => {
        @widgets.ToastSpec::new("Uploading photo", tone=Info, progress=part)
      }
      let row = d.line(sc, body)
      ui.button(sc, row, 3401UL, () => "Undo", saved) |> ignore
      ui.button(sc, row, 3402UL, () => "Error", failed) |> ignore
      let mut id = 0UL
      let mut part : Float = 0.0
      ui.button(sc, row, 3403UL, () => "Upload", () => {
        part = if part >= 1.0 { 0.25 } else { part + 0.25 }
        let spec = if part >= 1.0 {
          @widgets.ToastSpec::new("Photo uploaded", tone=Success)
        } else {
          upload(part)
        }
        if !toasts.update(id, spec) {
          id = toasts.push(spec)
        }
      })
      |> ignore
      d.note(sc, body, () => "Waiting: \{toasts.queued()}")
      if d.open == "toasts" {
        saved()
        failed()
        toasts.push(upload(0.4)) |> ignore
        saved()
      }
    },
  )
}
