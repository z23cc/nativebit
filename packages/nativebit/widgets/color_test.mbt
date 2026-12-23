///|
test "hex expands nibbles and only shortens losslessly, including alpha" {
  let solid = @nb.Color::rgb(0, 170, 255)
  let translucent = @nb.Color::rgba(0, 170, 255, 68)
  assert_eq(@widgets.parse_color(" #0aF "), Some(solid))
  assert_eq(@widgets.parse_color("#00AAff"), Some(solid))
  assert_eq(@widgets.parse_color("#0Af4"), Some(translucent))
  assert_eq(@widgets.parse_color("#00aAFF44"), Some(translucent))
  assert_eq(@widgets.format_color(solid, format=ShortHex), "#0af")
  assert_eq(@widgets.format_color(translucent, format=ShortHex), "#0af4")
  assert_eq(@widgets.format_color(translucent), "#00aaff44")
  assert_eq(
    @widgets.format_color(@nb.Color::rgba(0, 170, 255, 65), format=ShortHex),
    "#00aaff41",
  )
}

///|
test "CSS functions accept modern and comma syntax, percentages and hue units" {
  let cyan = @nb.Color::rgba(0, 255, 255, 128)
  for
    css in [
      "RGB(0 100% 255 / 50%)", "rgba(0,255,255,.5)", "rgb(0, 255, 255, 0.5)", "hsl(.5turn 100% 50% / .5)",
      "hsla(-180deg, 100%, 50%, 50%)", "hsl(200grad 100% 50% / 50%)", "hsb(540 100% 100% / .5)",
      "hsb(180, 100%, 100%, 0.5)",
    ] {
    assert_eq(@widgets.parse_color(css), Some(cyan), msg=css)
  }
  let red = @nb.Color::rgb(255, 0, 0)
  assert_eq(
    @widgets.parse_color("oklab(0.62795536 0.22486306 0.1258463)"),
    Some(red),
  )
  assert_eq(
    @widgets.parse_color("oklch(62.795536% 0.2576833 29.233885deg)"),
    Some(red),
  )
  assert_eq(@widgets.format_color(red, format=Rgb), "rgb(255 0 0)")
  assert_eq(
    @widgets.format_color(red, format=Hsl, legacy=true),
    "hsl(0, 100%, 50%)",
  )
  assert_eq(@widgets.format_color(red, format=Rgba), "rgba(255, 0, 0, 1)")
  assert_eq(@widgets.format_color(red, format=Hsla), "hsla(0, 100%, 50%, 1)")
}

///|
test "invalid color text never produces a partial color" {
  for
    css in [
      "", "#12", "#12345", "#1234567", "#0fg", "rgb(1,2)", "rgb(1 2 3 4)", "rgb(1, 2 3 / .5)",
      "rgb(1 2 3/)", "hsl(0 0% 50% / 1 / 2)", "oklab(NaN 0 0)", "oklch(60% 0.1 1e999)",
      "rgb(1 2 3)junk",
    ] {
    assert_eq(@widgets.parse_color(css), None, msg=css)
  }
}

///|
test "all color formats preserve exact sRGB and alpha bytes" {
  let formats : Array[@widgets.ColorFormat] = [
    Hex,
    ShortHex,
    Rgb,
    Rgba,
    Hsl,
    Hsla,
    Hsb,
    Oklch,
    Oklab,
  ]
  let samples = [
    @nb.Color::rgb(255, 0, 0),
    @nb.Color::rgb(0, 255, 0),
    @nb.Color::rgb(0, 0, 255),
  ]
  // Exercise every byte in each position, transparent RGB, neutrals and the blue gamut edge.
  for i in 0..<256 {
    samples.push(@nb.Color::rgba(i, 255 - i, i * 71 % 256, i))
    samples.push(@nb.Color::rgb(i, i, i))
    samples.push(@nb.Color::rgb(0, i, 255))
  }
  for format in formats {
    for color in samples {
      let css = @widgets.format_color(color, format~)
      assert_eq(@widgets.parse_color(css), Some(color), msg=css)
    }
  }
}

///|
fn color_near(
  actual : Double,
  expected : Double,
  tolerance~ : Double = 1.0e-6,
) -> Unit raise {
  assert_true(
    (actual - expected).abs() < tolerance,
    msg="expected \{expected}, got \{actual}",
  )
}

