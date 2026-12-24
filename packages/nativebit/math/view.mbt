///|
/// The letters of the math font are lower than those of the interface fonts at the same size.
let font_scale : Double = 1.1

///|
/// Room at the sides of a formula in em, more where its ink stands out further.
let side : Double = 0.2

///|
/// The longest side of a formula in points. One canvas holds all of it, and at 5 pixels to a point
/// it stays below the 8,192 that a browser allows.
let max_side : Float = 1600.0

///|
/// About 50 MB of pixels at 4 to a point.
let max_area : Float = 800000.0

///|
/// Shows the formulas of a text view: pass it as `math` to `Ui::text_view`.
///
/// `$...$` or `\(...\)` around a formula leaves it in its line, `$$...$$` or `\[...\]` gives it one of
/// its own. A formula that this package cannot set shows its source.
pub fn markdown() -> @widgets.TextMath {
  @widgets.TextMath::new(
    @markdown.MathSyntax::tex(),
    measure=(formula, size) => {
      first_try(formula.tex, formula.display, size).map(first => {
        room(first, size.to_double() * font_scale)
      })
    },
    show=(ui, sc, parent, formula, size, color, resize) => {
      let shown = View::new(
        ui,
        sc,
        parent,
        formula.tex,
        first_try(formula.tex, formula.display, size).unwrap_or(nothing),
        formula.display,
        size,
        color,
        resize~,
      )
      if resize is None {
        shown.stand_in()
      } else {
        shown.node
      }
    },
  )
}

///|
/// A formula on its own, for a text of `size` points. TeX that this package cannot set shows as it is
/// written.
pub fn formula(
  ui : @widgets.Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  tex : String,
  display~ : Bool = true,
  size~ : Float = 15.0,
  color~ : (@widgets.Palette) -> @nb.Color = p => p.text_primary,
) -> @signal.NodeHandle {
  match first_try(tex, display, size) {
    Some(first) => {
      let shown = View::new(ui, sc, parent, tex, first, display, size, color)
      // A text view selects a formula as one character. Here nothing stands for all of it.
      for word in shown.words {
        ui.driver.skip_selection(word.0) |> ignore
      }
      shown.node
    }
    None =>
      ui.text(
        sc,
        parent,
        () => tex,
        size~,
        color~,
        wrap=true,
        format=@engine.TextFormat::new(family=Mono),
      )
  }
}

///|
let nothing : Formula = {
  width: 0,
  ascent: 0,
  descent: 0,
  left: 0,
  right: 0,
  words: [],
  items: [],
}

///|
/// The most room that a word gets. The letters of interface fonts are narrower.
fn widest(word : Word) -> Double {
  1.4 * word.text.char_length().to_double() * word.size
}

///|
/// Lays the formula out before the host has measured its words. That decides whether it can be shown,
/// so it takes the words as wide as they can be: the measured formula is never too large.
fn first_try(tex : String, display : Bool, size : Float) -> Formula? {
  let formula = typeset(tex, display~, measure=word => Some(widest(word))) catch {
    _ => return None
  }
  let (w, h) = box_size(formula, size.to_double() * font_scale)
  if w <= max_side && h <= max_side && w * h <= max_area {
    Some(formula)
  } else {
    None
  }
}

///|
priv struct View {
  ui : @widgets.Ui
  scope : @signal.Scope
  node : @signal.NodeHandle
  tex : String
  display : Bool
  size : Float
  formula : @signal.Signal[Formula]
  /// The texts the host draws, and how wide the formula was laid out for.
  words : Array[(@signal.NodeHandle, Word, Ref[Double?])]
  /// Hears the room of a formula that is in a line of text.
  resize : ((@widgets.TextBox) -> Unit)?
  mut text : @signal.NodeHandle?
  /// The width that the host's font gives U+FFFC in it, in points.
  mut own : Float
}

