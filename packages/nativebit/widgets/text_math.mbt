///|
/// How `Ui::text_view` reads and shows formulas. `@math.markdown()` makes one. A view without it
/// takes `$` as text, and links neither the parser, the layout nor the font of formulas.
struct TextMath {
  syntax : @markdown.MathSyntax
  show : ShowFormula
  // Held here and not called by name, so that a view without formulas does not link them.
  rooms : () -> FormulaRooms
  formulas : (@signal.Scope, Float, FormulaRooms) -> TextFormulas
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
/// Adds the nodes of a formula to the parent it is given, for a text of this size and in this color.
/// The nodes are made again for another formula.
/// - One in a line of text gets a function to call with its real room, as soon as that is known. That
///   room decides whether it fits in the view. Its parent begins at the top left corner of the room.
///   The answer is not used.
/// - One with a line of its own answers with a text node as large as the formula and with the
///   character U+FFFC in it. The selection takes the formula for that one character.
pub type ShowFormula = (
  Ui,
  @signal.Scope,
  @signal.NodeHandle,
  @markdown.Formula,
  Float,
  (Palette) -> @nb.Color,
  ((TextBox) -> Unit)?,
) -> @signal.NodeHandle

///|
/// `syntax` finds the formulas. `measure` gives the room that one needs in a text of so many points,
/// or `None` when it cannot be shown: then its source is. The room may turn out smaller than that.
pub fn TextMath::new(
  syntax : @markdown.MathSyntax,
  measure~ : (@markdown.Formula, Float) -> TextBox?,
  show~ : ShowFormula,
) -> TextMath {
  {
    syntax,
    show,
    rooms: () => FormulaRooms::new(measure),
    formulas: (sc, size, rooms) => TextFormulas::new(sc, size, rooms, show),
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
  /// Takes the real room of a formula, and says whether that is another than before.
  tell : (@markdown.Formula, Float, TextBox) -> Bool
}

///|
fn FormulaRooms::new(
  measure : (@markdown.Formula, Float) -> TextBox?,
) -> FormulaRooms {
  // By what is written and the size of the text, and whether that is its real room.
  let mut known : Map[(String, Float), (TextBox?, Bool)] = Map([])
  let mut old = known
  let mut width = any_width
  // The most of it that a text needs for a formula, and the least that was too much.
  let mut fits : Float = 0.0
  let mut over = any_width
  // Whether a formula shows that may be too wide, and whether one was measured since.
  let mut doubt = false
  let mut told = false
  let find = (formula : @markdown.Formula, size) => {
    let name = (formula.source, size)
    known.get_or_init(name, () => {
      old.get(name).unwrap_or_else(() => (measure(formula, size), false))
    })
  }
  {
    box: (formula, size) => find(formula, size).0,
    within: (formula, size, beside) => {
      guard find(formula, size) is (Some(box), real) else { return false }
      let needs = box.width + beside
      if needs <= width {
        fits = fits.max(needs)
        true
      } else if real {
        over = over.min(needs)
        false
      } else {
        // Only a formula that shows gets its real room.
        doubt = true
        true
      }
    },
    renew: () => {
      old = known
      known = Map([])
      fits = 0.0
      over = any_width
      doubt = false
    },
    set_width: now => {
      width = now.max(0.0)
      let stale = width < fits || width >= over || (doubt && told)
      told = false
      stale
    },
    tell: (formula, size, box) => {
      let was = find(formula, size)
      known[(formula.source, size)] = (Some(box), true)
      told = told || !was.1
      was.0 != Some(box)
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
  let (_, line) = self.wide_line(sc, parent)
  let color = (p : Palette) => if soft { p.text_muted } else { p.text_primary }
  let text = (math.show)(self.ui, sc, line, formula, text_size, color, None)
  self.add_leaf(sc, key, text)
}

///|
/// A line that scrolls sideways when what stands in the middle of it is wider, and what scrolls it.
fn TextViewBuild::wide_line(
  self : TextViewBuild,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
) -> (@signal.NodeHandle, @signal.NodeHandle) {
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
  (view, line)
}

///|
/// The formulas within one text.
priv struct TextFormulas {
  /// Takes the pieces of the text, and gives the run of each formula in it by where that starts.
  update : (Array[@markdown.Inline]) -> Array[(Int32) -> @engine.TextRun]
  /// Puts the formulas on their places in the text, and names it. One in a cell has the name of the
  /// cell.
  mount : (
    Ui,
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
  rooms : FormulaRooms,
  show : ShowFormula,
) -> TextFormulas {
  // The key of each, by what is written, whether it is in a link, and how many like it stand before.
  let mut known : Map[(String, Bool, Int32), UInt64] = Map([])
  let mut next = 0UL
  // The formulas by their keys, in order, and where they are. Nothing is held for one that is gone.
  let placed : @signal.Signal[Map[UInt64, (@markdown.Formula, Int32)]] = scope.signal(
    Map([]),
  )
  // Moves when one of them gets another room.
  let resized = scope.signal(0)
  let update = (inlines : Array[@markdown.Inline]) => {
    let now = Map([])
    let seen : Map[(String, Bool), Int32] = Map([])
    let shown = Map([])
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
          let key = known
            .get(name)
            .unwrap_or_else(() => {
              next += 1UL
              next
            })
          now[name] = key
          shown[key] = (formula, at)
          at += object_character.length()
        }
      }
    }
    known = now
    placed.set(shown)
    shown
    .values()
    .to_array()
    .map(it => {
      (start : Int32) => {
        resized.get() |> ignore
        let none : TextBox = { width: 0.0, ascent: 0.0, descent: 0.0, }
        let { width, ascent, descent, } = (rooms.box)(it.0, size).unwrap_or(
          none,
        )
        @engine.TextRun::inline_box(start, width, ascent, descent)
      }
    })
  }
  let mount = (
    ui : Ui,
    text,
    inlines : () -> Array[@markdown.Inline],
    color,
    in_cell,
  ) => {
    @signal.for_each_in(scope, text, () => placed.get().keys().to_array(), (
      sc,
      key,
    ) => {
      let place = ui.driver.inline_box_place(sc, text, () => {
        placed.get().get(key).map_or(-1, it => it.1)
      })
      if placed.peek().get(key) is Some((formula, _)) {
        let color = if formula.link is Some(_) {
          (p : Palette) => p.accent
        } else {
          color
        }
        let tell = room => {
          if (rooms.tell)(formula, size, room) {
            resized.update(n => n + 1)
          }
        }
        show(ui, sc, place, formula, size, color, Some(tell)) |> ignore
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
