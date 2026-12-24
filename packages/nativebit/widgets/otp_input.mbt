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
/// The code and its selection once an edit turned the code `was` into the text `raw`, with the caret
/// at `caret`. An insertion took the place of `replaced` (`TextBuffer::replaced`); without that the
/// edit is what differs before the caret.
///
/// What was inserted overwrites the cells after it, a whole code replaces everything, and an
/// insertion with nothing in it that belongs in a code changes nothing.
fn OtpKind::edit(
  self : OtpKind,
  was : String,
  raw : String,
  caret : Int32,
  replaced : (Int32, Int32)?,
  length : Int32,
) -> (String, Int32, Int32) {
  let held = was.length()
  let (from, to) = match replaced {
    Some((from, to)) if from <= to &&
      to <= held &&
      raw.length() >= from + held - to &&
      raw.has_prefix(was[:from]) &&
      raw.has_suffix(was[to:]) => (from, to)
    _ => {
      let to = held - (raw.length() - caret)
      if to < 0 || !raw.has_suffix(was[to:]) {
        (0, held)
      } else {
        let mut from = 0
        while from < to.min(caret) && raw[from] == was[from] {
          from += 1
        }
        (from, to)
      }
    }
  }
  let kept = was[to:].to_owned()
  let typed = raw[from:raw.length() - kept.length()].to_owned()
  let code = self.clean(typed)
  if code.is_empty() && !typed.is_empty() {
    return (was, from, to)
  }
  if code.length() >= length {
    return (code[:length].to_owned(), length, length)
  }
  let over = (code.length() - (to - from)).max(0).min(kept.length())
  let next = was[:from].to_owned() + code + kept[over:].to_owned()
  let caret = (from + code.length()).min(length)
  (
    if next.length() > length {
      next[:length].to_owned()
    } else {
      next
    },
    caret,
    caret,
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
///   dropped, and a whole code replaces what was there. A character that does not belong changes
///   nothing, over a selected cell too. AX SetValue always replaces the whole code.
/// - Another `value` from the caller is shown at once, but never over a composition: that ends
///   first. A caller that ignores a change gets its own value shown again.
/// - `groups` draws a dash between groups of cells: `[3, 3]` for 123-456.
/// - `masked` shows dots, and AX and the clipboard get no plain text. A masked code is edited at
///   its end only: the keys that move the caret do nothing there.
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
    let secret = @signal.SecretBuffer::new(sc, filter~, end_only=true)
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
  let sc = self.driver.physical_scope(sc, row)
  // The field lies under the cells: its own text is clear and tiny, and its margin takes back the
  // width it adds to the row.
  let clear : @engine.TextStyle = {
    ..@engine.TextStyle::default(),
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
  let composing = () => {
    match buffer {
      Shown(plain) => plain.is_composing()
      Masked(_) => false
    }
  }
  let raw = () => {
    match buffer {
      Shown(plain) => plain.text()
      Masked(secret) => secret.with_plaintext(text => text)
    }
  }
  // Shows the caller's value, unless there is an edit it has not heard of or one still under way.
  let follow = () => {
    let next = fit(graph.untrack(value))
    if unheard.val == 0 && next != code.val && !composing() && raw() == code.val {
      code.val = next
      write(next, next.length(), next.length())
    }
  }
  let report = (text : String, was : String) => {
    unheard.val += 1
    self.driver.push_app_input(sc, () => {
      unheard.val -= 1
      on_change(text)
      let kept = fit(graph.untrack(value)) == text
      follow()
      if text.length() == length && text != was && kept {
        on_complete(text)
      }
    })
    |> ignore
  }
  // Every edit of the buffer, whichever way it came in, passes here.
  sc.effect(() => {
    match buffer {
      Shown(plain) => plain.display() |> ignore
      Masked(secret) => secret.masked_display() |> ignore
    }
    if composing() {
      return
    }
    graph.untrack(() => {
      let was = code.val
      let text = raw()
      if text != was {
        let (caret, replaced) = match buffer {
          Shown(plain) => {
            let (from, to) = plain.selection()
            (from.max(to), plain.replaced())
          }
          Masked(secret) => (text.length(), secret.replaced())
        }
        let (next, from, to) = kind.edit(was, text, caret, replaced, length)
        code.val = next
        if text != next {
          write(next, from, to)
        }
        if next != was {
          report(next, was)
        }
      }
      // A value that came during a composition or before a refused edit has waited for this.
      follow()
    })
  })
  sc.effect(() => {
    value() |> ignore
    graph.untrack(follow)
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