///|
test "channels use display units and map excessive chroma at constant lightness and hue" {
  let red = @nb.Color::rgb(255, 0, 0)
  let lab = @widgets.ColorChannels::from_color(red, Oklab)
  color_near(lab.x, 62.795536)
  color_near(lab.y, 0.22486306)
  color_near(lab.z, 0.1258463)
  let green = @nb.Color::rgba(0, 204, 0, 51)
  let hsl = @widgets.ColorChannels::from_color(green, Hsl)
  assert_eq(hsl, { space: Hsl, x: 120, y: 100, z: 40, alpha: 20, })
  assert_eq(@widgets.ColorChannels::from_color(green, Hsb), {
    ..hsl,
    space: Hsb,
    z: 80,
  })
  let wide : @widgets.ColorChannels = {
    space: Oklch,
    x: 60,
    y: 0.4,
    z: 30,
    alpha: 20,
  }
  let mapped = @widgets.ColorChannels::from_color(wide.to_color(), Oklch)
  color_near(mapped.x, 60, tolerance=0.2)
  color_near(mapped.z, 30, tolerance=0.3)
  assert_true(mapped.y > 0.23 && mapped.y < 0.25)
  assert_eq(mapped.alpha, 20)
}

///|
test "WCAG contrast is symmetric and uses linear sRGB" {
  let white = @nb.Color::rgb(255, 255, 255)
  let black = @nb.Color::rgb(0, 0, 0)
  let gray = @nb.Color::rgb(119, 119, 119)
  color_near(@widgets.contrast_ratio(white, black), 21)
  color_near(@widgets.contrast_ratio(gray, gray), 1)
  color_near(@widgets.contrast_ratio(gray, white), 4.47808945)
  color_near(@widgets.contrast_ratio(white, gray), 4.47808945)
}

///|
priv struct ColorFixture {
  f : Fx
  pixels : @engine.MockPixelPort
  picker : @widgets.ColorPicker
  value : @signal.Signal[@nb.Color]
  enabled : @signal.Signal[Bool]
  changes : Array[@nb.Color]
  commits : Array[@nb.Color]
}

///|
fn color_fixture(echo~ : Bool = true) -> ColorFixture {
  let (f, pixels) = picture_fx()
  let value = f.scope.signal(@nb.Color::rgb(0, 255, 0))
  let enabled = f.scope.signal(true)
  let changes = []
  let commits = []
  let picker = @widgets.ColorPicker::new(
    f.scope,
    () => value.get(),
    c => {
      changes.push(c)
      if echo {
        value.set(c)
      }
    },
    on_commit=c => commits.push(c),
    enabled=() => enabled.get(),
  )
  { f, pixels, picker, value, enabled, changes, commits, }
}

///|
fn ColorFixture::slider(
  self : ColorFixture,
  key : UInt64,
  ch : @widgets.ColorChannel,
  space~ : @widgets.ColorSpace = Hsb,
  vertical~ : Bool = false,
) -> @signal.NodeHandle {
  let f = self.f
  f.ui.color_slider(
    f.scope,
    f.root,
    key,
    "Channel",
    self.picker,
    ch,
    space~,
    vertical~,
  )
}

///|
fn ColorFixture::area(self : ColorFixture) -> @signal.NodeHandle {
  let f = self.f
  f.ui.color_area(f.scope, f.root, 10UL, "Panel", self.picker)
}

///|
fn ColorFixture::key(
  self : ColorFixture,
  node : @signal.NodeHandle,
  code : UInt32,
  mods~ : UInt32 = 0U,
) -> Unit raise {
  let f = self.f
  if !f.is_focused(node) {
    assert_true(f.driver.focus_id(node.id()))
  }
  f.press(code, mods~) |> ignore
  f.picture_frames()
}

///|
test "area drag previews both axes and commits only the clamped release" {
  let t = color_fixture()
  let area = t.area()
  let f = t.f
  f.picture_frames()
  let r = f.scene().abs_rect(area.id()).unwrap()
  f.driver.push_pointer(r.x + r.w / 2, r.y + r.h / 2, Down)
  assert_eq(t.changes, [@nb.Color::rgb(64, 128, 64)])
  f.driver.push_pointer(r.x - 20, r.y - 20, Move)
  assert_eq(t.value.get(), @nb.Color::rgb(255, 255, 255))
  assert_eq(t.commits.length(), 0)
  f.driver.push_pointer(r.x + r.w + 20, r.y - 20, Up)
  assert_eq(t.commits, [@nb.Color::rgb(0, 255, 0)])
  assert_eq(t.changes.last(), t.commits.last())
  assert_false(f.driver.dragging())
}

