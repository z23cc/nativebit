///|
/// One combination of everything a paragraph's lines and glyph colors depend on.
priv struct ShapeInputs {
  style : TextStyle
  editable : Bool
}

///|
fn shape_input_cases() -> Array[ShapeInputs] {
  let base = ten_pt()
  let red = @nb.Color::rgb(200, 0, 0)
  let dots = base.with_format(max_lines=1, ellipsis=true)
  let styles = [
    base,
    ten_pt(wrap=false),
    ten_pt(wrap=false).with_format(ellipsis=true),
    base.with_format(ellipsis=true),
    base.with_format(max_lines=1),
    base.with_format(max_lines=2),
    base.with_format(align=Center),
    base.with_format(align=End, weight=Bold),
    dots,
    base.with_format(line_height=2.0),
    base.with_format(line_height=2.0, family=Mono),
    base.with_format(weight=Bold),
    base.with_runs([]),
    base.with_runs([TextRun::new(0, 2, color=red)]),
    base.with_format(family=Mono).with_runs([TextRun::new(0, 2, color=red)]),
    dots.with_runs([TextRun::new(1, 3, color=@nb.Color::rgb(0, 0, 200))]),
    base.with_runs([TextRun::new(0, 2, scale=1.5, color=red)]),
    base.with_runs([TextRun::new(0, 2, underline=true)]),
  ]
  let out = []
  for style in styles {
    out.push({ style, editable: false, })
    out.push({ style, editable: true, })
  }
  out
}

///|
/// Moves a live node to `to`, runs included: a style without runs keeps the old ones.
fn ShapeInputs::apply(to : ShapeInputs, scene : Scene, id : StableId) -> Unit {
  ignore(scene.set_text_style(id, to.style))
  ignore(scene.set_text_runs(id, to.style.format.runs.map(runs => runs.raw)))
  ignore(
    scene.set_control_flags(
      id,
      if to.editable {
        ctrl_editable_text
      } else {
        0U
      },
    ),
  )
}

///|
fn StylePort::colors(
  self : StylePort,
  scene : Scene,
  id : StableId,
) -> Array[(UInt32, UInt32, UInt32)] {
  let words = self.words.get_or_default(scene.shaped_of(id).unwrap().shape_id, [])
  let out = []
  for i = 2; i < words.length(); i = i + 5 {
    if (words[i + 2] & 0x10U) != 0U {
      out.push((words[i], words[i + 1], words[i + 4]))
    }
  }
  out
}

///|
test "a changed node shows the lines and colors of a new one" {
  let text = "abcdef gh\nij"
  let cases = shape_input_cases()
  let fresh = cases.map(c => {
    let port = StylePort::new()
    let (scene, id) = style_scene(text, c.style, w=18.0)
    c.apply(scene, id)
    style_frame(scene, port)
    (scene.shaped_of(id).unwrap().lines, port.colors(scene, id))
  })
  for i, from in cases {
    for j, to in cases {
      let port = StylePort::new()
      let (scene, id) = style_scene(text, from.style, w=18.0)
      from.apply(scene, id)
      style_frame(scene, port)
      to.apply(scene, id)
      style_frame(scene, port)
      let got = (scene.shaped_of(id).unwrap().lines, port.colors(scene, id))
      guard got == fresh[j] else {
        fail(
          "case \{i} -> \{j}: \{got.0.length()} lines, colors \{got.1.length()}",
        )
      }
      assert_eq(port.live.length(), 1)
      let count = port.ids.length()
      style_frame(scene, port)
      assert_eq(port.ids.length(), count)
    }
  }
}

///|
test "a color removed in two steps before a layout is gone from the glyphs" {
  let port = StylePort::new()
  let style = ten_pt().with_format(family=Mono)
  let (scene, id) = style_scene("abcdef", style.with_runs([color_run(0)]))
  style_frame(scene, port)
  assert_eq(port.colors(scene, id).length(), 1)
  ignore(scene.set_text_runs(id, Some([])))
  ignore(scene.set_text_runs(id, None))
  style_frame(scene, port)
  assert_eq(port.colors(scene, id), [])
}

///|
test "a color put back before a layout costs no shape" {
  let port = StylePort::new()
  let (scene, id) = style_scene("ab", ten_pt().with_runs([color_run(0)]))
  style_frame(scene, port)
  ignore(scene.set_text_runs(id, Some([color_run(1)])))
  ignore(scene.set_text_runs(id, Some([color_run(0)])))
  style_frame(scene, port)
  assert_eq(port.ids.length(), 1)
}

///|
test "a caller may edit its run array and hand it over again" {
  let port = StylePort::new()
  let runs = [color_run(0)]
  let (scene, id) = style_scene("abcdef", ten_pt().with_runs(runs))
  style_frame(scene, port)
  runs[0] = color_run(1)
  assert_eq(scene.text_runs(id), [color_run(0)])
  assert_true(scene.set_text_style(id, ten_pt().with_runs(runs)))
  style_frame(scene, port)
  assert_eq(scene.text_runs(id), [color_run(1)])
  assert_eq(port.colors(scene, id), [(0U, 2U, color_run(1).color().unwrap().0)])
  runs[0] = color_run(2)
  assert_true(scene.set_text_runs(id, Some(runs)))
  runs[0] = color_run(3)
  assert_true(scene.set_text(id, "abcdefg"))
  assert_eq(scene.text_runs(id), [color_run(2)])
}

///|
test "editable through reconcile shows all of the text again" {
  let dots = ten_pt().with_format(max_lines=1, ellipsis=true)
  let build = (flags : UInt32) => {
    let arena = FrameArena::new()
    let root = arena.push_box(-1, 1UL, p1w_pt(100.0, 100.0), None, -1, -1)
    ignore(
      arena.push_text(
        root,
        2UL,
        LayoutStyle::default().with_w(Pt(18.0)),
        None,
        "abcdef",
        dots,
        -1,
        -1,
        control_flags=flags,
      ),
    )
    arena.set_root(root)
    arena
  }
  let scene = Scene::new()
  let port = StylePort::new()
  let shown = (flags : UInt32) => {
    scene.reconcile(build(flags))
    style_frame(scene, port)
    let id = { idx: 1, gen: scene.slot_gen[1], }
    scene.shaped_of(id).unwrap().lines.map(l => l.utf16_len)
  }
  assert_eq(shown(0U), [2])
  assert_eq(shown(ctrl_editable_text), [3, 3])
  assert_eq(shown(0U), [2])
}

///|
test "a slot keeps nothing of the text it held" {
  let (scene, id) = style_scene("abc", ten_pt().with_runs([color_run(0)]))
  assert_true(scene.remove_subtree(id))
  let next = scene.create_box(44UL, LayoutStyle::default())
  assert_eq(next.idx, id.idx)
  assert_eq(scene.text_runs(next), [])
  assert_true(scene.text_styles[next.idx] == TextStyle::default())
}
