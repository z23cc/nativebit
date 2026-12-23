///|
fn Studio::rename_dialog(
  self : Studio,
  ui : @widgets.Ui,
  sc : @signal.Scope,
  session : LanguageSession,
) -> Unit {
  let dialog = session.rename
  ui.dialog(
    sc,
    ui.next_key(),
    () => !(dialog.phase.get() is Closed),
    "Rename symbol",
    (c, panel) => {
      let preview = () => self.preview_rename(session)
      caption(ui, c, panel, () => "Current name   " + dialog.old, p => {
        p.text_muted
      })
      |> ignore
      ui.text_input(
        c,
        panel,
        905UL,
        dialog.input,
        label="New name",
        show_label=false,
        layout=l => l.with_w(Pct(100.0)),
        on_submit=_ => preview(),
      )
      |> ignore
      c.effect(() => {
        dialog.input.display() |> ignore
        let expected = match dialog.phase.get() {
          Pending(lookup) => lookup.name
          Preview(plan) => plan.name
          _ => return
        }
        if dialog.input.is_composing() || dialog.input.text() != expected {
          session.cancel_symbol()
          dialog.phase.set(Prompt("Name changed. Preview again."))
        }
      })
      caption(
        ui,
        c,
        panel,
        () => {
          match dialog.phase.get() {
            Prompt(text) => text
            Pending(lookup) =>
              if lookup.snapshot is Some(_) {
                "Checking file versions…"
              } else {
                "Finding changes…"
              }
            Preview(plan) =>
              "\{plan.rows.length()} edits in \{plan.files.length()} files · Review before applying. Files stay unsaved."
            Closed => ""
          }
        },
        p => p.text_primary,
      )
      |> ignore
      let ready = () => dialog.phase.get() is Preview(_)
      @signal.show_in(c, panel, ready, body => {
        let box = ui.new_box(body, 0UL)
        box.write_layout({
          ..@engine.LayoutStyle::default(),
          direction: Column,
          gap: 6,
        })
        |> ignore
        guard dialog.phase.peek() is Preview(plan) else { return box }
        let active = body.signal(0)
        let selected = body.signal(0)
        ui.list(
          body,
          box,
          906UL,
          () => plan.rows.length(),
          viewport_h=108.0,
          active~,
          selected~,
          label="Proposed changes",
          (rc, row, i, state) => {
            let item = ui.surface(rc, row, paint=p => {
              ..@engine.PaintStyle::default(),
              bg: if (state.active)() {
                p.bg_selected
              } else {
                p.bg_surface
              },
            })
            item.write_layout({
              ..@engine.LayoutStyle::default().with_w(Pct(100)).with_h(Pct(100)),
              direction: Row,
              align_items: Center,
              pad_l: 8,
            })
            |> ignore
            caption(ui, rc, item, () => plan.rows[i].location, p => {
              p.text_primary
            })
            |> ignore
          },
        )
        |> ignore
        let current = () => {
          plan.rows[active.get().clamp(min=0, max=plan.rows.length() - 1)]
        }
        caption(ui, body, box, () => "−  " + current().before, p => {
          p.text_error
        })
        |> ignore
        caption(ui, body, box, () => "+  " + current().after, p => p.accent)
        |> ignore
        box
      })
      let actions = ui.row(c, panel, gap=8)
      ui.button(c, actions, 907UL, () => "Cancel", () => session.close_rename())
      |> ignore
      ui.button(c, actions, 908UL, () => "Preview", preview, enabled=() => {
        dialog.phase.get() is Prompt(_)
      })
      |> ignore
      @signal.show_in(c, actions, ready, ac => {
        let slot = ui.new_box(ac, 0UL)
        guard dialog.phase.peek() is Preview(plan) else { return slot }
        ui.button(
          ac,
          slot,
          909UL,
          () => "Apply to buffers",
          () => self.apply_rename(session, plan),
          primary=true,
        )
        |> ignore
        slot
      })
    },
    _ => session.close_rename(),
    width=dialog_width(self, 620),
    dismiss_on_outside=false,
  )
  |> ignore
}