///|
test "Escape rolls back a drag and a late release cannot commit" {
  for panel in [true, false] {
    let t = color_fixture()
    let node = if panel {
      t.area()
    } else {
      t.slider(11UL, Alpha, vertical=true)
    }
    let f = t.f
    f.picture_frames()
    let before = t.value.get()
    let r = f.scene().abs_rect(node.id()).unwrap()
    f.driver.push_pointer(r.x + r.w / 2, r.y + r.h / 2, Down)
    assert_true(t.value.get() != before)
    f.driver.push_pointer(r.x + r.w / 2, r.y + r.h + 20, Move)
    if !panel {
      assert_eq(t.value.get().a(), 0)
    }
    f.press(@engine.vk_escape) |> ignore
    assert_eq(t.value.get(), before)
    f.driver.push_pointer(r.x + r.w / 2, r.y + r.h, Up)
    assert_eq(t.value.get(), before)
    assert_eq(t.commits.length(), 0)
  }
}

///|
test "keyboard uses one and ten percent of the channel range, with exact edges" {
  let t = color_fixture()
  let slider = t.slider(11UL, Hue)
  t.f.picture_frames()
  let cases : Array[(UInt32, UInt32, Double)] = [
    (@engine.vk_right, 0U, 123.6),
    (@engine.vk_up, @engine.mod_shift, 159.6),
    (@engine.vk_left, 0U, 156),
    (@engine.vk_page_down, 0U, 120),
    (@engine.vk_page_up, 0U, 156),
    (@engine.vk_end, 0U, 360),
    (@engine.vk_home, 0U, 0),
  ]
  for i, c in cases {
    t.key(slider, c.0, mods=c.1)
    color_near(t.picker.channels(Hsb).x, c.2)
    assert_eq(t.commits.length(), i + 1)
    assert_eq(t.changes, t.commits)
  }
}

///|
test "area arrows move independently and page keys change brightness" {
  let t = color_fixture()
  let area = t.area()
  t.f.picture_frames()
  t.key(area, @engine.vk_left)
  t.key(area, @engine.vk_down, mods=@engine.mod_shift)
  t.key(area, @engine.vk_page_down)
  let v = t.picker.channels(Hsb)
  color_near(v.y, 99)
  color_near(v.z, 80)
  t.key(area, @engine.vk_page_up)
  color_near(t.picker.channels(Hsb).z, 90)
  assert_eq(t.commits.length(), 4)
  assert_eq(t.changes, t.commits)
}

///|
test "a rejected controlled edit leaves the owner in charge of area and slider" {
  let t = color_fixture(echo=false)
  let area = t.area()
  let hue = t.slider(11UL, Hue)
  t.f.picture_frames()
  let initial = t.value.get()
  t.key(area, @engine.vk_left)
  t.key(hue, @engine.vk_right)
  assert_eq(t.changes.length(), 2)
  assert_eq(t.commits, t.changes)
  assert_true(t.changes[0] != initial && t.changes[1] != initial)
  assert_eq(t.picker.value(), initial)
  assert_eq(
    t.picker.channels(Hsb),
    @widgets.ColorChannels::from_color(initial, Hsb),
  )
}

///|
test "HSB black holds saturation and a hue changed while the echoed bytes stay black" {
  let t = color_fixture()
  let brightness = t.slider(11UL, Brightness)
  let hue = t.slider(12UL, Hue)
  t.f.picture_frames()
  t.key(brightness, @engine.vk_home)
  t.key(hue, @engine.vk_page_up)
  assert_eq(t.value.get(), @nb.Color::rgb(0, 0, 0))
  let v = t.picker.channels(Hsb)
  color_near(v.x, 156)
  color_near(v.y, 100)
  t.key(brightness, @engine.vk_end)
  assert_eq(t.value.get(), @nb.Color::rgb(0, 255, 153))
}

///|
test "HSL gray retains hue and white retains hue and saturation" {
  let t = color_fixture()
  let sat = t.slider(11UL, Saturation, space=Hsl)
  let light = t.slider(12UL, Lightness, space=Hsl)
  t.f.picture_frames()
  t.key(sat, @engine.vk_home)
  assert_eq(t.value.get(), @nb.Color::rgb(128, 128, 128))
  color_near(t.picker.channels(Hsl).x, 120)
  color_near(t.picker.channels(Hsb).x, 120)
  t.key(sat, @engine.vk_end)
  t.key(light, @engine.vk_end)
  assert_eq(t.value.get(), @nb.Color::rgb(255, 255, 255))
  let white = t.picker.channels(Hsl)
  color_near(white.x, 120)
  color_near(white.y, 100)
  t.key(light, @engine.vk_page_down)
  assert_eq(t.value.get(), @nb.Color::rgb(204, 255, 204))
}

