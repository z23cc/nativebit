///|
test "equal sides are a plain box, including its wire bytes" {
  let draw = (bordered : Bool) => {
    let (f, pixels) = picture_fx()
    let color = @nb.Color::rgba(60, 120, 180, 192)
    let layout = @engine.LayoutStyle::default().with_w(Pt(80)).with_h(Pt(50))
    let node = if bordered {
      f.ui.bordered(
        f.scope,
        f.root,
        _ => @widgets.Border::all(4, color),
        layout~,
      )
    } else {
      f.ui.surface(f.scope, f.root, layout={ ..layout, border_width: 4, }, paint=_ => {
        ..@engine.PaintStyle::default(),
        border_color: color,
      })
    }
    f.picture_frames()
    assert_eq(f.scene().children_ids(node.id()).length(), 0)
    assert_eq(pixels.create_count(), 0)
    f
    .scene()
    .encode_ext(
      480,
      640,
      1,
      @nb.Color::rgb(255, 255, 255),
      @engine.host_cap_all,
    )
  }
  assert_eq(draw(true), draw(false))
}

///|
test "different edges meet on the miter, clip their contents and leave the outer hit box" {
  let (f, pixels) = picture_fx()
  let red = @nb.Color::rgb(255, 0, 0)
  let blue = @nb.Color::rgb(0, 0, 255)
  let outer = f.ui.bordered(
    f.scope,
    f.root,
    _ => {
      @widgets.Border::new(
        top=(4, red),
        left=(8, blue),
        right=(3, blue),
        bottom=(6, red),
      )
    },
    layout=@engine.LayoutStyle::default().with_w(Pt(90)).with_h(Pt(50)),
    paint=_ => {
      ..@engine.PaintStyle::default(),
      shadows: [@engine.Shadow::new(red, blur_pt=2)],
    },
    content=inner => {
      f.ui.surface(f.scope, inner, layout={
        ..@engine.LayoutStyle::default().with_w(Pt(120)).with_h(Pt(99)),
        flex_shrink: 0,
      })
      |> ignore
    },
  )
  f.scene().set_action(outer.id(), 1, 1) |> ignore
  f.scene().set_control_flags(outer.id(), @engine.ctrl_focusable) |> ignore
  f.ui.bind_focus_ring(outer)
  f.picture_frames()
  let s = f.scene()
  let body = s.children_ids(outer.id())[0]
  s.apply_key(@engine.vk_tab, 0U, Down, false, "") |> ignore
  assert_eq(s.focused_id(), outer.id())
  assert_eq(s.resolved_paint(outer.id()).unwrap().outline_width_pt, 2)
  assert_eq(s.resolved_paint(body).unwrap().outline_width_pt, 0)
  let r = s.layout_rect(body).unwrap()
  assert_eq((r.x, r.y, r.w, r.h), (8, 4, 79, 40))
  let texture = s.node_surface(outer.id()).unwrap().surface
  let at = (x, y) => pixels.pixel(texture, x, y).unwrap()
  let red_px = (b'\x00', b'\x00', b'\xff', b'\xff')
  let blue_px = (b'\xff', b'\x00', b'\x00', b'\xff')
  assert_eq(at(1, 2), blue_px)
  assert_eq(at(6, 2), red_px)
  assert_eq(at(89, 22), blue_px)
  assert_eq(at(42, 45), red_px)
  assert_eq(at(8, 4).3, b'\x00')
  assert_eq(s.resolved_paint(outer.id()).unwrap().shadows.length(), 1)
  let bounds = s.abs_rect(outer.id()).unwrap()
  assert_eq(
    s.hit_test_accepted_ext(bounds.x + 89, bounds.y + 19, require_action=true),
    outer.id(),
  )
  assert_eq(pixels.upload_count(), 1)
}

///|
test "negative and nonfinite edge widths cannot eat into layout" {
  let c = @nb.Color::rgb(255, 255, 255)
  let b = @widgets.Border::new(
    left=(-2, c),
    top=(0.0 / 0.0, c),
    right=(1.0 / 0.0, c),
  )
  assert_eq((b.left.0, b.top.0, b.right.0, b.bottom.0), (0, 0, 0, 0))
}

///|
test "changing palettes recolors solid and canvas borders without changing their widths" {
  let (f, pixels) = picture_fx()
  let light = @widgets.Palette::light()
  let dark = @widgets.Palette::dark()
  f.ui.set_palette(light)
  let layout = @engine.LayoutStyle::default().with_w(Pt(48)).with_h(Pt(32))
  let width = (p : @widgets.Palette) => if p == light { 4.0F } else { 8.0F }
  let plain = f.ui.bordered(
    f.scope,
    f.root,
    p => @widgets.Border::all(width(p), p.text_primary),
    layout~,
  )
  let outer = f.ui.bordered(
    f.scope,
    f.root,
    p => {
      @widgets.Border::new(top=(width(p), p.text_primary), left=(3, p.success))
    },
    layout~,
  )
  assert_true(light.text_primary != dark.text_primary)
  for palette in [light, dark] {
    f.ui.set_palette(palette)
    f.picture_frames()
    let s = f.scene()
    let color = palette.text_primary
    assert_eq(s.resolved_paint(plain.id()).unwrap().border_color, color)
    let id = s.node_surface(outer.id()).unwrap().surface
    assert_eq(
      pixels.pixel(id, 16, 2).unwrap(),
      (color.b().to_byte(), color.g().to_byte(), color.r().to_byte(), b'\xff'),
    )
    assert_eq(pixels.pixel(id, 16, 5).unwrap().3, b'\x00')
  }
}
