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
      "rgb(1 2 3)junk", "rgba(0,50%,0,0.5)", "rgb(255,0,1_0)", "rgb(255 0 1_0)",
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
  events : Array[ColorEvent]
}

///|
#derive(Eq, Debug)
priv enum ColorEvent {
  Preview(@nb.Color)
  Commit(@nb.Color)
}

///|
fn color_fixture(
  answer~ : (@nb.Color) -> @nb.Color? = c => Some(c),
  layered~ : Bool = false,
  w~ : Float = 480,
) -> ColorFixture {
  let (f, pixels) = if layered {
    let f = layered_fx(w~)
    let port = @engine.MockPixelPort::new()
    f.driver.set_surface_host(Some(@signal.SurfaceHost::new(port)))
    (f, port)
  } else {
    picture_fx()
  }
  let events : Array[ColorEvent] = []
  let value = f.scope.signal(@nb.Color::rgb(0, 255, 0))
  let enabled = f.scope.signal(true)
  let changes = []
  let commits = []
  let picker = @widgets.ColorPicker::new(
    f.scope,
    () => value.get(),
    c => {
      changes.push(c)
      events.push(Preview(c))
      if answer(c) is Some(held) {
        value.set(held)
      }
    },
    on_commit=c => {
      commits.push(c)
      events.push(Commit(c))
    },
    enabled=() => enabled.get(),
  )
  { f, pixels, picker, value, enabled, changes, commits, events, }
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
  f.driver.push_pointer(r.x + r.w + 20, r.y + r.h + 20, Up)
  assert_eq(t.commits, [@nb.Color::rgb(0, 0, 0)])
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
    // Hue 360 and 0 represent the same sRGB color.
    assert_eq(t.commits.length(), (i + 1).min(6))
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
  let t = color_fixture(answer=_ => None)
  let area = t.area()
  let hue = t.slider(11UL, Hue)
  t.f.picture_frames()
  let initial = t.value.get()
  t.key(area, @engine.vk_left)
  t.key(hue, @engine.vk_right)
  assert_eq(t.changes.length(), 2)
  assert_eq(t.commits, [])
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
  // Increasing chroma at the green gamut edge keeps the same sRGB bytes.
  assert_eq(t.changes, [@nb.Color::rgba(0, 255, 0, 230)])
}