///|
fn View::new(
  ui : @widgets.Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  tex : String,
  first : Formula,
  display : Bool,
  size : Float,
  color : (@widgets.Palette) -> @nb.Color,
  resize~ : ((@widgets.TextBox) -> Unit)? = None,
) -> View {
  let formula = sc.signal(first)
  let em = size.to_double() * font_scale
  let node = @graphics.drawing(
    ui,
    sc,
    parent,
    (canvas, w, _) => {
      let formula = formula.get()
      let ink = color(ui.palette.get())
      // On a whole pixel, so that all bars at one height are equally sharp.
      let scale = canvas.bitmap.width_px.to_double() / w
      let base = (baseline(formula, em) * scale).round() / scale
      formula.fill(canvas, formula.left.max(side) * em, base, em, ink)
      weigh(canvas.bitmap, ink)
    },
    alt=tex,
    layout=box_layout(first, em, resize is Some(_)),
    keep=false,
  )
  let words = first.words.map(word => {
    let text = ui.text(
      sc,
      node,
      () => word.text,
      size=size * Float::from_double(word.size),
      color~,
      format=@engine.TextFormat::new(
        weight=if word.bold { Bold } else { Regular },
        italic=word.italic,
      ),
      layout=fixed,
    )
    ui.driver.set_ax_hidden(text, true) |> ignore
    (text, word, Ref(None))
  })
  let view : View = {
    ui,
    scope: sc,
    node,
    tex,
    display,
    size,
    formula,
    words,
    resize,
    text: None,
    own: 0.0,
  }
  // Without words of the host there is nothing left to measure.
  if words.is_empty() && resize is Some(resize) {
    resize(room(first, em))
  }
  ui.driver.on_layout(node, _ => view.settle()) |> ignore
  view
}

///|
let fixed : @engine.LayoutStyle = {
  ..@engine.LayoutStyle::default(),
  flex_shrink: 0.0,
  align_self: Start,
}

///|
fn View::em(self : View) -> Double {
  self.size.to_double() * font_scale
}

///|
/// The baseline of a formula in its box, in points from the top.
fn baseline(formula : Formula, em : Double) -> Double {
  (formula.ascent * em).ceil() + 1
}

///|
/// The box in whole points, so that its pixels are those of the window.
fn box_size(formula : Formula, em : Double) -> (Float, Float) {
  let sides = formula.left.max(side) + formula.right.max(side)
  (
    Float::from_double(((formula.width + sides) * em).ceil()),
    Float::from_double(
      baseline(formula, em) + (formula.descent * em).ceil() + 1,
    ),
  )
}

///|
/// The room of the formula in a line of text, without that of its box for ink that stands out.
fn room(formula : Formula, em : Double) -> @widgets.TextBox {
  {
    width: Float::from_double(formula.width * em),
    ascent: Float::from_double(baseline(formula, em) - 1),
    descent: Float::from_double((formula.descent * em).ceil()),
  }
}

///|
/// The box, and in a line of text (`inline`) around the room there.
fn box_layout(
  formula : Formula,
  em : Double,
  inline : Bool,
) -> @engine.LayoutStyle {
  let (w, h) = box_size(formula, em)
  let layout = fixed.with_w(Pt(w)).with_h(Pt(h))
  if inline {
    {
      ..layout,
      margin_l: -Float::from_double(formula.left.max(side) * em),
      margin_t: -1.0,
    }
  } else {
    layout
  }
}

///|
/// The text node that stands for the formula in a selection: one character, as large as the formula.
fn View::stand_in(self : View) -> @signal.NodeHandle {
  let text = @signal.NodeHandle::text(
    self.scope,
    self.ui.driver.scene(),
    0UL,
    "\u{FFFC}",
    style=self.stand_in_style(),
    layout=fixed,
  )
  self.node.append(text) |> ignore
  self.ui.driver.set_ax_hidden(text, true) |> ignore
  self.text = Some(text)
  text
}

///|
fn View::stand_in_style(self : View) -> @engine.TextStyle {
  let (w, h) = box_size(self.formula.peek(), self.em())
  {
    font_size_pt: self.size,
    color: @nb.Color::transparent(),
    wrap: false,
    format: @engine.TextFormat::new(
      line_height=h / self.size,
      letter_spacing=w - self.own,
    ),
  }
}

