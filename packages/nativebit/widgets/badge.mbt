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
  let sc = self.driver.physical_scope(sc, node)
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
///
/// `image`, a tracked read, puts a picture over the letters, cut to the circle and filling it. The
/// letters stay while it loads and when it cannot be shown, and the size never changes. It is
/// decoded at about the size it is drawn at, so a long list stays cheap: give files served in
/// several sizes one near `size_pt` too.
pub fn Ui::avatar(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  name : () -> String,
  size_pt~ : Float = 32.0,
  key~ : UInt64 = 0UL,
  image? : () -> @signal.ImageSource,
) -> @signal.NodeHandle {
  let node = self.avatar_disc(
    sc,
    key,
    size_pt,
    name,
    () => initials(name()),
    () => name_tone(name()),
    image?=image.map(f => () => Some(f())),
  )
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
  image? : () -> @signal.ImageSource?,
) -> @signal.NodeHandle {
  let node = self.new_box(sc, key, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(size_pt)).with_h(Pt(size_pt)),
    direction: Row,
    align_items: Center,
    justify_content: Center,
    flex_shrink: 0.0,
    overflow: if image is Some(_) {
      Clip
    } else {
      Visible
    },
  })
  let pictured = image.map(_ => sc.signal(false))
  let style = (p : Palette) => p.control_style(Soft, tone=tone())
  node.bind_paint(() => Some(style(self.palette.get()).paint(size_pt * 0.5)))
  let letters = self.add_text(
    sc,
    node,
    0UL,
    () => if pictured is Some(on) && on.get() { "" } else { text() },
    size=_ => size_pt * 0.4,
    color=p => style(p).foreground,
  )
  self.driver.set_ax_hidden(letters, true) |> ignore
  if image is Some(image) && pictured is Some(pictured) {
    self.avatar_picture(sc, node, size_pt, image, pictured)
  }
  self.driver.set_ax_role(node, Some(Group)) |> ignore
  self.bind_ax_label(sc, node, label)
  node
}

///|
/// Lays the picture of `image` over `disc` while there is one; `pictured` says whether it shows.
fn Ui::avatar_picture(
  self : Ui,
  sc : @signal.Scope,
  disc : @signal.NodeHandle,
  size_pt : Float,
  image : () -> @signal.ImageSource?,
  pictured : @signal.Signal[Bool],
) -> Unit {
  self.scene().set_control_flags(disc.id(), @engine.ctrl_clip_rounded) |> ignore
  let max_side = avatar_max_side(
    size_pt,
    match self.driver.surface_host() {
      Some(host) => host.device_scale()
      None => 2.0
    },
  )
  let has = sc.memo(() => image() is Some(_))
  @signal.show_in(sc, disc, () => has.get(), s => {
    let picture = self.new_box(s, 0UL)
    let status = self.driver.bind_image(
      picture,
      () => image().unwrap_or(Key("")),
      max_side~,
      frame=disc,
    )
    s.effect(() => pictured.set_if_changed(status() is Shown(_)) |> ignore)
    s.on_cleanup(() => pictured.set_if_changed(false) |> ignore)
    picture.bind_layout(() => {
      let (w, h) = match status() {
        Shown(info) =>
          Cover.size(
            (size_pt, size_pt),
            (Float::from_int(info.width_px), Float::from_int(info.height_px)),
          )
        _ => (0.0, 0.0)
      }
      // Laid out as large as the disc whatever sticks out, so it is centred without the letters.
      let over = (side : Float) => {
        if w > 0.0 {
          (size_pt - side) * 0.5
        } else {
          0.0
        }
      }
      {
        ..@engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h)),
        flex_shrink: 0.0,
        margin_l: over(w),
        margin_r: over(w),
        margin_t: over(h),
        margin_b: over(h),
      }
    })
    picture
  })
}

///|
/// The longest side to decode a picture at that fills a circle of `size_pt`: room for one half as
/// long again as it is wide, in steps, so that avatars of nearly one size share a decode.
fn avatar_max_side(size_pt : Float, scale : Float) -> Int32 {
  let want = @nb.sanitize_float(size_pt * scale * 1.5)
  let mut side = 32
  while Float::from_int(side) < want && side < 2048 {
    side = side * 2
  }
  side
}

///|
/// The first `max` people of `names`, then "+N" for the rest, named "N more". `images` has the
/// picture of each name at the same place, `None` or nothing at all for one without
/// (`Ui::avatar`).
pub fn Ui::avatar_group(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  label : String,
  names : () -> Array[String],
  max~ : Int32 = 4,
  size_pt~ : Float = 32.0,
  key~ : UInt64 = 0UL,
  images? : () -> Array[@signal.ImageSource?],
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
      self.avatar_disc(
        child,
        0UL,
        size_pt,
        name,
        () => initials(name()),
        () => name_tone(name()),
        image?=images.map(f => () => f().get(i).unwrap_or(None)),
      )
    })
  }
  let rest = () => people.get().length() - max
  @signal.show_in(sc, row, () => rest() > 0, child => {
    self.avatar_disc(
      child,
      0UL,
      size_pt,
      () => {
        let n = rest()
        self.word(More(n), "\{n} more")
      },
      () => "+\{rest()}",
      () => Neutral,
    )
  })
  row
}