///|
fn ColorFixture::record(
  self : ColorFixture,
  label : String,
  role? : UInt32,
) -> AxView raise {
  let records = ax_view(self.f.driver.encode_ax_packet_v7(1U).unwrap())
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
  f.ui.color_swatches(f.scope, f.root, 20UL, "Presets", t.picker, () => {
    [green, blue]
  })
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
  f.ui.color_swatches(f.scope, f.root, 20UL, "Presets", t.picker, () => {
    [@nb.Color::rgb(255, 0, 0)]
  })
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
  t.type_text(field, "1_00")
  assert_eq(t.value.get(), @nb.Color::rgb(72, 255, 0))
  t.type_text(field, "1E2")
  assert_eq(t.value.get(), @nb.Color::rgb(100, 255, 0))
  t.type_text(field, "300")
  let yellow = @nb.Color::rgb(255, 255, 0)
  assert_eq(t.value.get(), yellow)
  assert_eq(t.commits.length(), 0)
  t.key(field, @engine.vk_return)
  assert_eq(t.record("Color", role=3U).value, "255")
  assert_eq(t.changes.length(), 3)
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
    assert_true(out is (Staged(Accepted) | Unchanged))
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

///|
#derive(Eq, Debug)
priv enum ColorSource {
  Drag
  Css
  Number
}

///|
#derive(Eq, Debug)
priv enum ColorEnd {
  Release
  Submit
  Leave
  Escape
  PointerCancel
  WindowBlur
  Disable
  Unmount
}

///|
fn color_end_case(
  source : ColorSource,
  finish : ColorEnd,
  save : Bool,
) -> Unit raise {
  let t = color_fixture()
  let f = t.f
  let initial = t.value.get()
  let shown = f.scope.signal(true)
  let control : Ref[@signal.NodeHandle?] = Ref(None)
  @signal.show_in(f.scope, f.root, () => shown.get(), sc => {
    let host = f.ui.new_box(sc, 77UL)
    let node = match source {
      Drag => f.ui.color_area(sc, host, 10UL, "Panel", t.picker)
      Css => f.ui.color_field(sc, host, 10UL, "Color", t.picker)
      Number =>
        f.ui.color_field(
          sc,
          host,
          10UL,
          "Color",
          t.picker,
          space=Rgb,
          channel=Red,
        )
    }
    control.val = Some(node)
    host
  })
  |> ignore
  let other = f.ui.button(f.scope, f.root, 11UL, () => "Next", () => ())
  f.picture_frames()
  let node = control.val.unwrap()
  let r = f.scene().abs_rect(node.id()).unwrap()
  let x = r.x + r.w / 2
  let y = r.y + r.h / 2
  let proposed = match source {
    Drag => {
      f.driver.push_pointer(x, y, Down)
      f.picture_frames()
      @nb.Color::rgb(64, 128, 64)
    }
    Css => {
      t.type_text(node, "#48ff00")
      @nb.Color::rgb(72, 255, 0)
    }
    Number => {
      t.type_text(node, "72")
      @nb.Color::rgb(72, 255, 0)
    }
  }
  let before : Array[ColorEvent] = if source == Css {
    []
  } else {
    [Preview(proposed)]
  }
  assert_eq(t.events, before)
  assert_eq(t.value.get(), if source == Css { initial } else { proposed })
  match finish {
    Release => f.driver.push_pointer(x, y, Up)
    Submit => f.press(@engine.vk_return) |> ignore
    Leave => assert_true(f.driver.focus_id(other.id()))
    Escape => f.press(@engine.vk_escape) |> ignore
    PointerCancel => f.driver.push_pointer(x, y, Cancel)
    WindowBlur => f.driver.push_window_focus(false) |> ignore
    Disable => t.enabled.set(false)
    Unmount => shown.set(false)
  }
  f.picture_frames()
  if source == Drag && finish != Release {
    f.driver.push_pointer(x, y, Up)
  } else if finish == Escape || finish == Submit {
    f.driver.focus_id(other.id()) |> ignore
  }
  f.picture_frames()
  let expected : Array[ColorEvent] = if save {
    [Preview(proposed), Commit(proposed)]
  } else if source == Css {
    []
  } else {
    [Preview(proposed), Preview(initial)]
  }
  let held = if save { proposed } else { initial }
  assert_eq(
    (source, finish, t.value.get(), t.picker.value(), t.events),
    (source, finish, held, held, expected),
  )
}

///|
fn check_color_ends(cases : Array[(ColorSource, ColorEnd, Bool)]) -> Unit raise {
  let failures = []
  for (source, finish, save) in cases {
    color_end_case(source, finish, save) catch {
      err => failures.push(err.to_string())
    }
  }
  assert_eq(failures, [])
}

///|
test "release and Return save one edit with no repeated preview" {
  check_color_ends([
    (Drag, Release, true),
    (Css, Submit, true),
    (Number, Submit, true),
  ])
}

///|
test "leaving a field saves the held color once" {
  check_color_ends([(Css, Leave, true), (Number, Leave, true)])
}

///|
test "Escape cancels each edit even when focus then leaves" {
  check_color_ends([
    (Drag, Escape, false),
    (Css, Escape, false),
    (Number, Escape, false),
  ])
}

///|
test "pointer cancellation and window blur roll back a drag" {
  check_color_ends([(Drag, PointerCancel, false), (Drag, WindowBlur, false)])
}

///|
test "disabling cancels a drag or field edit" {
  check_color_ends([
    (Drag, Disable, false),
    (Css, Disable, false),
    (Number, Disable, false),
  ])
}

///|
test "unmount cancels a drag but saves field drafts" {
  check_color_ends([
    (Drag, Unmount, false),
    (Css, Unmount, true),
    (Number, Unmount, true),
  ])
}

///|
test "a second edit saves a draft before capturing its own rollback color" {
  let t = color_fixture()
  let f = t.f
  let field = f.ui.color_field(f.scope, f.root, 12UL, "Color", t.picker)
  let area = t.area()
  f.picture_frames()
  t.type_text(field, "#0000ff")
  let blue = @nb.Color::rgb(0, 0, 255)
  let r = f.scene().abs_rect(area.id()).unwrap()
  f.driver.push_pointer(r.x + r.w / 2, r.y + r.h / 2, Down)
  f.press(@engine.vk_escape) |> ignore
  f.picture_frames()
  assert_eq(t.events, [
    Preview(blue),
    Commit(blue),
    Preview(@nb.Color::rgb(64, 64, 128)),
    Preview(blue),
  ])
  assert_eq(t.value.get(), blue)
}

///|
test "open drag ignores arrow and AX steps until Escape" {
  let t = color_fixture()
  let f = t.f
  let area = t.area()
  f.picture_frames()
  let held = t.value.get()
  let r = f.scene().abs_rect(area.id()).unwrap()
  f.driver.push_pointer(r.x + r.w / 2, r.y + r.h / 2, Down)
  f.press(@engine.vk_right) |> ignore
  f.picture_frames()
  f.driver.push_ax_action_packed(7, t.record("Panel Saturation").packed)
  |> ignore
  f.press(@engine.vk_escape) |> ignore
  f.picture_frames()
  assert_eq(t.events, [Preview(@nb.Color::rgb(64, 128, 64)), Preview(held)])
  assert_eq(t.value.get(), held)
}

///|
test "numeric Return saves what the app holds after an external replacement" {
  let t = color_fixture()
  let f = t.f
  let field = f.ui.color_field(
    f.scope,
    f.root,
    12UL,
    "Color",
    t.picker,
    channel=Red,
    space=Rgb,
  )
  f.picture_frames()
  t.type_text(field, "72")
  let replacement = @nb.Color::rgb(10, 20, 30)
  t.value.set(replacement)
  f.picture_frames()
  t.key(field, @engine.vk_return)
  assert_eq(t.events, [Preview(@nb.Color::rgb(72, 255, 0)), Commit(replacement)])
  assert_eq(t.value.get(), replacement)
  assert_eq(t.record("Color", role=3U).value, "10")
}

///|
test "a drag ending at the origin and keys at the limit create no history" {
  let t = color_fixture()
  let f = t.f
  let slider = t.slider(11UL, Alpha)
  f.picture_frames()
  let r = f.scene().abs_rect(slider.id()).unwrap()
  f.driver.push_pointer(r.x + r.w / 2, r.y + r.h / 2, Down)
  f.driver.push_pointer(r.x + r.w + 1, r.y + r.h / 2, Up)
  for i in 0..<10 {
    f.driver.push_key({
      ..@signal.KeyInput::key(@engine.vk_right),
      repeat: i > 0,
    })
    |> ignore
  }
  f.picture_frames()
  let green = @nb.Color::rgb(0, 255, 0)
  assert_eq(t.value.get(), green)
  assert_eq(t.events, [Preview(@nb.Color::rgba(0, 255, 0, 128)), Preview(green)])
}

///|
test "overflow in an angle unit cannot leave a non-finite hue in a field" {
  let t = color_fixture()
  let f = t.f
  let field = f.ui.color_field(f.scope, f.root, 12UL, "Color", t.picker)
  f.picture_frames()
  let css = "hsl(1e308turn 100% 50%)"
  t.type_text(field, css)
  t.key(field, @engine.vk_return)
  assert_eq(@widgets.parse_color(css), None)
  assert_eq(t.events, [])
  assert_true(t.picker.channels(Hsl).x.is_finite())
  assert_eq(f.driver.graph().pending_effects(), 0)
}

///|
test "deferred controlled answers keep hue when brightness changes at zero saturation" {
  let t = color_fixture(answer=_ => None)
  let f = t.f
  t.value.set(@nb.Color::rgb(0, 0, 255))
  let sat = t.slider(11UL, Saturation)
  let light = t.slider(12UL, Brightness)
  f.picture_frames()
  for
    (node, key) in [
      (sat, @engine.vk_home),
      (light, @engine.vk_page_down),
      (sat, @engine.vk_end),
    ] {
    t.key(node, key)
    t.value.set(t.changes.last().unwrap())
    f.picture_frames()
  }
  assert_eq(t.value.get(), @nb.Color::rgb(0, 0, 230))
  assert_eq(t.commits, [])
}

///|
test "rounded and forced alpha keep hue at gray and commit the held answer" {
  for force in [false, true] {
    let t = color_fixture(answer=c => {
      Some(
        @nb.Color::rgba(
          c.r(),
          c.g(),
          c.b(),
          if force {
            255
          } else {
            c.a() / 16 * 16
          },
        ),
      )
    })
    t.value.set(@nb.Color::rgb(0, 0, 255))
    let sat = t.slider(11UL, Saturation)
    let alpha = t.slider(12UL, Alpha)
    t.f.picture_frames()
    t.key(sat, @engine.vk_home)
    t.key(alpha, @engine.vk_page_down)
    t.key(sat, @engine.vk_end)
    let blue = @nb.Color::rgba(0, 0, 255, if force { 255 } else { 208 })
    assert_eq(t.value.get(), blue)
    let expected = if force {
      [@nb.Color::rgb(255, 255, 255), blue]
    } else {
      [
        @nb.Color::rgba(255, 255, 255, 240),
        @nb.Color::rgba(255, 255, 255, 208),
        blue,
      ]
    }
    assert_eq(t.commits, expected)
  }
}

///|
test "a refused brightness step at black keeps the previous hue" {
  let black = @nb.Color::rgb(0, 0, 0)
  let t = color_fixture(answer=c => if c == black { Some(c) } else { None })
  t.value.set(@nb.Color::rgb(0, 0, 255))
  let slider = t.slider(11UL, Brightness)
  t.f.picture_frames()
  t.key(slider, @engine.vk_home)
  t.key(slider, @engine.vk_right)
  assert_eq(t.value.get(), black)
  color_near(t.picker.channels(Hsb).x, 240)
  assert_eq(t.commits, [black])
}

///|
test "hue gradient displays primaries even at black, white and middle gray" {
  for space in [@widgets.ColorSpace::Hsb, Hsl] {
    for gray in [0, 255, 128] {
      let t = color_fixture()
      t.value.set(@nb.Color::rgb(gray, gray, gray))
      let slider = t.slider(11UL, Hue, space~)
      t.f.picture_frames()
      let surface = t.f.scene().node_surface(slider.id()).unwrap().surface
      let red = t.pixels.pixel(surface, 0, 10).unwrap()
      let green = t.pixels.pixel(surface, 80, 10).unwrap()
      let blue = t.pixels.pixel(surface, 160, 10).unwrap()
      // The mock port returns BGRA. Samples may fall between stops.
      assert_true(red.2 > 240 && red.0 < 16 && red.1 < 16)
      assert_true(green.1 > 240 && green.0 < 16 && green.2 < 16)
      assert_true(blue.0 > 240 && blue.1 < 16 && blue.2 < 16)
    }
  }
}

///|
test "Brightness thumb Home and End affect only its focused axis" {
  let t = color_fixture()
  let f = t.f
  t.area() |> ignore
  f.picture_frames()
  let thumb = f.scene().find_unique_by_key(part_key_of(10UL, 0x5448554DUL))
  assert_true(f.driver.focus_id(thumb))
  f.press(@engine.vk_home) |> ignore
  f.picture_frames()
  assert_eq(t.value.get(), @nb.Color::rgb(0, 0, 0))
  color_near(t.picker.channels(Hsb).y, 100)
  f.press(@engine.vk_end) |> ignore
  f.picture_frames()
  assert_eq(t.value.get(), @nb.Color::rgb(0, 255, 0))
  assert_eq(t.record("Panel Brightness").row_index, 10000)
}

///|
test "channel controls infer RGB from Red and Green with the default space" {
  let t = color_fixture()
  let f = t.f
  let slider = f.ui.color_slider(f.scope, f.root, 11UL, "Red", t.picker, Red)
  let field = f.ui.color_field(
    f.scope,
    f.root,
    12UL,
    "Color",
    t.picker,
    channel=Green,
  )
  let area = f.ui.color_area(
    f.scope,
    f.root,
    13UL,
    "RG",
    t.picker,
    x=Red,
    y=Green,
  )
  f.picture_frames()
  t.key(slider, @engine.vk_end)
  assert_eq(t.value.get(), @nb.Color::rgb(255, 255, 0))
  t.type_text(field, "64")
  t.key(field, @engine.vk_return)
  assert_eq(t.value.get(), @nb.Color::rgb(255, 64, 0))
  t.key(area, @engine.vk_home)
  assert_eq(t.value.get(), @nb.Color::rgb(0, 64, 0))
}

///|
test "a disabled and re-enabled CSS field shows the current owner value" {
  let t = color_fixture()
  let f = t.f
  let field = f.ui.color_field(f.scope, f.root, 12UL, "Color", t.picker)
  f.picture_frames()
  t.type_text(field, "#ff0000")
  t.enabled.set(false)
  f.picture_frames()
  t.value.set(@nb.Color::rgb(0, 0, 255))
  t.enabled.set(true)
  f.picture_frames()
  assert_false(f.is_focused(field))
  assert_eq(t.record("Color", role=3U).value, "#0000ff")
  assert_eq(t.events, [])
}

///|
fn ColorFixture::open_button(self : ColorFixture) -> UInt64 raise {
  let f = self.f
  let button = f.ui.color_button(f.scope, f.root, 40UL, "Accent", self.picker)
  f.picture_frames()
  f.click(button)
  f.picture_frames()
  let inner = part_key_of(40UL, 9UL)
  assert_true(f.scene().find_unique_by_key(inner).is_present())
  inner
}

///|
fn ColorFixture::popover_text(
  self : ColorFixture,
  key : UInt64,
  text : String,
) -> Unit raise {
  let f = self.f
  assert_true(f.driver.focus_id(f.scene().find_unique_by_key(key)))
  f.driver.push_key(@signal.KeyInput::chord(f.driver.primary_mod(), 'a'))
  |> ignore
  f.driver.push_key(@signal.KeyInput::text(text)) |> ignore
  f.picture_frames()
}

///|
fn ColorFixture::click_outside(self : ColorFixture) -> Unit raise {
  let f = self.f
  f.driver.push_pointer(470, 630, Down)
  f.driver.push_pointer(470, 630, Up)
  f.picture_frames()
}

///|
test "outside click on color button popover saves a CSS draft before unmount" {
  let t = color_fixture(layered=true)
  let inner = t.open_button()
  t.popover_text(part_key_of(inner, 5UL), "#ff0000")
  t.click_outside()
  assert_false(t.f.scene().find_unique_by_key(inner).is_present())
  let red = @nb.Color::rgb(255, 0, 0)
  assert_eq(t.events, [Preview(red), Commit(red)])
  assert_eq(t.value.get(), red)
}

///|
fn ColorFixture::numeric_popover(
  self : ColorFixture,
) -> @signal.Signal[Bool] raise {
  let t = self
  let f = t.f
  let open = f.scope.signal(false)
  let b = f.ui.button(f.scope, f.root, 40UL, () => "Edit", () => open.set(true))
  f.ui.popover(
    f.scope,
    41UL,
    b,
    () => open.get(),
    (sc, panel) => {
      f.ui.color_field(sc, panel, 42UL, "Red", t.picker, space=Rgb, channel=Red)
      |> ignore
    },
    _ => open.set(false),
  )
  |> ignore
  f.picture_frames()
  f.click(b)
  f.picture_frames()
  t.popover_text(42UL, "72")
  assert_eq(t.events, [Preview(@nb.Color::rgb(72, 255, 0))])
  open
}

///|
test "first Escape in a numeric popover rolls back the preview" {
  let t = color_fixture(layered=true)
  let initial = t.value.get()
  t.numeric_popover() |> ignore
  t.f.press(@engine.vk_escape) |> ignore
  t.f.picture_frames()
  assert_eq(t.events, [Preview(@nb.Color::rgb(72, 255, 0)), Preview(initial)])
  assert_eq(t.value.get(), initial)
}

///|
test "outside click on a custom popover saves the numeric preview before unmount" {
  let t = color_fixture(layered=true)
  let open = t.numeric_popover()
  t.click_outside()
  assert_false(open.get())
  let preview = @nb.Color::rgb(72, 255, 0)
  assert_eq(t.events, [Preview(preview), Commit(preview)])
  assert_eq(t.value.get(), preview)
}

///|
test "disabling the color button during a drag rolls back even when its panel disappears" {
  let t = color_fixture(layered=true)
  let inner = t.open_button()
  let f = t.f
  let r = f.key_rect(part_key_of(inner, 1UL))
  let initial = t.value.get()
  f.driver.push_pointer(r.x + r.w / 2, r.y + r.h / 2, Down)
  f.picture_frames()
  t.enabled.set(false)
  f.picture_frames()
  f.driver.push_pointer(r.x + r.w / 2, r.y + r.h / 2, Up)
  f.picture_frames()
  assert_false(f.scene().find_unique_by_key(inner).is_present())
  assert_eq(t.events, [Preview(@nb.Color::rgb(64, 128, 64)), Preview(initial)])
  assert_eq(t.value.get(), initial)
}

///|
test "re-enabling a color button does not reopen its popover or steal focus" {
  let t = color_fixture(layered=true)
  let inner = t.open_button()
  let f = t.f
  t.enabled.set(false)
  f.picture_frames()
  assert_false(f.scene().find_unique_by_key(inner).is_present())
  let focus = f.focused()
  t.enabled.set(true)
  f.picture_frames()
  assert_false(f.scene().find_unique_by_key(inner).is_present())
  assert_eq(f.focused(), focus)
}

///|
test "narrow color popovers keep the editor and its controls inside the panel" {
  for w in [220.0F, 260.0F, 300.0F] {
    let t = color_fixture(layered=true, w~)
    let f = t.f
    let button = f.ui.color_button(f.scope, f.root, 40UL, "Accent", t.picker)
    for pass in 0..<2 {
      if pass == 1 {
        f.click(button)
      }
      for _ in 0..<4 {
        let out = f.driver.frame_ext(
          @engine.DeterministicMetricsShaper::new(),
          viewport_w=w,
          viewport_h=640,
        )
        assert_true(out is (Staged(Accepted) | Unchanged))
      }
    }
    let panel = f.key_rect(
      part_key_of(part_key_of(40UL, 8UL), 0x504F505F50414E4CUL),
    )
    let inner = part_key_of(40UL, 9UL)
    for part in [0UL, 1UL, 2UL, 3UL, 5UL] {
      let r = f.key_rect(
        if part == 0UL {
          inner
        } else {
          part_key_of(inner, part)
        },
      )
      assert_true(
        r.w > 0 && r.x >= panel.x && r.x + r.w <= panel.x + panel.w,
        msg="viewport \{w}, part \{part}, right \{r.x+r.w}, panel right \{panel.x+panel.w}",
      )
    }
  }
}

///|
test "alpha false omits the Alpha control from inline and popover editors" {
  for popup in [false, true] {
    let t = color_fixture(layered=true)
    let f = t.f
    if popup {
      let button = f.ui.color_button(
        f.scope,
        f.root,
        40UL,
        "Accent",
        t.picker,
        alpha=false,
      )
      f.picture_frames()
      f.click(button)
    } else {
      f.ui.color_picker(f.scope, f.root, 40UL, "Accent", t.picker, alpha=false)
      |> ignore
    }
    f.picture_frames()
    let records = ax_view(f.driver.encode_ax_packet_v7(1U).unwrap())
    assert_eq(
      records.filter(r => r.role == 28U && r.label == "Hue").length(),
      1,
    )
    assert_eq(records.filter(r => r.label == "Alpha").length(), 0)
  }
}

///|
test "swatch actions select the displayed color after the owner inserts at the front" {
  let t = color_fixture()
  let f = t.f
  let red = @nb.Color::rgb(255, 0, 0)
  let blue = @nb.Color::rgb(0, 0, 255)
  let recent = [red, blue]
  f.ui.color_swatches(f.scope, f.root, 20UL, "Recent", t.picker, () => recent)
  |> ignore
  f.picture_frames()
  let displayed = t.record("#ff0000")
  recent.insert(0, @nb.Color::rgb(0, 200, 0))
  assert_true(f.driver.push_ax_action_packed(1, displayed.packed))
  assert_eq(t.value.get(), red)
  assert_eq(t.events, [Preview(red), Commit(red)])
}

///|
test "growing recent swatches during a keyboard commit updates selection safely" {
  let (f, _) = picture_fx()
  let recent = [@nb.Color::rgb(255, 0, 0)]
  let revision = f.scope.signal(0)
  let value = f.scope.signal(@nb.Color::rgb(0, 255, 0))
  let picker = @widgets.ColorPicker::new(
    f.scope,
    () => value.get(),
    c => value.set(c),
    on_commit=c => {
      recent.push(c)
      revision.set(revision.peek() + 1)
    },
  )
  let area = f.ui.color_area(f.scope, f.root, 10UL, "A", picker)
  let colors = () => {
    revision.get() |> ignore
    recent
  }
  f.ui.color_swatches(f.scope, f.root, 20UL, "Recent", picker, colors) |> ignore
  f.picture_frames()
  assert_true(f.driver.focus_id(area.id()))
  f.press(@engine.vk_left) |> ignore
  f.picture_frames()
  assert_eq(recent.length(), 2)
  assert_eq(recent[1], value.get())
  let records = ax_view(f.driver.encode_ax_packet_v7(1U).unwrap())
  let label = @widgets.format_color(value.get())
  assert_eq(
    records.filter(r => r.label == label && has(r.flags, ax_checked)).length(),
    1,
  )
}

///|
test "Escape rolls back a drag preview accepted one frame late" {
  let queue : Array[@nb.Color] = []
  let t = color_fixture(answer=c => {
    queue.push(c)
    None
  })
  let f = t.f
  let area = t.area()
  f.picture_frames()
  let origin = t.value.get()
  let preview = @nb.Color::rgb(64, 128, 64)
  let r = f.scene().abs_rect(area.id()).unwrap()
  let answer_next_frame = () => {
    f.driver.frame_ext(
      @engine.DeterministicMetricsShaper::new(),
      viewport_w=480,
      viewport_h=640,
    )
    |> ignore
    for c in queue {
      t.value.set(c)
    }
    queue.clear()
  }
  f.driver.push_pointer(r.x + r.w / 2, r.y + r.h / 2, Down)
  assert_eq(t.value.get(), origin)
  assert_eq(queue, [preview])
  answer_next_frame()
  f.picture_frames()
  assert_eq(t.value.get(), preview)
  assert_eq(t.picker.value(), preview)
  f.press(@engine.vk_escape) |> ignore
  assert_eq(t.commits, [])
  assert_eq(t.value.get(), preview)
  answer_next_frame()
  f.picture_frames()
  assert_eq(
    (t.events, t.value.get(), t.picker.value()),
    ([Preview(preview), Preview(origin)], origin, origin),
  )
}

///|
test "a picker shows and names its presets only while there are any" {
  let (f, _) = picture_fx()
  let value = f.scope.signal(@nb.Color::rgb(0, 255, 0))
  let recent : @signal.Signal[Array[@nb.Color]] = f.scope.signal([])
  let picker = @widgets.ColorPicker::new(f.scope, () => value.get(), c => {
    value.set(c)
  })
  let node = f.ui.color_picker(f.scope, f.root, 10UL, "Color", picker, swatches=() => {
    recent.get()
  })
  let look = () => {
    f.picture_frames()
    let presets = ax_view(f.driver.encode_ax_packet_v7(1U).unwrap())
      .filter(r => r.label == "Presets")
      .length()
    (f.scene().abs_rect(node.id()).unwrap().h, presets)
  }
  let (bare, none) = look()
  assert_eq(none, 0)
  recent.set([@nb.Color::rgb(255, 0, 0)])
  // One row of 28 pt swatches and the 10 pt gap above it.
  assert_eq(look(), (bare + 38, 1))
  recent.set([])
  assert_eq(look(), (bare, 0))
}

///|
test "a number field rounds what it shows and leaves the color alone" {
  let t = color_fixture()
  let f = t.f
  t.value.set(@nb.Color::rgb(39, 134, 218))
  let shown : Array[String] = []
  for channel in ([Lightness, Chroma, Hue] : Array[@widgets.ColorChannel]) {
    let field = f.ui.color_field(
      f.scope,
      f.root,
      40UL + shown.length().to_uint64(),
      "Field",
      t.picker,
      channel~,
      space=Oklch,
    )
    f.picture_frames()
    shown.push(f.scene().text_of(field.id()).unwrap().0)
    assert_true(f.driver.focus_id(field.id()))
    f.press(@engine.vk_return) |> ignore
    f.picture_frames()
  }
  assert_eq(shown, ["60.83", "0.1534", "250.05"])
  assert_eq(t.value.get(), @nb.Color::rgb(39, 134, 218))
  assert_eq(t.events, [])
}

///|
test "color names and transparent are colors" {
  assert_eq(
    @widgets.parse_color(" RebeccaPurple "),
    Some(@nb.Color::rgb(0x66, 0x33, 0x99)),
  )
  assert_eq(@widgets.parse_color("black"), Some(@nb.Color::rgb(0, 0, 0)))
  assert_eq(@widgets.parse_color("transparent"), Some(@nb.Color::transparent()))
  assert_eq(@widgets.parse_color("blurple"), None)
}