///|
/// Runs after each layout: lays the formula out again when a word turns out to have another width,
/// and puts the nodes in it in their places.
fn View::settle(self : View) -> Bool {
  let scene = self.ui.driver.scene()
  let em = self.em()
  let graph = self.ui.driver.graph()
  let mut changed = false
  if !graph.is_write_gate_closed() {
    for word in self.words {
      if scene.shaped_of(word.0.id()) is Some(shape) {
        let width = (shape.width_pt.to_double() / em).min(widest(word.1))
        if word.2.val != Some(width) {
          word.2.val = Some(width)
          changed = true
        }
      }
    }
    if self.text is Some(text) &&
      scene.shaped_of(text.id()) is Some(shape) &&
      scene.text_of(text.id()) is Some((_, style)) {
      let own = (shape.width_pt - style.format.letter_spacing).max(0.0)
      if (own - self.own).abs() > 0.01 {
        self.own = own
        scene.set_text_style(text.id(), self.stand_in_style()) |> ignore
        changed = true
      }
    }
  }
  if changed && self.words.all(word => word.2.val is Some(_)) {
    let formula = typeset(self.tex, display=self.display, measure=word => {
      self.words
      .iter()
      .find_first(known => {
        known.1.text == word.text &&
        known.1.bold == word.bold &&
        known.1.italic == word.italic &&
        known.1.size == word.size
      })
      .bind(known => known.2.val)
    }) catch {
      _ => self.formula.peek()
    }
    self.formula.set(formula)
    scene.set_layout(
      self.node.id(),
      box_layout(formula, em, self.resize is Some(_)),
    )
    |> ignore
    if self.resize is Some(resize) {
      resize(room(formula, em))
    }
    if self.text is Some(text) {
      scene.set_text_style(text.id(), self.stand_in_style()) |> ignore
    }
  }
  let formula = self.formula.peek()
  let base = Float::from_double(baseline(formula, em))
  for i, word in self.words {
    if scene.shaped_of(word.0.id()) is Some(shape) &&
      shape.lines is [line, ..] &&
      scene.layout_rect(word.0.id()) is Some(rect) {
      let at = formula.words[i]
      scene.set_layout_rect(word.0.id(), {
        ..rect,
        x: Float::from_double((at.x + formula.left.max(side)) * em),
        y: base - Float::from_double(at.y * em) - line.baseline_y_pt,
      })
    }
  }
  if self.text is Some(text) && scene.layout_rect(text.id()) is Some(rect) {
    scene.set_layout_rect(text.id(), { ..rect, x: 0.0, y: 0.0, })
  }
  changed
}

///|
/// The exponent that the native hosts put on the coverage of black text. They blend in linear light,
/// where dark letters would come out thin (`nb_apple_metal.m`, `nb_win_d3d11.cpp`).
#cfg(target="native")
let dark_gamma : Double = 0.46

///|
/// The browser draws its text without a curve.
#cfg(not(target="native"))
let dark_gamma : Double = 1.0

///|
/// Gives the edges of the letters the weight that the host gives those of the text around them.
fn weigh(bitmap : @vector.Bitmap, ink : @nb.Color) -> Unit {
  let linear = (v : Int32) => {
    let v = v.to_double() / 255
    if v <= 0.04045 {
      v / 12.92
    } else {
      @core_math.pow((v + 0.055) / 1.055, 2.4)
    }
  }
  let light = 0.2126 * linear(ink.r()) +
    0.7152 * linear(ink.g()) +
    0.0722 * linear(ink.b())
  let t = (light * 2).min(1)
  let gamma = dark_gamma + (1 - dark_gamma) * t * t * (3 - 2 * t)
  let most = ink.a()
  guard most > 0 && gamma < 1 else { return }
  let curve = FixedArray::makei(most + 1, a => {
    let part = a.to_double() / most.to_double()
    (@core_math.pow(part, gamma) * most.to_double()).round().to_int()
  })
  let bytes = bitmap.bytes
  for i = 3; i < bytes.length(); i = i + 4 {
    let a = bytes[i].to_int()
    if a > 0 && a < most {
      let to = curve[a]
      bytes[i] = to.to_byte()
      for j in (i - 3)..<i {
        bytes[j] = ((bytes[j].to_int() * to + a / 2) / a).min(to).to_byte()
      }
    }
  }
}
