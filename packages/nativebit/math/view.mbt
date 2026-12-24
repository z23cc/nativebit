///|
/// The letters of the math font are lower than those of the interface fonts at the same size.
let font_scale : Double = 1.1

///|
/// Room for ink that leans out of the formula at its sides, in em.
let side : Double = 0.2

///|
/// Shows the formulas of a text view: pass it as `math` to `Ui::text_view`.
///
/// `$$...$$` or `\[...\]` around a formula gives it a line of its own. A formula within a line, and
/// one that this package cannot set, shows its source.
pub fn markdown() -> @widgets.TextMath {
  @widgets.TextMath::new(
    @markdown.MathSyntax::tex(),
    accepts=formula => first_try(formula.tex, formula.display) is Some(_),
    show=(ui, sc, parent, formula, size, color) => {
      let shown = View::new(
        ui,
        sc,
        parent,
        formula.tex,
        first_try(formula.tex, formula.display).unwrap_or(nothing),
        formula.display,
        size,
        color,
      )
      shown.stand_in()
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
  match first_try(tex, display) {
    Some(first) =>
      View::new(ui, sc, parent, tex, first, display, size, color).node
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
  words: [],
  items: [],
}

///|
/// Lays the formula out before the host has measured its words. That decides whether it can be shown.
fn first_try(tex : String, display : Bool) -> Formula? {
  Some(
    typeset(tex, display~, measure=word => {
      let mut n = 0.0
      for c in word.text {
        n += if c.to_int() >= 0x1100 { 1.0 } else { 0.56 }
      }
      Some(n * word.size)
    }),
  ) catch {
    _ => None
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
  mut text : @signal.NodeHandle?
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
      let path = formula.path(side * em, base, em)
      canvas.fill(path, Solid(ink))
      weigh(canvas.bitmap, ink)
    },
    alt=tex,
    layout=box_layout(formula.peek(), em),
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
    ui.driver.skip_selection(text) |> ignore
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
    text: None,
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
  (
    Float::from_double(((formula.width + side * 2) * em).ceil()),
    Float::from_double(
      baseline(formula, em) + (formula.descent * em).ceil() + 1,
    ),
  )
}

///|
fn box_layout(formula : Formula, em : Double) -> @engine.LayoutStyle {
  let (w, h) = box_size(formula, em)
  fixed.with_w(Pt(w)).with_h(Pt(h))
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
    format: @engine.TextFormat::new(line_height=h / self.size, letter_spacing=w),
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
        let width = shape.width_pt.to_double() / em
        if word.2.val != Some(width) {
          word.2.val = Some(width)
          changed = true
        }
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
      // Too large with the real widths. What stands there is close.
      _ => self.formula.peek()
    }
    self.formula.set(formula)
    scene.set_layout(self.node.id(), box_layout(formula, em)) |> ignore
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
        x: Float::from_double((at.x + side) * em),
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
