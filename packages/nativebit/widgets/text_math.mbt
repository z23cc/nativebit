///|
/// How `Ui::text_view` reads and shows formulas. `@math.markdown()` makes one. A view without it
/// shows their source, and nothing about formulas is linked.
struct TextMath {
  syntax : @markdown.MathSyntax
  measure : (@markdown.Formula, Float) -> TextBox?
  show : (
    Ui,
    @signal.Scope,
    @signal.NodeHandle,
    @markdown.Formula,
    Float,
    (Palette) -> @nb.Color,
    ((TextBox) -> Unit)?,
  ) -> @signal.NodeHandle
  // Held here and not called by name, so that a view without formulas does not link them.
  run : (Int32, Float, Float, Float) -> @engine.TextRun
  place : (@signal.SceneDriver, @signal.Scope, @signal.NodeHandle, () -> Int32) -> @signal.NodeHandle
}

///|
/// The room of a formula in a line of text, in points, as `TextRun::inline_box` takes it.
#derive(Eq)
pub(all) struct TextBox {
  width : Float
  ascent : Float
  descent : Float
}

///|
/// `syntax` finds the formulas. `measure` gives the room that one needs in a text of so many points,
/// or `None` when it cannot be shown: then its source is. The room may turn out smaller than that.
///
/// `show` adds the nodes of a formula to the parent it is given, for a text of this size and in this
/// color. The nodes are made again for another formula.
/// - One in a line of text gets a function to call when its room is another than `measure` said. Its
///   parent begins at the top left corner of that room. The answer is not used.
/// - One with a line of its own answers with a text node as large as the formula and with the
///   character U+FFFC in it. The selection takes the formula for that one character.
pub fn TextMath::new(
  syntax : @markdown.MathSyntax,
  measure~ : (@markdown.Formula, Float) -> TextBox?,
  show~ : (
    Ui,
    @signal.Scope,
    @signal.NodeHandle,
    @markdown.Formula,
    Float,
    (Palette) -> @nb.Color,
    ((TextBox) -> Unit)?,
  ) -> @signal.NodeHandle,
) -> TextMath {
  {
    syntax,
    measure,
    show,
    run: (at, width, ascent, descent) => {
      @engine.TextRun::inline_box(at, width, ascent, descent)
    },
    place: (driver, sc, text, at) => driver.inline_box_place(sc, text, at),
  }
}

///|
/// A formula in the middle of its line. One that is wider than the view scrolls sideways.
fn TextViewBuild::formula(
  self : TextViewBuild,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  formula : @markdown.Formula,
  soft : Bool,
) -> Unit {
  guard self.rows.math is Some(math) else { return }
  let view = self.sideways(sc, parent, () => "")
  let line = self.ui.add_box(sc, view, 0UL, layout={
    ..@engine.LayoutStyle::default(),
    direction: Row,
    justify_content: Center,
    flex_grow: 1.0,
    flex_shrink: 0.0,
    // The scroll bar runs under it.
    pad_t: 4.0,
    pad_b: 8.0,
  })
  let color = (p : Palette) => if soft { p.text_muted } else { p.text_primary }
  let text = (math.show)(self.ui, sc, line, formula, text_size, color, None)
  self.add_leaf(sc, key, text)
}

///|
/// A formula within a text.
priv struct TextFormula {
  key : UInt64
  formula : @markdown.Formula
  /// Where it is now.
  at : Int32
  room : @signal.Signal[TextBox]
}

///|
/// The formulas within one text.
priv struct TextFormulas {
  math : TextMath
  scope : @signal.Scope
  size : Float
  /// By what is written, whether it is in a link, and how many like it stand before it.
  mut known : Map[(String, Bool, Int32), TextFormula]
  mut next : UInt64
  keys : @signal.Signal[Array[UInt64]]
}

///|
/// Formulas that are written alike look alike, so the first of them takes over the nodes of the
/// first one before. Another formula is a new one, and nothing measured for one is used for another.
fn TextFormulas::update(
  self : TextFormulas,
  inlines : Array[@markdown.Inline],
) -> Array[TextFormula] {
  let now = Map([])
  let seen : Map[(String, Bool), Int32] = Map([])
  let shown = []
  let mut at = 0
  for inline in inlines {
    match inline {
      Text(span) => at += span.text.length()
      Image(image) => at += image.alt.length()
      Math(formula) => {
        let like = (formula.source, formula.link is Some(_))
        let n = seen.get(like).unwrap_or(0)
        seen[like] = n + 1
        let name = (like.0, like.1, n)
        let it = match self.known.get(name) {
          Some(old) => { ..old, at, }
          None => {
            self.next += 1UL
            let none : TextBox = { width: 0.0, ascent: 0.0, descent: 0.0, }
            let room = (self.math.measure)(formula, self.size).unwrap_or(none)
            { key: self.next, formula, at, room: self.scope.signal(room), }
          }
        }
        now[name] = it
        shown.push(it)
        at += object_character.length()
      }
    }
  }
  self.known = now
  self.keys.set(shown.map(it => it.key))
  shown
}

///|
/// Puts the formulas of a text on their places in it.
fn TextFormulas::mount(
  self : TextFormulas,
  ui : Ui,
  node : @signal.NodeHandle,
  text : @signal.NodeHandle,
  color : (Palette) -> @nb.Color,
) -> Unit {
  let find = key => self.known.values().find_first(it => it.key == key)
  @signal.for_each_in(self.scope, node, () => self.keys.get(), (sc, key) => {
    let place = (self.math.place)(ui.driver, sc, text, () => {
      find(key).map_or(-1, it => it.at)
    })
    if find(key) is Some({ formula, room, .. }) {
      let color = if formula.link is Some(_) {
        (p : Palette) => p.accent
      } else {
        color
      }
      (self.math.show)(
        ui,
        sc,
        place,
        formula,
        self.size,
        color,
        Some(now => room.set(now)),
      )
      |> ignore
    }
    // The name of the text has their TeX, where it stands.
    ui.driver.set_ax_hidden(place, true) |> ignore
    place
  })
}