///|
test "out-of-gamut coordinates survive an echo and are discarded on external replacement" {
  let t = color_fixture()
  let chroma = t.slider(11UL, Chroma, space=Oklch)
  let alpha = t.slider(12UL, Alpha)
  t.f.picture_frames()
  t.key(chroma, @engine.vk_end)
  t.key(alpha, @engine.vk_page_down)
  let wide = t.picker.channels(Oklch)
  color_near(wide.y, 0.4)
  color_near(wide.alpha, 90)
  assert_true(@widgets.ColorChannels::from_color(t.value.get(), Oklch).y < 0.4)
  let external = @nb.Color::rgba(43, 87, 231, 123)
  t.value.set(external)
  t.f.picture_frames()
  let spaces : Array[@widgets.ColorSpace] = [Hsb, Hsl, Rgb, Oklab, Oklch]
  for space in spaces {
    assert_eq(
      t.picker.channels(space),
      @widgets.ColorChannels::from_color(external, space),
    )
  }
  assert_eq(t.changes.length(), 2)
}

///|
fn ColorFixture::record(
  self : ColorFixture,
  label : String,
  role? : UInt32,
) -> AxView raise {
  let records = ax_view(self.f.driver.encode_ax_packet_v6(1U).unwrap())
  for rec in records {
    if rec.label == label && (role is None || role == Some(rec.role)) {
      return rec
    }
  }
  fail("missing color AX record for \{label}")
}

///|
test "both area axes and the slider publish adjustable ranges and handle AX actions" {
  let t = color_fixture()
  t.area() |> ignore
  t.slider(11UL, Alpha) |> ignore
  t.f.picture_frames()
  let x = t.record("Panel Saturation")
  let y = t.record("Panel Brightness")
  let alpha = t.record("Channel")
  for rec in [x, y, alpha] {
    assert_eq(rec.role, 28U)
    assert_eq(rec.row_index, 10000)
    assert_true(has(rec.flags, ax_enabled | ax_focusable))
    assert_true(rec.value != "")
  }
  let driver = t.f.driver
  assert_true(driver.push_ax_action_packed(7, x.packed))
  assert_true(driver.push_ax_action_packed(8, y.packed, position=0.5))
  assert_true(driver.push_ax_action_packed(6, y.packed))
  assert_true(driver.push_ax_action_packed(7, alpha.packed))
  t.f.picture_frames()
  assert_eq(t.record("Panel Saturation").row_index, 9900)
  assert_eq(t.record("Panel Brightness").row_index, 5100)
  assert_eq(t.record("Channel").row_index, 9900)
  assert_eq(t.commits.length(), 4)
  assert_eq(t.changes, t.commits)
}

///|
test "swatches expose hex selection and commit once per click or arrow" {
  let t = color_fixture()
  let f = t.f
  let green = t.value.get()
  let blue = @nb.Color::rgba(0, 0, 255, 128)
  f.ui.color_swatches(f.scope, f.root, 20UL, "Presets", t.picker, [green, blue])
  |> ignore
  f.picture_frames()
  assert_true(has(t.record("#00ff00").flags, ax_checked))
  f.click_key(part_key_of(20UL, 2UL))
  f.picture_frames()
  assert_eq(t.commits, [blue])
  assert_true(has(t.record("#0000ff80").flags, ax_checked))
  assert_false(has(t.record("#00ff00").flags, ax_checked))
  f.press(@engine.vk_left) |> ignore
  f.picture_frames()
  assert_eq(t.commits, [blue, green])
  assert_eq(t.changes, t.commits)
}

///|
test "disabled parts decline pointer, keyboard, field focus and AX changes" {
  let t = color_fixture()
  let f = t.f
  let area = t.area()
  let slider = t.slider(11UL, Alpha)
  let field = f.ui.color_field(f.scope, f.root, 12UL, "CSS", t.picker)
  f.ui.color_swatches(f.scope, f.root, 20UL, "Presets", t.picker, [
    @nb.Color::rgb(255, 0, 0),
  ])
  |> ignore
  f.picture_frames()
  assert_true(f.driver.focus_id(slider.id()))
  t.enabled.set(false)
  f.picture_frames()
  for name in ["Panel Saturation", "Panel Brightness", "Channel", "#ff0000"] {
    let record = t.record(name)
    assert_false(has(record.flags, ax_enabled), msg=name)
    assert_false(f.driver.push_ax_action_packed(7, record.packed))
  }
  assert_false(
    has_any(t.record("CSS", role=3U).flags, ax_enabled | ax_settable),
  )
  f.press(@engine.vk_home) |> ignore
  f.click(area)
  f.click(slider)
  f.click_key(part_key_of(20UL, 1UL))
  assert_false(f.driver.focus_id(field.id()))
  f.picture_frames()
  assert_eq(t.changes.length(), 0)
  assert_eq(t.commits.length(), 0)
}

