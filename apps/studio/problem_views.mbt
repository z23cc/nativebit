///|
fn Studio::problem_views(
  self : Studio,
  ui : @widgets.Ui,
  sc : @signal.Scope,
  session : LanguageSession,
) -> Unit {
  let panel = session.problems
  sc.effect(() => {
    if !panel.model.get().open {
      panel.pending = false
      panel.batches.clear()
      panel.snapshots.clear()
    }
  })
  ui.command_palette(
    sc,
    ui.next_key(),
    panel.model,
    () => panel.rows.get().map(row => row.item),
    id => self.pick_problem(session, id),
    title=() => "Project problems",
    placeholder="Filter by severity, code, file or message",
    empty_text=() => panel.status.get(),
    width=(self.bounds().w - 24).clamp(min=180, max=740),
  )
  |> ignore
  let close = () => panel.preview.set(None)
  ui.dialog(
    sc,
    ui.next_key(),
    () => panel.preview.get() is Some(_),
    "Quick fix",
    (c, box) => {
      guard panel.preview.peek() is Some(plan) else { return }
      let index = c.signal(0)
      let fix = () => plan.fixes[index.get()]
      let rows = plan.fixes.map(edit => {
        rename_row(
          self.path,
          edit.range,
          plan.source,
          edit.start,
          edit.end,
          edit.replacement,
        )
      })
      caption(ui, c, box, () => fix().title, p => p.text_primary) |> ignore
      caption(
        ui,
        c,
        box,
        () => rows[index.get()].location + "   ·   Unsaved buffer edit",
        p => p.text_muted,
      )
      |> ignore
      ui.text(
        c,
        box,
        () => "−  " + rows[index.get()].before,
        size=13,
        color=p => p.text_error,
        wrap=true,
      )
      |> ignore
      ui.text(
        c,
        box,
        () => "+  " + rows[index.get()].after,
        size=13,
        color=p => p.accent,
        wrap=true,
      )
      |> ignore
      let actions = ui.row(c, box, gap=8)
      ui.button(c, actions, 912UL, () => "Cancel", close) |> ignore
      if plan.fixes.length() > 1 {
        ui.button(
          c,
          actions,
          913UL,
          () => "Next fix (\{index.get()+1}/\{plan.fixes.length()})",
          () => index.set((index.peek() + 1) % plan.fixes.length()),
        )
        |> ignore
      }
      ui.button(
        c,
        actions,
        914UL,
        () => "Apply fix",
        () => self.apply_fix(session, plan, fix()),
        primary=true,
      )
      |> ignore
    },
    _ => close(),
    width=dialog_width(self, 620),
    dismiss_on_outside=false,
  )
  |> ignore
}
