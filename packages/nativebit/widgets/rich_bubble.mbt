///|
/// The link of an address as people type it, "example.com" as well. `None` when it can be none.
fn typed_link(text : String) -> @richdoc.Link? {
  let found = @richdoc.Link::of_address(text)
  guard found is None && @richdoc.Link::new(text) is Some(link) else {
    return found
  }
  if link.is_absolute() || link.url is ['/' | '#' | '?' | '.', ..] {
    Some(link)
  } else {
    @richdoc.Link::of_address("https://\{link.url}")
  }
}

///|
/// Buttons over the text that is selected in an editor: bold, italic, underline, strikethrough, code
/// and a link, for which a field opens. Call it after `Ui::rich_editor`.
///
/// They show once the pointer has let go, and not for code, a selected picture, or while the editor
/// is read only. Escape hides them until something else is selected. The focus stays in the editor.
///
/// The primary modifier with K opens the field for the selection or the link at the caret, unless
/// `keys` of the editor has that chord. Return there sets the link, and an empty field takes it off.
///
/// `false` when the editor is not shown.
pub fn Ui::rich_bubble(
  self : Ui,
  sc : @signal.Scope,
  key : UInt64,
  editor : RichEditor,
) -> Bool {
  guard editor.view is Some(view) else { return false }
  let linking = sc.signal(false)
  // The selection that the buttons were closed for.
  let hidden : @signal.Signal[@richdoc.Selection?] = sc.signal(None)
  sc.effect(() => {
    if hidden.get() is Some(selection) && editor.selection() != selection {
      hidden.set(None)
    }
  })
  let (spot, in_sight) = self.rich_spot(sc, part_key(key, 0x52425350UL), view, () => {
    guard editor.selection() is Range(anchor, focus) else { return None }
    if anchor != focus {
      return Some((anchor, focus))
    }
    guard linking.get() else { return None }
    // The character beside the caret, for a caret has no width.
    let from = (focus.offset - 1).max(0)
    Some(({ ..focus, offset: from, }, { ..focus, offset: from + 1, }))
  })
  let can_link = () => editor.can(SetLink(@richdoc.Link::new("#")))
  let is_open = () => {
    (view.rows.focused)() &&
    !linking.get() &&
    !view.places.is_pressed() &&
    !editor.is_composing() &&
    hidden.get() is None &&
    !(editor.is_read_only)() &&
    can_link() &&
    in_sight()
  }
  let buffer = @signal.TextBuffer::new(sc)
  let refused : @signal.Signal[String?] = sc.signal(None)
  let mut old : @richdoc.Link? = None
  let edit_link = () => {
    old = editor.doc.style().link
    buffer.set_text(old.map_or("", link => link.url)) |> ignore
    buffer.select_all() |> ignore
    refused.set(None)
    linking.set(true)
    view.places.keep_selection()
  }
  let back = () => {
    linking.set(false)
    // The layer would scroll all of a high editor into sight for the focus.
    view.places.take_focus()
  }
  let set_link = (link : @richdoc.Link?) => {
    back()
    editor.run(SetLink(link)) |> ignore
  }
  let apply = (text : String) => {
    let url = text.trim().to_owned()
    if old is Some(link) && link.url == url {
      back()
    } else if url.is_empty() {
      set_link(None)
    } else if typed_link(url) is Some(link) {
      let title = old.map_or("", link => link.title)
      set_link(@richdoc.Link::new(link.url, title~))
    } else {
      refused.set(Some(text))
    }
  }
  // Scrolled out of sight the field is closed for good, or it would take the focus once more.
  let mut seen = false
  sc.effect(() => {
    let now = linking.get() && in_sight()
    if seen && linking.get() && !now {
      sc.graph().untrack(back)
    }
    seen = now
  })
  let chord = @engine.chord_char(self.driver.primary_mod(), 'k')
  view.add_hook(sc, ev => {
    if @engine.normalize_chord(ev.key_code, ev.mods, ev.chars) == chord &&
      !view.keys.contains(chord) &&
      !editor.doc.is_composing() &&
      sc.graph().untrack(can_link) {
      Some(() => {
        edit_link()
        // The field is only there while its text is in sight.
        editor.reveal()
      })
    } else {
      None
    }
  })
  let shown = self.popover(
    sc,
    key,
    spot,
    is_open,
    (sc, panel) => {
      self.bind_ax_label(sc, panel, () => self.word(TextStyle, "Text style"))
      let row = self.row(sc, panel, gap=2.0)
      let buttons : Array[(() -> String, String, @richdoc.Mark?)] = [
        (() => self.word(Bold, "Bold"), "B", Some(Bold)),
        (() => self.word(Italic, "Italic"), "I", Some(Italic)),
        (() => self.word(Underline, "Underline"), "U", Some(Underline)),
        (() => self.word(Strikethrough, "Strikethrough"), "S", Some(Strike)),
        (() => self.word(Code, "Code"), "<>", Some(Code)),
        (() => self.word(Link, "Link"), "", None),
      ]
      for i, one in buttons {
        let (name, text, mark) = one
        self.live_toggle(
          sc,
          row,
          part_key(key, 0x52424254UL + i.to_uint64()),
          name,
          () => {
            let style = editor.style()
            mark.map_or(style.link is Some(_), mark => style.has(mark))
          },
          () => {
            match mark {
              Some(mark) => editor.run(Toggle(mark)) |> ignore
              None => edit_link()
            }
          },
          text=() => if mark is None { name() } else { text },
          focusable=false,
        )
        |> ignore
      }
    },
    reason => if reason is Cancel { hidden.set(Some(editor.doc.selection())) },
    placement=TopStart,
    width=() => 0.0,
    dismiss_on_outside=false,
    autofocus=false,
    restore_focus=false,
    topmost=true,
  )
  shown &&
  self.popover(
    sc,
    part_key(key, 0x52424C4BUL),
    spot,
    () => linking.get() && in_sight(),
    (sc, panel) => {
      let link = () => self.word(Link, "Link")
      self.bind_ax_label(sc, panel, link)
      let address = self.text_input_with(
        sc,
        panel,
        part_key(key, 0x52424649UL),
        buffer,
        link(),
        true,
        () => {
          if refused.get() == Some(buffer.display()) {
            self.word(AddressHint, "Enter a web or mail address")
          } else {
            ""
          }
        },
        always,
        Some(apply),
        false,
        260,
        34,
        identity_layout,
        _ => (),
        caption=link,
      )
      self.driver.physical_scope(sc, address) |> ignore
      let row = self.row(sc, panel, gap=8.0)
      self.button(
        sc,
        row,
        part_key(key, 0x52424150UL),
        () => self.word(Apply, "Apply"),
        () => apply(buffer.text()),
        primary=true,
      )
      |> ignore
      self.button(
        sc,
        row,
        part_key(key, 0x5242524DUL),
        () => self.word(RemoveLink, "Remove"),
        () => set_link(None),
        enabled=() => editor.can(SetLink(None)),
      )
      |> ignore
    },
    _ => back(),
    placement=TopStart,
    width=() => 0.0,
    restore_focus=false,
    topmost=true,
  )
}
