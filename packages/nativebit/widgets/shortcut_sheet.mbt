///|
/// The registered shortcuts, grouped and searchable. Clearing the first
/// recorder removes both strokes, clearing the second keeps the first.
pub fn[A] CommandRegistry::shortcut_sheet(
  self : CommandRegistry[A],
  ui : Ui,
  sc : @signal.Scope,
  key : UInt64,
  open : @signal.Signal[Bool],
) -> Bool {
  ui.sheet(
    sc,
    key,
    () => open.get(),
    ui.word(Shortcuts, "Keyboard shortcuts"),
    (s, body) => {
      let query = @signal.TextBuffer::new(s)
      let top = ui.add_box(s, body, ui.next_key(), layout={
        ..@engine.LayoutStyle::default(),
        direction: Row,
        align_items: End,
        gap: 10,
      })
      let label = ui.word(Search, "Search")
      ui.text_input(
        s,
        top,
        ui.next_key(),
        query,
        label~,
        show_clear=true,
        width=236,
      )
      |> ignore
      ui.button(s, top, ui.next_key(), () => ui.word(Close, "Close"), () => {
        open.set(false)
      })
      |> ignore
      let rows = s.memo(() => {
        let q = query.display().trim().to_owned().to_lower()
        let groups = Map([])
        for k in self.shortcuts() {
          if (k.group + " " + k.title + " " + k.label).to_lower().contains(q) {
            groups.get_or_init(k.group, () => []).push(k)
          }
        }
        let items = Map([])
        for group, commands in groups {
          for i, k in commands {
            items[k.id.to_uint64() + 1UL] = (if i == 0 { group } else { "" }, k)
          }
        }
        items
      })
      let list = ui.column(s, body, gap=14)
      @signal.for_each_in(s, list, () => rows.get().keys().to_array(), (
        child,
        id,
      ) => {
        let initial = rows.get()[id]
        let item = () => rows.get().get(id).unwrap_or(initial)
        let current = () => item().1
        let box = ui.new_box(child, part_key(key, id), layout={
          ..@engine.LayoutStyle::default(),
          direction: Column,
          gap: 5,
          flex_shrink: 0,
        })
        let heading = () => item().0
        @signal.show_in(child, box, () => !heading().is_empty(), g => {
          ui.new_text(g, ui.next_key(), heading, size=_ => 13, color=p => {
            p.text_muted
          })
        })
        let title = () => current().title
        let color = (p : Palette) => p.text_primary
        ui.text(child, box, title, size=15, color~, wrap=true) |> ignore
        let bar = ui.row(child, box, gap=6)
        let cid = current().id
        let first = () => current().first
        for next in [false, true] {
          let edit = (v : UInt32) => {
            let keys = current().keys.copy()
            let i = if next { 1 } else { 0 }
            if v == 0U {
              while keys.length() > i {
                keys.pop() |> ignore
              }
            } else if i < keys.length() {
              keys[i] = v
            } else {
              keys.push(v)
            }
            keys
          }
          let then_label = ui.word(Next, "Next")
          let name = if next { title() + " · " + then_label } else { title() }
          let hint = if next {
            then_label
          } else {
            ui.word(RecordKey, "Record")
          }
          ui.shortcut_input(
            child,
            bar,
            ui.next_key(),
            name,
            () => if next { current().second } else { first() },
            v => {
              self.set_sequence(cid, edit(v), condition=current().condition)
              |> ignore
            },
            validate=v => {
              let keys = edit(v)
              if self.sequence(keys, current().condition) is None {
                ui.word(ReservedKey, "Reserved shortcut")
              } else if self.sequence_owner(keys, condition=current().condition)
                is Some(k) &&
                k.id != cid {
                ui.word(KeyTaken(k.title), "Used by " + k.title)
              } else {
                ""
              }
            },
            enabled=() => !next || (self.driver is Some(_) && first() != 0U),
            show_label=false,
            width=116,
            placeholder=hint,
          )
          |> ignore
        }
        let reset = () => ui.word(ResetKey, "Reset")
        ui.button(
          child,
          bar,
          ui.next_key(),
          reset,
          () => self.reset_shortcut(cid),
          enabled=() => self.edits.get().contains(cid),
        )
        |> ignore
        box
      })
      let no_matches = () => ui.word(NoMatches, "No matches")
      @signal.show_in(s, body, () => rows.get().is_empty(), empty => {
        ui.new_text(empty, ui.next_key(), no_matches, size=_ => 14, color=p => {
          p.text_muted
        })
      })
    },
    _ => open.set(false),
    size=() => Fixed(390),
  )
}