///|
fn ColorFixture::type_text(
  self : ColorFixture,
  node : @signal.NodeHandle,
  text : String,
) -> Unit raise {
  let f = self.f
  if !f.is_focused(node) {
    assert_true(f.driver.focus_id(node.id()))
  }
  f.picture_frames()
  f.driver.push_key(@signal.KeyInput::chord(f.driver.primary_mod(), 'a'))
  |> ignore
  f.driver.push_key(@signal.KeyInput::text(text)) |> ignore
  f.picture_frames()
  assert_eq(self.record("Color", role=3U).value, text)
}

///|
test "CSS input waits for submit or blur, reformats and rejects invalid drafts" {
  let t = color_fixture()
  let f = t.f
  let field = f.ui.color_field(f.scope, f.root, 12UL, "Color", t.picker)
  let next = t.slider(11UL, Alpha)
  f.picture_frames()
  t.type_text(field, "hsl(240 100% 50% / 50%)")
  assert_eq(t.changes.length(), 0)
  t.key(field, @engine.vk_return)
  assert_eq(t.commits, [@nb.Color::rgba(0, 0, 255, 128)])
  assert_eq(t.record("Color", role=3U).value, "#0000ff80")
  t.type_text(field, "#ggg")
  t.key(field, @engine.vk_return)
  assert_eq(t.record("Color", role=3U).value, "#0000ff80")
  t.type_text(field, "#f00")
  assert_true(f.driver.focus_id(next.id()))
  f.picture_frames()
  assert_eq(t.record("Color", role=3U).value, "#ff0000")
  assert_eq(t.commits, [
    @nb.Color::rgba(0, 0, 255, 128),
    @nb.Color::rgb(255, 0, 0),
  ])
  assert_eq(t.changes, t.commits)
}

///|
test "numeric input previews each valid edit and commits the clamped channel once" {
  let t = color_fixture()
  let f = t.f
  let field = f.ui.color_field(
    f.scope,
    f.root,
    12UL,
    "Color",
    t.picker,
    space=Rgb,
    channel=Red,
  )
  f.picture_frames()
  t.type_text(field, "72")
  assert_eq(t.value.get(), @nb.Color::rgb(72, 255, 0))
  t.type_text(field, "300")
  let yellow = @nb.Color::rgb(255, 255, 0)
  assert_eq(t.value.get(), yellow)
  assert_eq(t.commits.length(), 0)
  t.key(field, @engine.vk_return)
  assert_eq(t.record("Color", role=3U).value, "255")
  assert_eq(t.changes.length(), 2)
  assert_eq(t.commits, [yellow])
}

///|
test "area uploads a new canvas only for fixed hue or physical size changes" {
  let t = color_fixture()
  let area = t.area()
  let f = t.f
  f.picture_frames()
  assert_eq(t.pixels.upload_count(), 1)
  t.key(area, @engine.vk_left)
  t.key(area, @engine.vk_down)
  assert_eq(t.pixels.upload_count(), 1)
  t.value.set(@nb.Color::rgb(0, 0, 255))
  f.picture_frames()
  assert_eq(t.pixels.upload_count(), 2)
  let shaper = @engine.DeterministicMetricsShaper::new()
  for _ in 0..<2 {
    let out = f.driver.frame_ext(
      shaper,
      viewport_w=480,
      viewport_h=640,
      scale=2,
    )
    assert_true(out is (Staged(_) | Unchanged))
  }
  assert_eq(t.pixels.upload_count(), 3)
}

///|
test "alpha slider drag previews, commits on release and reuses the gradient until RGB changes" {
  let t = color_fixture()
  let slider = t.slider(11UL, Alpha)
  let f = t.f
  f.picture_frames()
  assert_eq(t.pixels.upload_count(), 1)
  let r = f.scene().abs_rect(slider.id()).unwrap()
  let y = r.y + r.h / 2
  f.driver.push_pointer(r.x + r.w / 2, y, Down)
  f.picture_frames()
  assert_eq(t.value.get(), @nb.Color::rgba(0, 255, 0, 128))
  assert_eq(t.commits.length(), 0)
  f.driver.push_pointer(r.x - 10, y, Up)
  f.picture_frames()
  assert_eq(t.commits, [@nb.Color::rgba(0, 255, 0, 0)])
  assert_eq(t.pixels.upload_count(), 1)
  t.value.set(@nb.Color::rgba(0, 0, 255, 0))
  f.picture_frames()
  assert_eq(t.pixels.upload_count(), 2)
}
