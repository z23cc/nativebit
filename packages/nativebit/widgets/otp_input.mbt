///|
/// The characters a code is made of. Letters are upper case, whatever case they are typed in.
#derive(Eq, Debug)
pub(all) enum OtpKind {
  Digits
  Alphanumeric
}

///|
/// The characters of `text` that belong in a code: full-width forms become ASCII, and spaces,
/// dashes and everything else go.
fn OtpKind::clean(self : OtpKind, text : String) -> String {
  let sb = StringBuilder()
  for c in text {
    let code = c.to_int()
    let c = if code >= 0xFF01 && code <= 0xFF5E {
      (code - 0xFEE0).unsafe_to_char()
    } else {
      c
    }
    match c {
      '0'..<='9' => sb.write_char(c)
      'a'..<='z' | 'A'..<='Z' if self is Alphanumeric =>
        sb.write_char(c.to_ascii_uppercase())
      _ => ()
    }
  }
  sb.to_string()
}

///|
/// The code after an edit left `before` and `after` on the two sides of the caret, where `held`
/// characters were before and `chosen` of them selected, and the new caret. What was inserted
/// overwrites what follows it, and a whole code pasted anywhere replaces the old one.
fn otp_edit(
  before : String,
  after : String,
  held : Int32,
  length : Int32,
  chosen~ : Int32 = 0,
) -> (String, Int32) {
  let grown = before.length() + after.length() - held
  // An insertion takes the place of the selection first.
  let inserted = grown + chosen
  if inserted >= length && before.length() >= inserted {
    let from = before.length() - inserted
    return (before[from:from + length].to_owned(), length)
  }
  let after = if grown > 0 {
    after[grown.min(after.length()):].to_owned()
  } else {
    after
  }
  let all = before + after
  (
    if all.length() > length {
      all[:length].to_owned()
    } else {
      all
    },
    before.length().min(length),
  )
}

///|
/// The buffer behind the cells. A masked code never leaves the `SecretBuffer` for the scene or AX.
priv enum OtpBuffer {
  Shown(@signal.TextBuffer)
  Masked(@signal.SecretBuffer)
}

