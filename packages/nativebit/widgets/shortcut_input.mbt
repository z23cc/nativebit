///|
/// The keys with a name: key code, name on a Mac, name elsewhere.
let named_keys : Array[(UInt32, String, String)] = [
  (@engine.vk_return, "↩", "Enter"),
  (@engine.vk_space, "Space", "Space"),
  (@engine.vk_backspace, "⌫", "Backspace"),
  (@engine.vk_forward_delete, "⌦", "Delete"),
  (@engine.vk_escape, "⎋", "Esc"),
  (@engine.vk_home, "↖", "Home"),
  (@engine.vk_end, "↘", "End"),
  (@engine.vk_page_up, "⇞", "PageUp"),
  (@engine.vk_page_down, "⇟", "PageDown"),
  (@engine.vk_left, "←", "Left"),
  (@engine.vk_right, "→", "Right"),
  (@engine.vk_up, "↑", "Up"),
  (@engine.vk_down, "↓", "Down"),
  (@engine.vk_f1, "F1", "F1"),
  (@engine.vk_f2, "F2", "F2"),
  (@engine.vk_f3, "F3", "F3"),
  (@engine.vk_f4, "F4", "F4"),
  (@engine.vk_f5, "F5", "F5"),
  (@engine.vk_f6, "F6", "F6"),
  (@engine.vk_f7, "F7", "F7"),
  (@engine.vk_f8, "F8", "F8"),
  (@engine.vk_f9, "F9", "F9"),
  (@engine.vk_f10, "F10", "F10"),
  (@engine.vk_f11, "F11", "F11"),
  (@engine.vk_f12, "F12", "F12"),
]

///|
/// How `chord` is written where `primary_mod` is the menu modifier: "⇧⌘K" on a Mac,
/// "Ctrl+Shift+K" elsewhere. Empty for no chord and for one `chord_char` or `chord_key` cannot
/// make.
pub fn chord_label(chord : UInt32, primary_mod : UInt32) -> String {
  let mac = primary_mod == @engine.mod_meta
  let mods = chord & 0xFU
  let mut key = ""
  if chord != 0U {
    for named in named_keys {
      if @engine.chord_key(mods, named.0) == chord {
        key = if mac { named.1 } else { named.2 }
        break
      }
    }
    if key.is_empty() && chord >> 8 <= 0x7EU {
      let c = (chord >> 8).reinterpret_as_int().unsafe_to_char()
      if @engine.chord_char(mods, c) == chord {
        key = c.to_ascii_uppercase().to_string()
      }
    }
  }
  if key.is_empty() {
    return ""
  }
  let held = (m : UInt32) => (mods & m) != 0U
  let parts = []
  let table = if mac {
    [
      (@engine.mod_ctrl, "⌃"),
      (@engine.mod_alt, "⌥"),
      (@engine.mod_shift, "⇧"),
      (@engine.mod_meta, "⌘"),
    ]
  } else {
    [
      (@engine.mod_ctrl, "Ctrl"),
      (@engine.mod_alt, "Alt"),
      (@engine.mod_shift, "Shift"),
      (@engine.mod_meta, "Win"),
    ]
  }
  for entry in table {
    if held(entry.0) {
      parts.push(entry.1)
    }
  }
  parts.push(key)
  parts.join(if mac { "" } else { "+" })
}

///|
/// A shortcut from a recorded chord, labelled for the host's Ctrl or Command modifier. `None` when
/// the chord has no label.
pub fn[A] Shortcut::from_chord(
  chord : UInt32,
  primary_mod : UInt32,
  command : A,
) -> Shortcut[A]? {
  let label = chord_label(chord, primary_mod)
  guard !label.is_empty() else { return None }
  Some({ chord, command, label, })
}

///|
/// Every chord a recorder takes, each one a binding.
fn recordable_chords() -> Array[UInt32] {
  let out = []
  for mods in 0U..<16U {
    for code in 0x21..<0x7F {
      let c = code.unsafe_to_char()
      // Letters are the same chord in either case.
      if !(c is ('A'..<='Z')) {
        out.push(@engine.chord_char(mods, c))
      }
    }
    for named in named_keys {
      let ends = named.0 == @engine.vk_escape ||
        named.0 == @engine.vk_backspace ||
        named.0 == @engine.vk_forward_delete
      if !(ends && mods == 0U) {
        out.push(@engine.chord_key(mods, named.0))
      }
    }
  }
  out
}

