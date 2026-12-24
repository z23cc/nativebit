///|
/// How `Ui::text_view` reads and shows formulas. `@math.markdown()` makes one. A view without it
/// shows their source, and nothing about formulas is linked.
struct TextMath {
  syntax : @markdown.MathSyntax
  accepts : (@markdown.Formula, Float) -> Bool
  show : (
    Ui,
    @signal.Scope,
    @signal.NodeHandle,
    @markdown.Formula,
    Float,
    (Palette) -> @nb.Color,
  ) -> @signal.NodeHandle
}

///|
/// `syntax` finds the formulas and `accepts` says which of them can be shown in a text of so many
/// points. The others show their source. It is asked once for each formula of a text.
///
/// `show` adds the nodes of one it accepts to the parent it is given, for a text of this size and in
/// this color, and returns a text node as large as the formula with the character U+FFFC in it. The
/// selection takes the formula for that one character. The nodes are made again for another formula.
pub fn TextMath::new(
  syntax : @markdown.MathSyntax,
  accepts~ : (@markdown.Formula, Float) -> Bool,
  show~ : (
    Ui,
    @signal.Scope,
    @signal.NodeHandle,
    @markdown.Formula,
    Float,
    (Palette) -> @nb.Color,
  ) -> @signal.NodeHandle,
) -> TextMath {
  { syntax, accepts, show, }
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
  let text = (math.show)(self.ui, sc, line, formula, text_size, p => {
    if soft {
      p.text_muted
    } else {
      p.text_primary
    }
  })
  self.add_leaf(sc, key, text)
}
