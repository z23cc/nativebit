///|
/// The one node filled with `bg` and the texts on it, after checking that each is readable there.
/// `alone=false` is for a scene that may have more of them: a drop line has the accent colour, which
/// some palettes share.
fn Fx::texts_on(
  self : Fx,
  bg : @nb.Color,
  alone~ : Bool = true,
) -> (@engine.StableId, Array[String]) raise {
  let scene = self.scene()
  let filled : Array[@engine.StableId] = []
  let out : Array[String] = []
  fn visit(id : @engine.StableId, inside : Bool) -> Unit raise {
    if scene.text_of(id) is Some((text, style)) {
      if inside && text != "" {
        assert_contrast(style.color, bg, text)
        out.push(text)
      }
      return
    }
    let filled_here = scene.resolved_paint(id) is Some(paint) && paint.bg == bg
    if filled_here {
      filled.push(id)
    }
    for child in scene.children_ids(id) {
      visit(child, inside || filled_here)
    }
  }
  visit(scene.root_id(), false)
  assert_true(if alone { filled.length() == 1 } else { !filled.is_empty() })
  (filled[0], out)
}

///|
fn contrast_palettes() -> Array[@widgets.Palette] {
  let light = @widgets.Palette::light()
  let dark = @widgets.Palette::dark()
  [
    light,
    dark,
    { ..light, bg_selected: @nb.Color::rgb(235, 238, 249), },
    { ..dark, bg_selected: dark.bg_active, },
  ]
}

///|
test "the active command keeps its texts readable, under the pointer too" {
  for palette in contrast_palettes() {
    let f = layered_fx()
    f.ui.set_palette(palette)
    let model = f.scope.signal({
      ..@widgets.CommandPaletteModel::closed(),
      open: true,
    })
    assert_true(
      f.ui.command_palette(f.scope, 50UL, model, palette_items, _ => ()),
    )
    f.frame()
    f.frame()
    let (row, texts) = f.texts_on(palette.bg_selected)
    assert_eq(texts, ["Open File", "⌘O"])
    let r = f.scene().abs_rect(row).unwrap()
    f.driver.push_pointer(r.x + r.w / 2.0, r.y + r.h / 2.0, Move)
    f.frame()
    assert_eq(f.texts_on(palette.bg_selected), (row, texts))
  }
}

///|
test "the active suggestion of the editor keeps its text readable" {
  for palette in contrast_palettes() {
    let f = layered_fx()
    f.ui.set_palette(palette)
    let ed = @widgets.CodeEditor::new(f.driver, f.scope, "pr", language=MoonBit)
    assist_caret(f, ed, 2)
    let assist = @widgets.EditorAssist::new(f.scope, ed)
    f.ui.code_editor(
      f.scope,
      f.root,
      81UL,
      ed,
      width=400.0,
      height=300.0,
      assist~,
    )
    |> ignore
    f.frame()
    let req = assist.request_completion().unwrap()
    assert_true(assist.publish_completions(req, ["print", "println"]))
    f.frame()
    f.frame()
    assert_eq(f.texts_on(palette.bg_selected).1, ["print"])
  }
}

///|
test "the selected tree row keeps its label and arrow readable" {
  for palette in contrast_palettes() {
    let f = fx(palette~)
    f.ui.tree(f.scope, f.root, 40UL, "Files", () => tree_data(), () => 1UL)
    |> ignore
    f.frame()
    assert_eq(f.texts_on(palette.bg_selected).1, ["▾", "Documents"])
  }
}

///|
test "a translucent selection is judged by what it looks like on its surface" {
  let veil = @nb.Color::rgba(255, 255, 255, 25)
  let palette = { ..@widgets.Palette::dark(), bg_selected: veil, }
  let f = fx(palette~)
  f.ui.tree(f.scope, f.root, 40UL, "Files", () => tree_data(), () => 1UL)
  |> ignore
  f.frame()
  let scene = f.scene()
  let colors : Array[@nb.Color] = []
  fn visit(id : @engine.StableId) -> Unit {
    if scene.text_of(id) is Some(("Documents", style)) {
      colors.push(style.color)
    }
    for child in scene.children_ids(id) {
      visit(child)
    }
  }
  visit(scene.root_id())
  assert_eq(colors.length(), 1)
  // The veil over the dark surface.
  assert_contrast(colors[0], @nb.Color::rgb(39, 46, 63), "Documents")
}

///|
test "a selected grid row and a dragged card keep their text readable" {
  for palette in contrast_palettes() {
    let f = fx(palette~)
    f.ui.data_grid(
      f.scope,
      f.root,
      60UL,
      [@widgets.DataGridColumn::new(1UL, "Name")],
      () => 2,
      viewport_h=80.0,
      i => i.to_uint64() + 1UL,
      k => Some(k.to_int() - 1),
      (sc, cell, row, _, state) => {
        f.ui.data_grid_text(sc, cell, () => "Row \{row}", state) |> ignore
      },
      () => None,
      selection=f.scope.signal(Some(2UL)),
    )
    |> ignore
    f.frame()
    assert_eq(f.texts_on(palette.bg_selected).1, ["Row 1"])
    let g = layered_fx()
    g.ui.set_palette(palette)
    let group = @widgets.SortGroup::new(g.scope, (_, _) => ())
    for i, name in ["One", "Two"] {
      g.ui.sortable(
        p33_slot(g, 10UL + i.to_uint64()),
        group,
        () => { list: 1UL, index: i, },
        () => name,
      )
    }
    g.frame()
    p33_drag_to(g, 10UL, 11UL)
    assert_eq(g.texts_on(palette.bg_selected, alone=false).1, ["One"])
    p33_release(g, 11UL)
  }
}
