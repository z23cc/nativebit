///|
/// A paragraph of 10 pt letters 6 pt wide in a box `w` wide: "see " + link "docs page" + " or " +
/// link "help" + ".".
fn rich_fx(
  w : Float,
  pressed : Array[String],
  format~ : @engine.TextFormat = @engine.TextFormat::plain(),
) -> (Fx, @signal.NodeHandle) {
  let f = layered_fx(w~)
  let node = f.ui.rich_text(
    f.scope,
    f.root,
    () => {
      [
        @widgets.RichRun::new("see "),
        @widgets.RichRun::new("docs page", on_press=() => pressed.push("docs")),
        @widgets.RichRun::new(" or "),
        @widgets.RichRun::new("help", weight=Bold, on_press=() => {
          pressed.push("help")
        }),
        @widgets.RichRun::new("."),
      ]
    },
    size=10.0,
    color=p => p.text_primary,
    format~,
  )
  (f, node)
}

///|
fn Fx::frame_with(
  self : Fx,
  shaper : @engine.DeterministicMetricsShaper,
) -> Unit raise {
  assert_true(self.driver.frame(shaper) is (Staged(_) | Unchanged))
}

///|
fn Fx::click_at(self : Fx, x : Float, y : Float) -> Unit {
  self.driver.push_pointer(x, y, Down)
  self.driver.push_pointer(x, y, Up)
}

///|
fn center(r : @nb.Rect) -> (Float, Float) {
  (r.x + r.w * 0.5, r.y + r.h * 0.5)
}

///|
test "a link answers the pointer on every line it covers, and nothing else does" {
  let pressed = []
  let (f, node) = rich_fx(60.0, pressed)
  let shaper = @engine.DeterministicMetricsShaper::new()
  f.frame_with(shaper)
  let docs = f.driver.text_range_rects(node, 4, 13)
  assert_eq(docs.length(), 2)
  assert_true(docs[1].y > docs[0].y)
  for r in docs {
    let (x, y) = center(r)
    f.click_at(x, y)
  }
  assert_eq(pressed, ["docs", "docs"])
  let (x, y) = center(f.driver.text_range_rects(node, 0, 3)[0])
  f.click_at(x, y)
  assert_eq(pressed.length(), 2)
  let (x, y) = center(f.driver.text_range_rects(node, 17, 21)[0])
  f.driver.push_pointer(x, y, Move)
  assert_true(f.driver.is_over_link())
  f.click_at(x, y)
  assert_eq(pressed, ["docs", "docs", "help"])
}

///|
test "links are Tab stops, take Return and Space, and are buttons for assistive technology" {
  let pressed = []
  let (f, _) = rich_fx(400.0, pressed)
  let shaper = @engine.DeterministicMetricsShaper::new()
  f.frame_with(shaper)
  f.press(@engine.vk_tab) |> ignore
  f.press(@engine.vk_return) |> ignore
  f.press(@engine.vk_tab) |> ignore
  f.press(@engine.vk_space) |> ignore
  assert_eq(pressed, ["docs", "help"])
  f.frame_with(shaper)
  let ax = ax_view(f.driver.encode_ax_packet_v5(1U).unwrap())
  assert_eq(ax.filter(r => r.role == 2U).map(r => r.label), [
    "docs page", "help",
  ])
  assert_eq(ax.filter(r => r.role == 5U).map(r => r.label + r.value), [
    "see docs page or help.",
  ])
}

///|
test "a link that the line limit hides takes no focus" {
  let pressed = []
  let (f, node) = rich_fx(
    96.0,
    pressed,
    format=@engine.TextFormat::new(max_lines=1, ellipsis=true),
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  f.frame_with(shaper)
  assert_true(node.is_text_truncated())
  assert_eq(f.driver.text_range_rects(node, 17, 21), [])
  f.press(@engine.vk_tab) |> ignore
  f.press(@engine.vk_tab) |> ignore
  f.press(@engine.vk_return) |> ignore
  assert_eq(pressed, ["docs"])
}