///|
/// A one-time code in `length` cells. The cells are drawn over one text field, so typing, IME,
/// paste and autofill reach a single buffer. The caller owns `value`; `on_change` gets the code
/// after every edit, and `on_complete` the full one, once each time an edit fills or changes it.
///
/// - Typing fills the active cell and moves on; Backspace empties the cell before the caret;
///   Left, Right, Home and End move between cells. A press on a filled cell selects it, so the
///   next key replaces it.
/// - A pasted code may hold spaces or dashes and be longer than the cells: what does not belong is
///   dropped, and a whole code replaces what was there.
/// - `groups` draws a dash between groups of cells: `[3, 3]` for 123-456.
/// - `masked` shows dots, and AX and the clipboard get no plain text. A masked code is edited at
///   its end only.
/// - `error` marks the cells and is the field's AX error message.
/// - AX: one text field named `label` with the code as its value; the cells are hidden.
///
/// Returns the field node.
pub fn Ui::otp_input(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  value : () -> String,
  on_change : (String) -> Unit,
  on_complete~ : (String) -> Unit = _ => (),
  length~ : Int32 = 6,
  kind~ : OtpKind = Digits,
  masked~ : Bool = false,
  groups~ : Array[Int32] = [],
  enabled~ : () -> Bool = always,
  error~ : () -> String = no_error,
  show_label~ : Bool = true,
  cell_pt~ : Float = 36.0,
) -> @signal.NodeHandle {
  let length = length.max(1)
  let fit = (text : String) => {
    let text = kind.clean(text)
    if text.length() > length {
      text[:length].to_owned()
    } else {
      text
    }
  }
  let graph = sc.graph()
  // Room for a pasted sentence around the code; the cells take what belongs.
  let filter : @signal.InputFilterSpec = {
    max_utf16_len: 256,
    allow: NoControl,
    drop_rejected: true,
  }
  let first = fit(graph.untrack(value))
  let code = Ref(first)
  let buffer : OtpBuffer = if masked {
    let secret = @signal.SecretBuffer::new(sc, filter~)
    secret.insert_text(first) |> ignore
    Masked(secret)
  } else {
    Shown(@signal.TextBuffer::new(sc, initial=first, filter~))
  }
  let write = (text : String, anchor : Int32, focus : Int32) => {
    match buffer {
      Shown(plain) =>
        self.driver.set_edit_state(plain, {
          ..@engine.TextEditState::new(text~),
          anchor,
          focus,
        })
        |> ignore
      Masked(secret) => {
        secret.clear()
        secret.insert_text(text) |> ignore
      }
    }
  }
  let has_error = () => !error().is_empty()
  let outer = self.add_box(sc, parent, part_key(key, 0x4F555445UL), layout={
    ..@engine.LayoutStyle::default(),
    direction: Column,
    align_items: Start,
    flex_shrink: 0.0,
    gap: 4.0,
  })
  if show_label && !label.is_empty() {
    let caption = self.add_text(
      sc,
      outer,
      part_key(key, 0x4C41424CUL),
      () => label,
      size=m => m.label_size_pt,
      color=p => p.text_muted,
    )
    self.driver.set_ax_hidden(caption, true) |> ignore
  }
  let row = self.add_box(sc, outer, part_key(key, 0x524F5720UL), layout={
    ..@engine.LayoutStyle::default(),
    direction: Row,
    align_items: Center,
    flex_shrink: 0.0,
    gap: 6.0,
  })
  // The field lies under the cells: its own text is clear and tiny, and its margin takes back the
  // width it adds to the row.
  let clear : @engine.TextStyle = {
    font_size_pt: 1.0,
    color: @nb.Color::rgba(0, 0, 0, 0),
    wrap: false,
  }
  let bed = {
    ..@engine.LayoutStyle::default().with_w(Pt(cell_pt)).with_h(Pt(cell_pt)),
    flex_shrink: 0.0,
    margin_r: -cell_pt - 6.0,
    // Keeps the field's own caret away from the round corner of the cell above it.
    pad_l: cell_pt * 0.25,
    pad_t: cell_pt * 0.25,
  }
  let field = match buffer {
    Shown(plain) =>
      self.driver
      .mount_text_field(sc, row, key, plain, style=clear, layout=bed)
      .unwrap()
    Masked(secret) =>
      self.driver
      .mount_secret_field(sc, row, key, secret, style=clear, layout=bed)
      .unwrap()
  }
  let flags = @engine.ctrl_focusable |
    @engine.ctrl_text_input |
    @engine.ctrl_editable_text
  field.bind_control_flags(() => {
    if enabled() {
      flags
    } else {
      @engine.ctrl_disabled
    }
  })
  self.driver.set_ax_label(field, label) |> ignore
  sc.effect(() => self.driver.set_ax_invalid(field, has_error()) |> ignore)
  let focused = self.driver.watch_focus(field)
  // What each cell shows, a live composition included.
  let shown = () => {
    match buffer {
      Shown(plain) => fit(plain.display())
      Masked(secret) => {
        let n = secret.masked_display().length()
        "•".repeat(n.min(length))
      }
    }
  }
  let active = () => {
    let at = match buffer {
      Shown(plain) => {
        plain.display() |> ignore
        let (from, to) = plain.selection()
        from.min(to)
      }
      Masked(secret) => secret.masked_display().length()
    }
    at.min(length - 1)
  }
  let mut left = match groups {
    [first, ..] => first
    [] => 0
  }
  let mut group = 0
  for i in 0..<length {
    if i > 0 && group < groups.length() {
      left -= 1
      if left <= 0 {
        group += 1
        left = groups.get(group).unwrap_or(0)
        let dash = self.add_text(
          sc,
          row,
          part_key_at(key, 0x44534800UL, i.to_uint64()),
          () => "–",
          size=m => m.font_size_pt,
          color=p => p.text_muted,
        )
        self.driver.set_ax_hidden(dash, true) |> ignore
      }
    }
    let here = () => focused() && enabled() && active() == i
    let cell = self.add_box(
      sc,
      row,
      part_key_at(key, 0x43454C00UL, i.to_uint64()),
    )
    cell.bind_layout(() => {
      ..@engine.LayoutStyle::default().with_w(Pt(cell_pt)).with_h(Pt(cell_pt)),
      direction: Row,
      align_items: Center,
      justify_content: Center,
      flex_shrink: 0.0,
      border_width: if here() {
        2.0
      } else {
        1.0
      },
    })
    cell.bind_paint(() => {
      let p = self.palette.get()
      let style = p.input_style(disabled=!enabled(), invalid=has_error())
      let paint = style.paint(self.metrics.get().radius(Md))
      Some(
        if here() {
          { ..paint, border_color: p.focus_ring, }
        } else {
          paint
        },
      )
    })
    cell.bind_control_flags(() => control_flags(enabled(), 0U, focusable=false))
    self.driver.set_ax_hidden(cell, true) |> ignore
    let glyph = () => {
      let text = shown()
      if i < text.length() {
        text[i:i + 1].to_owned()
      } else {
        ""
      }
    }
    @signal.show_in(sc, cell, () => !glyph().is_empty(), child => {
      self.new_text(child, 0UL, glyph, size=m => m.font_size_pt + 4.0, color=p => {
        if enabled() {
          p.text_primary
        } else {
          p.text_disabled
        }
      })
    })
    // A still caret in the empty cell the next character goes to.
    @signal.show_in(sc, cell, () => here() && glyph().is_empty(), child => {
      let bar = self.new_box(
        child,
        0UL,
        layout=@engine.LayoutStyle::default()
          .with_w(Pt(1.5))
          .with_h(Pt(cell_pt * 0.5)),
      )
      bar.bind_paint(() => {
        Some({
          ..@engine.PaintStyle::default(),
          bg: self.palette.get().text_primary,
        })
      })
      bar
    })
    self.driver.on_drag(cell, ev => {
      if ev.phase is Down {
        self.driver.focus_id(field.id()) |> ignore
        if buffer is Shown(plain) && !plain.is_composing() {
          let held = code.val.length()
          write(code.val, i.min(held), (i + 1).min(held))
        }
      }
    })
    |> ignore
  }
  // Edits the caller has not heard of yet. Keys can arrive faster than their reports run, and until
  // the last one has run the caller's value is behind the cells, not a different one.
  let unheard = Ref(0)
  let report = (text : String, was : String) => {
    unheard.val += 1
    self.driver.push_app_input(sc, () => {
      unheard.val -= 1
      on_change(text)
      // A caller that keeps another value gets it shown.
      let kept = fit(graph.untrack(value))
      if unheard.val == 0 && kept != code.val {
        code.val = kept
        write(kept, kept.length(), kept.length())
      }
      if text.length() == length && text != was && kept == text {
        on_complete(text)
      }
    })
    |> ignore
  }
  // How much of the code was selected before the edit at hand.
  let chosen = Ref(0)
  // Every edit of the buffer, whichever way it came in, passes here.
  sc.effect(() => {
    let (before, after) = match buffer {
      Shown(plain) => {
        plain.display() |> ignore
        if plain.is_composing() {
          return
        }
        graph.untrack(() => {
          let (from, to) = plain.selection()
          let caret = from.max(to)
          let text = plain.text()
          (
            kind.clean(text[:caret].to_owned()),
            kind.clean(text[caret:].to_owned()),
          )
        })
      }
      Masked(secret) => {
        secret.masked_display() |> ignore
        secret.with_plaintext(text => {
          let chars = text.to_array()
          let caret = secret.caret()
          (
            kind.clean(String::from_array(chars[:caret])),
            kind.clean(String::from_array(chars[caret:])),
          )
        })
      }
    }
    graph.untrack(() => {
      let was = code.val
      let held = was.length()
      let raw = match buffer {
        Shown(plain) => plain.text()
        Masked(secret) => secret.with_plaintext(text => text)
      }
      let replaced = chosen.val
      if buffer is Shown(plain) {
        let (from, to) = plain.selection()
        chosen.val = (to - from).abs()
      }
      if raw == was {
        return
      }
      let (next, caret) = match buffer {
        Shown(_) => otp_edit(before, after, held, length, chosen=replaced)
        Masked(_) => {
          // The caret of a masked field is not shown, so an edit counts as one at the end.
          let inserted = before.length() + after.length() - held
          if inserted > 0 && before.length() >= inserted {
            let typed = before[before.length() - inserted:].to_owned()
            otp_edit(was + typed, "", held, length)
          } else if inserted == -1 {
            (was[:held - 1].to_owned(), held - 1)
          } else {
            otp_edit(before + after, "", held, length)
          }
        }
      }
      code.val = next
      if raw != next {
        write(next, caret, caret)
      }
      if next != was {
        report(next, was)
      }
    })
  })
  sc.effect(() => {
    let next = fit(value())
    graph.untrack(() => {
      if unheard.val == 0 && next != code.val {
        code.val = next
        write(next, next.length(), next.length())
      }
    })
  })
  @signal.show_in(sc, outer, has_error, child => {
    let message = self.new_text(
      child,
      part_key(key, 0x4552524FUL),
      error,
      size=m => m.label_size_pt,
      color=p => p.text_error,
    )
    self.driver.set_ax_error_message(message, Some(field)) |> ignore
    message
  })
  field
}
