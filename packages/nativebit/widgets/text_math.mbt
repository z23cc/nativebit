///|
/// How `Ui::text_view` reads and shows formulas. `@math.markdown()` makes one. A view without it
/// takes `$` as text, and links neither the parser, the layout nor the font of formulas.
struct TextMath {
  syntax : @markdown.MathSyntax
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
  rooms : () -> FormulaRooms
  formulas : (@signal.Scope, Float) -> TextFormulas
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
    show,
    rooms: () => FormulaRooms::new(measure),
    formulas: (sc, size) => TextFormulas::new(sc, size, measure, show),
  }
}

///|
/// The room for the formulas of one view.
priv struct FormulaRooms {
  /// What a formula takes in a text of a size, if it can be shown.
  box : (@markdown.Formula, Float) -> TextBox?
  /// Whether it shows within such a text, with so much room beside the text.
  within : (@markdown.Formula, Float, Float) -> Bool
  /// Begins another text. The answers for the one before go, but for what is in both.
  renew : () -> Unit
  /// Takes the width of the view, and says whether another formula than before is too wide for it.
  set_width : (Float) -> Bool
}

///|
fn FormulaRooms::new(
  measure : (@markdown.Formula, Float) -> TextBox?,
) -> FormulaRooms {
  // By what is written and the size of the text.
  let mut known : Map[(String, Float), TextBox?] = Map([])
  let mut old = known
  let mut width = any_width
  // The most of it that a text needs for a formula, and the least that was too much.
  let mut fits : Float = 0.0
  let mut over = any_width
  let box = (formula : @markdown.Formula, size) => {
    let name = (formula.source, size)
    known.get_or_init(name, () => {
      old.get(name).unwrap_or_else(() => measure(formula, size))
    })
  }
  {
    box,
    within: (formula, size, beside) => {
      guard box(formula, size) is Some(box) else { return false }
      let needs = box.width + beside
      if needs <= width {
        fits = fits.max(needs)
        true
      } else {
        over = over.min(needs)
        false
      }
    },
    renew: () => {
      old = known
      known = Map([])
      fits = 0.0
      over = any_width
    },
    set_width: now => {
      width = now
      now < fits || now >= over
    },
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
  /// Takes the pieces of the text, and gives the run of each formula in it by where that starts.
  update : (Array[@markdown.Inline]) -> Array[(Int32) -> @engine.TextRun]
  /// Puts the formulas on their places in the text, which is in the node, and names the text. One in
  /// a cell has the name of the cell.
  mount : (
    Ui,
    @signal.NodeHandle,
    @signal.NodeHandle,
    () -> Array[@markdown.Inline],
    (Palette) -> @nb.Color,
    Bool,
  ) -> Unit
}

///|
/// Formulas that are written alike look alike, so the first of them takes over the nodes of the
/// first one before. Another formula is a new one, and nothing measured for one is used for another.
fn TextFormulas::new(
  scope : @signal.Scope,
  size : Float,
  measure : (@markdown.Formula, Float) -> TextBox?,
  show : (
    Ui,
    @signal.Scope,
    @signal.NodeHandle,
    @markdown.Formula,
    Float,
    (Palette) -> @nb.Color,
    ((TextBox) -> Unit)?,
  ) -> @signal.NodeHandle,
) -> TextFormulas {
  // By what is written, whether it is in a link, and how many like it stand before it.
  let mut known : Map[(String, Bool, Int32), TextFormula] = Map([])
  let mut next = 0UL
  let keys = scope.signal([])
  let find = key => known.values().find_first(it => it.key == key)
  let update = (inlines : Array[@markdown.Inline]) => {
    let now = Map([])
    let seen : Map[(String, Bool), Int32] = Map([])
    let shown : Array[TextFormula] = []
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
          let it = match known.get(name) {
            Some(old) => { ..old, at, }
            None => {
              next += 1UL
              let none : TextBox = { width: 0.0, ascent: 0.0, descent: 0.0, }
              let room = measure(formula, size).unwrap_or(none)
              { key: next, formula, at, room: scope.signal(room), }
            }
          }
          now[name] = it
          shown.push(it)
          at += object_character.length()
        }
      }
    }
    known = now
    keys.set(shown.map(it => it.key))
    shown.map(it => {
      (start : Int32) => {
        let room = it.room.get()
        @engine.TextRun::inline_box(
          start,
          room.width,
          room.ascent,
          room.descent,
        )
      }
    })
  }
  let mount = (
    ui : Ui,
    node,
    text,
    inlines : () -> Array[@markdown.Inline],
    color,
    in_cell,
  ) => {
    @signal.for_each_in(scope, node, () => keys.get(), (sc, key) => {
      let place = ui.driver.inline_box_place(sc, text, () => {
        find(key).map_or(-1, it => it.at)
      })
      if find(key) is Some({ formula, room, .. }) {
        let color = if formula.link is Some(_) {
          (p : Palette) => p.accent
        } else {
          color
        }
        show(ui, sc, place, formula, size, color, Some(now => room.set(now)))
        |> ignore
      }
      // The name of the text has their TeX, where it stands.
      ui.driver.set_ax_hidden(place, true) |> ignore
      place
    })
    let mut had = false
    scope.effect(() => {
      let inlines = inlines()
      let some = inlines.any(inline => inline is Math(_))
      // A text that is told nothing is left out of a cell that has the same name.
      guard some || had else { return }
      had = some
      if in_cell {
        ui.driver.set_ax_hidden(text, some) |> ignore
      } else {
        let name = if some { text_with(inlines, f => f.tex) } else { "" }
        ui.driver.set_ax_label(text, name) |> ignore
      }
    })
  }
  { update, mount, }
}