///|
/// A small mouse target drawn as a single glyph, such as the × of a tag. Not in any parent yet, and
/// not a Tab stop: the control around it has the same action on a key.
fn Ui::inline_glyph(
  self : Ui,
  sc : @signal.Scope,
  key : UInt64,
  glyph : String,
  label : () -> String,
  on_press : () -> Unit,
  enabled : () -> Bool,
  size~ : Float = 18.0,
) -> @signal.NodeHandle {
  let node = self.new_box(sc, key, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(size)).with_h(Pt(size)),
    direction: Row,
    align_items: Center,
    justify_content: Center,
    flex_shrink: 0.0,
  })
  let style = () => self.palette.get().control_style(Ghost, disabled=!enabled())
  node.bind_paint(() => Some(style().paint(size * 0.5)))
  node.bind_style_deltas(() => style().deltas(0.0))
  node.bind_control_flags(() => control_flags(enabled(), 0U, focusable=false))
  let text = self.add_text(
    sc,
    node,
    0UL,
    () => glyph,
    size=m => m.label_size_pt,
    color=p => if enabled() { p.text_muted } else { p.text_disabled },
  )
  self.driver.on_action(node, on_press) |> ignore
  self.driver.set_ax_role(node, Some(Button)) |> ignore
  self.driver.set_ax_hidden(text, true) |> ignore
  self.bind_ax_label(sc, node, label)
  node
}

