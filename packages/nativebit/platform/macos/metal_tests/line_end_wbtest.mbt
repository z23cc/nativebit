///|
/// The caret at `focus` of a text field `w` wide with 4 pt of padding, from the left edge of the
/// field, and whether it shows. The field had the width `before` first.
fn CutProbe::field_caret(
  self : CutProbe,
  text : String,
  focus : Int32,
  w : Float,
  style : @engine.TextStyle,
  before~ : Float = w,
) -> (Float, Bool) {
  let scene = @engine.Scene::new()
  let sized = (w : Float) => {
    let st = @engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(60.0))
    { ..st, overflow: Clip, pad_l: 4.0, pad_r: 4.0, }
  }
  let root = scene.create_box(
    1UL,
    @engine.LayoutStyle::default().with_w(Pt(300.0)).with_h(Pt(60.0)),
  )
  let field = scene.create_text(2UL, sized(before), text, style)
  ignore(scene.set_control_flags(field, @engine.ctrl_editable_text))
  ignore(scene.set_root_node(root))
  ignore(scene.append_child(root, field))
  scene.layout(300.0, 60.0, self.shaper)
  ignore(scene.set_layout(field, sized(w)))
  scene.layout(300.0, 60.0, self.shaper)
  let edit = {
    ..@engine.TextEditState::new(text~),
    anchor: focus,
    focus,
    affinity: Upstream,
  }
  let colors = @engine.TextOverlayStyle::default()
  let caret = scene
    .apply_text_edit_overlay(
      field,
      edit,
      colors,
      true,
      true,
      300.0,
      60.0,
      self.shaper,
    )
    .unwrap()
  (caret.rect_pt.x, caret.visible)
}

///|
test "a caret in the blanks at the end of a line stays in its field" {
  let probe = CutProbe::new()
  defer probe.app.destroy()
  let align = (align : @engine.TextAlign, wrap : Bool) => {
    sixteen_pt(wrap~).with_format(align~)
  }
  let long = "aaa" + " ".repeat(30)
  let hebrew = "\u{5D0}\u{5D1}\u{5D2}" + " ".repeat(30)
  let wrong = []
  let check = (
    name : String,
    caret : (Float, Bool),
    left : Float,
    right : Float,
  ) => {
    if !caret.1 || caret.0 < left - 0.5 || caret.0 > right + 0.5 {
      wrong.push("\{name}: \{caret.0}, \{caret.1}")
    }
  }
  for a in [@engine.TextAlign::Start, Center, End] {
    for text in [long, long + "bbb", long + "\nbbb"] {
      let caret = probe.field_caret(text, 33, 60.0, align(a, true))
      check("wrapped, \{Debug::to_repr(a)}", caret, 56.0, 56.0)
    }
    check(
      "right to left, \{Debug::to_repr(a)}",
      probe.field_caret(hebrew, 33, 60.0, align(a, true)),
      4.0,
      56.0,
    )
    check(
      "a narrower field, \{Debug::to_repr(a)}",
      probe.field_caret(long, 33, 60.0, align(a, true), before=100.0),
      56.0,
      56.0,
    )
    // A field that does not wrap scrolls to its caret.
    for text in ["a".repeat(33), long, "aaaaaa   ", hebrew] {
      check(
        "one line of \{text.length()}, \{Debug::to_repr(a)}",
        probe.field_caret(text, text.length(), 60.0, align(a, false)),
        0.0,
        59.0,
      )
    }
  }
  assert_eq(wrong, [])
}

///|
test "CoreText leaves the blanks at the end of a line out of alignment" {
  let probe = CutProbe::new()
  defer probe.app.destroy()
  let wrong = []
  for
    word in [
      "aaa", "\u{5D0}\u{5D1}\u{5D2}", "abc \u{5D0}\u{5D1}\u{5D2}", "\u{5D0}\u{5D1}\u{5D2} abc",
    ] {
    for blanks in ["", " ", "   ", "\t", "\u{3000}", "\u{3000} ", "\u{200B}"] {
      for share in [(0.0 : Float), 0.5, 1.0] {
        let align : @engine.TextAlign = if share == 0.0 {
          Start
        } else if share == 0.5 {
          Center
        } else {
          End
        }
        let style = sixteen_pt().with_format(align~)
        let (scene, id) = probe.label(word + blanks + "\nx", 100.0, style)
        let word_rects = scene.text_range_rects(
          probe.shaper,
          id,
          0,
          word.length(),
        )
        let left = word_rects.fold(init=(1000.0 : Float), (x, r) => x.min(r.x))
        let right = word_rects.fold(init=(0.0 : Float), (x, r) => {
          x.max(r.x + r.w)
        })
        let expected = ((100.0 : Float) - (right - left)) * share
        if !near(left, expected) {
          wrong.push(
            "\{word}|\{blanks.escape()}| \{share}: \{left}, not \{expected}",
          )
        }
      }
    }
  }
  assert_eq(wrong, [])
}

///|
test "wrapping that is switched gives text the shape it has when it is new" {
  let probe = CutProbe::new()
  defer probe.app.destroy()
  let wrong = []
  for text in ["aaa", "\u{5D0}\u{5D1}\u{5D2}"] {
    for blanks in ["", " ", "   ", "\u{3000}", "\u{3000} ", "\u{2003}"] {
      for wrap in [true, false] {
        let style = (wrap : Bool) => sixteen_pt(wrap~).with_format(align=End)
        let (fresh, new) = probe.label(text + blanks, 200.0, style(wrap))
        let (scene, id) = probe.label(text + blanks, 200.0, style(!wrap))
        ignore(scene.set_text_style(id, style(wrap)))
        scene.layout(300.0, 100.0, probe.shaper)
        let place = (scene : @engine.Scene, id : @engine.StableId) => {
          let rect = scene.text_range_rects(probe.shaper, id, 0, 3)[0]
          (scene.shaped_of(id).unwrap().width_pt, rect.x)
        }
        let got = place(scene, id)
        let expected = place(fresh, new)
        if !near(got.0, expected.0) || !near(got.1, expected.1) {
          wrong.push(
            "\{text}|\{blanks.escape()}| wrap=\{wrap}: \{got.0} at \{got.1}, not \{expected.0} at \{expected.1}",
          )
        }
      }
    }
  }
  assert_eq(wrong, [])
}
