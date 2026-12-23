///|
/// A short status or count in a pill. `Soft` tints it, `Solid` fills it for the few that must
/// stand out.
pub fn Ui::badge(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  text : () -> String,
  tone~ : () -> Tone = () => Neutral,
  variant~ : ControlVariant = Soft,
  key~ : UInt64 = 0UL,
) -> @signal.NodeHandle {
  let node = self.add_box(sc, parent, key)
  let border : Float = if variant is Outline { 1.0 } else { 0.0 }
  node.bind_layout(() => {
    let m = self.metrics.get()
    {
      ..@engine.LayoutStyle::default(),
      direction: Row,
      align_items: Center,
      justify_content: Center,
      flex_shrink: 0.0,
      border_width: border,
      pad_l: m.space(Sm),
      pad_r: m.space(Sm),
      pad_t: 2.0,
      pad_b: 2.0,
    }
  })
  let style = (p : Palette) => p.control_style(variant, tone=tone())
  node.bind_paint(() => {
    Some(style(self.palette.get()).paint(self.metrics.get().radius(Pill)))
  })
  self.add_text(sc, node, 0UL, text, size=m => m.label_size_pt, color=p => {
    style(p).foreground
  })
  |> ignore
  node
}

///|
/// The keys of a shortcut, drawn as a key cap: `keys` is a label such as `Shortcut::label`.
pub fn Ui::kbd(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  keys : () -> String,
  key~ : UInt64 = 0UL,
) -> @signal.NodeHandle {
  let node = self.add_box(sc, parent, key)
  node.bind_layout(() => {
    let m = self.metrics.get()
    {
      ..@engine.LayoutStyle::default(),
      direction: Row,
      align_items: Center,
      justify_content: Center,
      flex_shrink: 0.0,
      border_width: 1.0,
      pad_l: m.space(Xs) + 1.0,
      pad_r: m.space(Xs) + 1.0,
      pad_t: 1.0,
      pad_b: 1.0,
    }
  })
  node.bind_paint(() => {
    let p = self.palette.get()
    Some({
      ..@engine.PaintStyle::default(),
      bg: p.bg_input,
      border_color: p.border,
      radius: @nb.Corners::all(self.metrics.get().radius(Sm)),
    })
  })
  self.add_text(sc, node, 0UL, keys, size=m => m.label_size_pt, color=p => {
    p.text_muted
  })
  |> ignore
  node
}

///|
/// Upper case for the scripts names are commonly written in. The core library maps ASCII only.
fn upper(c : Char) -> Char {
  let code = c.to_int()
  let mapped = match code {
    0x61..<=0x7A => code - 0x20
    0xE0..<=0xF6 | 0xF8..<=0xFE => code - 0x20
    0xFF => 0x178
    // Latin Extended-A in pairs; the parity turns over inside the block.
    0x100..<=0x130 | 0x132..<=0x137 | 0x14A..<=0x177 => code & -2
    0x139..<=0x148 | 0x179..<=0x17E =>
      if code % 2 == 0 {
        code - 1
      } else {
        code
      }
    0x3AC => 0x386
    0x3AD..<=0x3AF => code - 0x25
    0x3B1..<=0x3C1 | 0x3C3..<=0x3CB => code - 0x20
    0x3CC => 0x38C
    0x3CD | 0x3CE => code - 0x3F
    0x430..<=0x44F => code - 0x20
    0x450..<=0x45F => code - 0x50
    0x561..<=0x586 => code - 0x30
    _ => code
  }
  mapped.to_char().unwrap_or(c)
}

///|
/// The letters that stand for a name: the first character of its first and last words, in upper
/// case for Latin, Greek, Cyrillic and Armenian. An empty name gives "?".
pub fn initials(name : String) -> String {
  let words = name
    .split(" ")
    .map(w => w.to_owned())
    .filter(w => !w.is_empty())
    .to_array()
  let first = (w : String) => {
    match w.iter().next() {
      Some(c) => upper(c).to_string()
      None => ""
    }
  }
  match words {
    [] => "?"
    [only] => first(only)
    [a, .., b] => first(a) + first(b)
  }
}

///|
/// The same name always gets the same tone.
fn name_tone(name : String) -> Tone {
  let tones : FixedArray[Tone] = [Accent, Success, Warning, Danger, Info]
  let mut h = 0
  for c in name {
    h = (h * 31 + c.to_int()) & 0xFFFFFF
  }
  tones[h % tones.length()]
}

///|
/// A round picture of a person, drawn as the initials of `name` on a colour picked by the name.
/// AX reads the name, not the letters.
pub fn Ui::avatar(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  name : () -> String,
  size_pt~ : Float = 32.0,
  key~ : UInt64 = 0UL,
) -> @signal.NodeHandle {
  let node = self.avatar_disc(sc, key, size_pt, name, () => initials(name()), () => {
    name_tone(name())
  })
  parent.append(node) |> ignore
  node
}

///|
/// Not yet in any parent.
fn Ui::avatar_disc(
  self : Ui,
  sc : @signal.Scope,
  key : UInt64,
  size_pt : Float,
  label : () -> String,
  text : () -> String,
  tone : () -> Tone,
) -> @signal.NodeHandle {
  let node = self.new_box(sc, key, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(size_pt)).with_h(Pt(size_pt)),
    direction: Row,
    align_items: Center,
    justify_content: Center,
    flex_shrink: 0.0,
  })
  let style = (p : Palette) => p.control_style(Soft, tone=tone())
  node.bind_paint(() => Some(style(self.palette.get()).paint(size_pt * 0.5)))
  let letters = self.add_text(sc, node, 0UL, text, size=_ => size_pt * 0.4, color=p => {
    style(p).foreground
  })
  self.driver.set_ax_hidden(letters, true) |> ignore
  self.driver.set_ax_role(node, Some(Group)) |> ignore
  self.bind_ax_label(sc, node, label)
  node
}

///|
/// The first `max` people of `names`, then "+N" for the rest, named "N more".
pub fn Ui::avatar_group(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  label : String,
  names : () -> Array[String],
  max~ : Int32 = 4,
  size_pt~ : Float = 32.0,
  key~ : UInt64 = 0UL,
) -> @signal.NodeHandle {
  let max = max.max(1)
  let row = self.add_box(sc, parent, key, layout={
    ..@engine.LayoutStyle::default(),
    direction: Row,
    flex_shrink: 0.0,
    gap: 4.0,
  })
  self.driver.set_ax_role(row, Some(Group)) |> ignore
  self.driver.set_ax_label(row, label) |> ignore
  let people = sc.memo(names)
  for i in 0..<max {
    @signal.show_in(sc, row, () => people.get().length() > i, child => {
      let name = () => people.get().get(i).unwrap_or("")
      self.avatar_disc(child, 0UL, size_pt, name, () => initials(name()), () => {
        name_tone(name())
      })
    })
  }
  let rest = () => people.get().length() - max
  @signal.show_in(sc, row, () => rest() > 0, child => {
    self.avatar_disc(
      child,
      0UL,
      size_pt,
      () => "\{rest()} more",
      () => "+\{rest()}",
      () => Neutral,
    )
  })
  row
}