///|
/// Records a key chord. The caller owns `value`, a chord of `@engine.chord_char` and `chord_key`
/// or 0 for none; `on_change` gets the next one. `Shortcut::from_chord` turns it into a shortcut
/// and `chord_label` into text.
///
/// - A click, Return or Space starts recording, and the next key with its modifiers is the chord;
///   modifiers alone wait for one. While it records, no other binding runs, also for a key it cannot
///   record.
/// - Escape, a click, Tab, a press elsewhere and the window losing focus stop recording and keep
///   the value. Backspace and Delete clear it, recording or not, as does the × beside it.
/// - `validate` may refuse a chord with a message, shown below while recording goes on; an empty
///   message takes the chord.
/// - Not recordable: Tab, a key that types no ASCII character in the active layout, and what the
///   system or the app's menu takes first.
/// - AX: a button named "label, shortcut".
///
/// Returns the button.
pub fn Ui::shortcut_input(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  value : () -> UInt32,
  on_change : (UInt32) -> Unit,
  validate~ : (UInt32) -> String = _ => "",
  placeholder? : String,
  enabled~ : () -> Bool = always,
  show_label~ : Bool = true,
  width~ : Float = 200.0,
) -> @signal.NodeHandle {
  let recording = sc.signal(false)
  let refused = sc.signal("")
  let graph = sc.graph()
  let live = () => recording.get() && enabled()
  let stop = () => {
    recording.set_if_changed(false) |> ignore
    refused.set_if_changed("") |> ignore
  }
  let set = (chord : UInt32) => {
    stop()
    if chord != graph.untrack(value) {
      on_change(chord)
    }
  }
  let take = (chord : UInt32) => {
    let message = validate(chord)
    if message.is_empty() {
      set(chord)
    } else {
      refused.set_if_changed(message) |> ignore
    }
  }
  let caption = () => chord_label(value(), self.driver.primary_mod())
  let outer = self.add_box(sc, parent, part_key(key, 0x4F555445UL), layout={
    ..@engine.LayoutStyle::default().with_w(Pt(width)).with_max_w(Pct(100.0)),
    direction: Column,
    flex_shrink: 0.0,
    gap: 4.0,
  })
  if show_label && !label.is_empty() {
    let text = self.add_text(
      sc,
      outer,
      part_key(key, 0x4C41424CUL),
      () => label,
      size=m => m.label_size_pt,
      color=p => p.text_muted,
    )
    self.driver.set_ax_hidden(text, true) |> ignore
  }
  let row = self.add_box(sc, outer, part_key(key, 0x524F5720UL), layout={
    ..@engine.LayoutStyle::default(),
    direction: Row,
    align_items: Center,
    gap: 6.0,
  })
  let node = self.add_box(sc, row, key)
  node.bind_layout(() => {
    let m = self.metrics.get()
    {
      ..@engine.LayoutStyle::default().with_h(Pt(m.control_h())),
      direction: Row,
      align_items: Center,
      flex_grow: 1.0,
      border_width: 1.0,
      pad_l: m.padding_pt,
      pad_r: m.padding_pt,
    }
  })
  let style = () => {
    self.palette
    .get()
    .input_style(disabled=!enabled(), invalid=!refused.get().is_empty())
  }
  node.bind_paint(() => {
    let paint = style().paint(self.metrics.get().radius(Md))
    Some(
      if live() && refused.get().is_empty() {
        { ..paint, border_color: self.palette.get().focus_ring, }
      } else {
        paint
      },
    )
  })
  node.bind_style_deltas(() => style().deltas(2.0))
  node.bind_control_flags(() => control_flags(enabled(), 0U))
  let hint = () => {
    if live() {
      self.word(PressKeys, "Press keys…")
    } else if caption().is_empty() {
      placeholder.unwrap_or_else(() => {
        self.word(RecordShortcut, "Record shortcut")
      })
    } else if !enabled() {
      // A key cap has no disabled look, so the chord is plain text in the disabled colour.
      if self.driver.direction(sc) is Rtl {
        ltr_literal(caption())
      } else {
        caption()
      }
    } else {
      ""
    }
  }
  @signal.show_in(sc, node, () => !hint().is_empty(), child => {
    let text = self.new_text(child, 0UL, hint, size=m => m.font_size_pt, color=p => {
      if enabled() {
        p.text_muted
      } else {
        p.text_disabled
      }
    })
    self.driver.set_ax_hidden(text, true) |> ignore
    text
  })
  @signal.show_in(sc, node, () => hint().is_empty(), child => {
    let cap = self.new_box(child, 0UL)
    self.kbd(child, cap, caption) |> ignore
    self.driver.set_ax_hidden(cap, true) |> ignore
    cap
  })
  self.driver.set_ax_role(node, Some(Button)) |> ignore
  self.bind_ax_label(sc, node, () => {
    if live() {
      self.word(Recording(label), "\{label}, recording")
    } else if caption().is_empty() {
      self.word(NoShortcut(label), "\{label}, none")
    } else {
      let text = caption()
      self.word(ShortcutLabel(label, text), "\{label}, \{text}")
    }
  })
  let start = () => {
    refused.set_if_changed("") |> ignore
    recording.set_if_changed(true) |> ignore
  }
  let chords : Ref[Array[(UInt32, () -> Unit)]] = Ref([])
  self.driver.on_action(
    node,
    () => {
      if recording.peek() {
        stop()
      } else {
        // An AX press leaves focus where it is, and the keys go to the focused control.
        self.driver.focus_id(node.id()) |> ignore
        start()
      }
    },
    keys=() => {
      guard enabled() else { return [] }
      let clear = [
        (@engine.chord_key(0U, @engine.vk_backspace), () => set(0U)),
        (@engine.chord_key(0U, @engine.vk_forward_delete), () => set(0U)),
      ]
      if recording.peek() {
        if chords.val.is_empty() {
          chords.val = recordable_chords().map(c => (c, () => take(c)))
        }
        [
          (@engine.chord_key(0U, @engine.vk_escape), stop),
          ..clear,
          ..chords.val,
        ]
      } else if value() != 0U {
        [(return_chord(), start), ..clear]
      } else {
        [(return_chord(), start)]
      }
    },
  )
  |> ignore
  self.driver.on_blur(node, stop) |> ignore
  self.driver.on_press_outside(node, () => {
    if recording.peek() {
      stop()
    }
    false
  })
  |> ignore
  self.driver.capture_keys(node, () => recording.peek() && enabled()) |> ignore
  sc.effect(() => if !enabled() || !self.driver.window_active() { stop() })
  @signal.show_in(sc, row, () => enabled() && value() != 0U, child => {
    self.inline_glyph(
      child,
      part_key(key, 0x434C4541UL),
      "×",
      () => self.word(ClearField(label), "Clear \{label}"),
      () => set(0U),
      enabled,
      size=24.0,
    )
  })
  @signal.show_in(sc, outer, () => !refused.get().is_empty(), child => {
    let message = self.new_text(
      child,
      part_key(key, 0x4552524FUL),
      () => refused.get(),
      size=m => m.label_size_pt,
      color=p => p.text_error,
      wrap=true,
    )
    self.driver.set_ax_error_message(message, Some(node)) |> ignore
    message
  })
  node
}
