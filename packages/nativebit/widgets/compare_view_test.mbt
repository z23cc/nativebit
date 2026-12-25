///|
fn compare_fx(
  mode0 : @widgets.CompareMode,
) -> (
  Fx,
  @signal.Signal[@widgets.CompareMode],
  @signal.Signal[Double],
  UInt64,
  UInt64,
  @signal.Signal[Float],
  Array[UInt64],
) raise {
  let f = fx()
  let mode = f.scope.signal(mode0)
  let pos = f.scope.signal(0.5)
  let view_key = 78001UL
  let width = f.scope.signal(200.0F)
  let clicks = []
  let content = (salt : UInt64) => {
    (s : @signal.Scope, n : @signal.NodeHandle) => {
      f.ui.button(
        s,
        n,
        @widgets.part_key(view_key, salt),
        () => "View",
        () => clicks.push(salt),
        layout=l => l.with_w(Pct(100.0)).with_h(Pct(100.0)),
      )
      |> ignore
    }
  }
  let parent = f.ui.surface(f.scope, f.root)
  parent.bind_layout(() => {
    @engine.LayoutStyle::default().with_w(Pt(width.get())).with_h(Pt(80.0))
  })
  f.ui.compare_view(
    f.scope,
    parent,
    view_key,
    content(0xC001UL),
    content(0xC002UL),
    () => pos.get(),
    v => pos.set(v),
    mode=() => mode.get(),
    layout=@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pt(80.0)),
  )
  |> ignore
  f.frame()
  (
    f,
    mode,
    pos,
    @widgets.part_key(view_key, 0xC001UL),
    @widgets.part_key(view_key, 0xC002UL),
    width,
    clicks,
  )
}

///|
test "compare modes place and clip both contents differently" {
  let (f, mode, pos, first_key, second_key, width, clicks) = compare_fx(
    @widgets.SideBySide,
  )
  let rect = (k : UInt64) => f.key_rect(k)
  // Side by side: each content whole in its half.
  assert_eq((rect(first_key).x, rect(first_key).w), (0.0F, 100.0F))
  assert_eq((rect(second_key).x, rect(second_key).w), (100.0F, 100.0F))
  f.click_at(30, 30)
  f.click_at(170, 30)
  f.frame()
  assert_eq(clicks, [0xC001UL, 0xC002UL])
  // Wipe: both full-size, the second registered under the line.
  mode.set(@widgets.Wipe)
  f.frame()
  assert_eq((rect(first_key).x, rect(first_key).w), (0.0F, 200.0F))
  assert_eq((rect(second_key).x, rect(second_key).w), (0.0F, 200.0F))
  width.set(300)
  pos.set(0.25)
  f.frame()
  assert_eq(rect(first_key).w, 300.0F)
  assert_true((rect(second_key).w - 300).abs() < 0.001)
  let clip = rect(@widgets.part_key(78001UL, 0x5345434EUL))
  assert_eq((clip.x, clip.w), (75.0F, 225.0F))
  f.click_at(30, 30)
  f.click_at(120, 30)
  f.frame()
  assert_eq(clicks, [0xC001UL, 0xC002UL, 0xC001UL, 0xC002UL])
  // Overlay: full-size too, and its paint carries the opacity.
  mode.set(@widgets.Overlay)
  width.set(200)
  pos.set(0.3)
  f.frame()
  assert_eq((rect(second_key).x, rect(second_key).w), (0.0F, 200.0F))
  let outer = f
    .scene()
    .find_unique_by_key(@widgets.part_key(78001UL, 0x5345434EUL))
  assert_eq(f.scene().resolved_paint(outer).unwrap().opacity, 0.3F)
}

///|
test "compare divider steps by keyboard in every mode and drag uses the view" {
  let (f, _mode, pos, _, _, _, _) = compare_fx(@widgets.Overlay)
  let handle_key = @widgets.part_key(78001UL, 0x48444C45UL)
  assert_eq(f.ax_by_key(handle_key).value, "50%")
  assert_true(f.driver.focus_id(f.scene().find_unique_by_key(handle_key)))
  f.frame()
  f.step_key(@engine.vk_right)
  assert_eq(pos.get(), 0.51)
  // Two moves before one frame land from the view's own rectangle.
  let r = f.key_rect(handle_key)
  f.driver.push_pointer(r.x + 6.0F, r.y + 4.0F, Down)
  f.driver.push_pointer(r.x + 66.0F, r.y + 4.0F, Move)
  f.driver.push_pointer(r.x + 66.0F, r.y + 4.0F, Up)
  f.frame()
  assert_true(pos.get() > 0.75 && pos.get() < 0.9)
}

///|
test "compare divider mirrors in right-to-left" {
  let f = fx()
  f.driver.bind_direction(f.scope, () => @engine.Rtl)
  let pos = f.scope.signal(0.25)
  f.ui.compare_view(
    f.scope,
    f.root,
    78009UL,
    (s, n) => {
      f.ui.surface(
        s,
        n,
        layout=@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(80.0)),
      )
      |> ignore
    },
    (s, n) => {
      f.ui.surface(
        s,
        n,
        layout=@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(80.0)),
      )
      |> ignore
    },
    () => pos.get(),
    v => pos.set(v),
    mode=() => @widgets.Wipe,
    layout=@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(80.0)),
  )
  |> ignore
  f.frame()
  let handle = f.key_rect(@widgets.part_key(78009UL, 0x48444C45UL))
  // Position 0.25 measured from the right: the line sits at x = 150 - 10.
  assert_true((handle.x + 10.0F - 430.0F).abs() < 0.1F)
}
