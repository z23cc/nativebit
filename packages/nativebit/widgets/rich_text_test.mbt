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
  assert_true(self.driver.frame(shaper) is (Staged(Accepted) | Unchanged))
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
  assert_true(f.driver.cursor() is Some(PointingHand))
  f.click_at(x, y)
  assert_eq(pressed, ["docs", "docs", "help"])
}

///|
test "links are Tab stops, take Return and Space, and are links for assistive technology" {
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
  let ax = ax_view(f.driver.encode_ax_packet_v7(1U).unwrap())
  assert_eq(ax.filter(r => r.role == 25U).map(r => r.label), [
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

///|
test "a wrapped link has one hit box per stretch and one keyboard stop" {
  let pressed = []
  let (f, node) = rich_fx(60.0, pressed)
  let shaper = @engine.DeterministicMetricsShaper::new()
  f.frame_with(shaper)
  let links = f.scene().children_ids(node.id())
  assert_eq(links.length(), 3)
  let docs = links[1]
  let extra = f.scene().children_ids(docs)
  assert_eq(extra.length(), 1)
  assert_eq(
    [docs, extra[0]].map(id => f.scene().abs_rect(id).unwrap()),
    f.driver.text_range_rects(node, 4, 13),
  )
  ignore(f.press(@engine.vk_tab))
  assert_eq(f.focused(), docs)
  ignore(f.press(@engine.vk_return))
  ignore(f.press(@engine.vk_space))
  assert_eq(pressed, ["docs", "docs"])
  ignore(f.press(@engine.vk_tab))
  assert_eq(f.focused(), links[2])
}

///|
/// Every stretch of the only link of `node` lies on the text of `[start, end)`.
fn Fx::check_link(
  self : Fx,
  node : @signal.NodeHandle,
  start : Int32,
  end : Int32,
) -> Array[@nb.Rect] raise {
  let first = self.scene().children_ids(node.id())[1]
  let boxes = [first, ..self.scene().children_ids(first)]
    .map(id => self.scene().abs_rect(id).unwrap())
    .filter(r => r.w > 0.0)
  assert_eq(boxes, self.driver.text_range_rects(node, start, end))
  boxes
}

///|
test "links follow a popover that shrinks to fit the window" {
  let f = layered_fx(w=120.0, h=300.0)
  let pressed = []
  let opened : Ref[@signal.NodeHandle?] = Ref(None)
  let wide = f.scope.signal(false)
  assert_true(
    f.ui.popover(
      f.scope,
      20UL,
      f.root,
      () => true,
      (s, panel) => {
        let node = f.ui.rich_text(
          s,
          panel,
          () => {
            [
              @widgets.RichRun::new(
                if wide.get() {
                  "see now "
                } else {
                  "see "
                },
              ),
              @widgets.RichRun::new("a docs page about it", on_press=() => {
                pressed.push("docs")
              }),
            ]
          },
          size=10.0,
          color=p => p.text_primary,
        )
        opened.val = Some(node)
      },
      _ => (),
    ),
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  let frame = () => {
    f.driver.frame(shaper, viewport_w=120.0, viewport_h=640.0) |> ignore
  }
  frame()
  let node = opened.val.unwrap()
  assert_true(f.check_link(node, 4, 24).length() > 1)
  wide.set(true)
  frame()
  let boxes = f.check_link(node, 8, 28)
  assert_true(boxes.length() > 1)
  let (x, y) = center(boxes[1])
  f.click_at(x, y)
  assert_eq(pressed, ["docs"])
}

///|
test "links follow text that a layout reader changes in the same frame" {
  let f = layered_fx(w=400.0)
  let column = f.ui.surface(f.scope, f.root, key=10UL)
  let above = f.ui.text(f.scope, column, () => "above", size=10.0, color=p => {
    p.text_primary
  })
  let width = f.driver.watch_layout(above)
  let node = f.ui.rich_text(
    f.scope,
    column,
    () => {
      [
        @widgets.RichRun::new(if width().w > 0.0 { "laid out " } else { "" }),
        @widgets.RichRun::new("docs", key=1UL, on_press=() => ()),
      ]
    },
    size=10.0,
    color=p => p.text_primary,
  )
  f.frame_with(@engine.DeterministicMetricsShaper::new())
  assert_eq(f.check_link(node, 9, 13).length(), 1)
}

///|
test "reactive runs add, move and remove a link with its action" {
  let f = layered_fx(w=120.0)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let pressed = []
  let phase = f.scope.signal(0)
  let node = f.ui.rich_text(
    f.scope,
    f.root,
    () => {
      match phase.get() {
        1 =>
          [
            @widgets.RichRun::new("abc", on_press=() => pressed.push("abc")),
            @widgets.RichRun::new("def"),
          ]
        2 =>
          [
            @widgets.RichRun::new("abc"),
            @widgets.RichRun::new("def", on_press=() => pressed.push("def")),
          ]
        _ => [@widgets.RichRun::new("abcdef")]
      }
    },
    size=10.0,
    color=p => p.text_primary,
  )
  f.frame_with(shaper)
  let base = f.driver.live_action_count()
  let (x1, y1) = center(f.driver.text_range_rects(node, 0, 3)[0])
  let (x2, y2) = center(f.driver.text_range_rects(node, 3, 6)[0])
  phase.set(1)
  f.frame_with(shaper)
  assert_eq(f.driver.live_action_count(), base + 1)
  let children = f.scene().children_ids(node.id())
  assert_eq(children.length(), 2)
  let link = children[1]
  assert_eq(
    f.scene().abs_rect(link),
    Some(f.driver.text_range_rects(node, 0, 3)[0]),
  )
  f.click_at(x1, y1)
  assert_eq(pressed, ["abc"])
  phase.set(2)
  f.frame_with(shaper)
  assert_false(f.scene().is_valid(link))
  let link = f.scene().children_ids(node.id())[1]
  assert_eq(
    f.scene().abs_rect(link),
    Some(f.driver.text_range_rects(node, 3, 6)[0]),
  )
  f.click_at(x1, y1)
  f.click_at(x2, y2)
  assert_eq(pressed, ["abc", "def"])
  phase.set(0)
  f.frame_with(shaper)
  assert_false(f.scene().is_valid(link))
  assert_eq(f.scene().children_ids(node.id()).length(), 1)
  assert_eq(f.driver.live_action_count(), base)
  assert_eq(f.driver.accepted_action_count(), base)
  f.click_at(x2, y2)
  assert_eq(pressed, ["abc", "def"])
}

///|
test "a link with a key keeps its press and its focus when its text and place change" {
  let f = layered_fx(w=200.0)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let pressed = []
  let phase = f.scope.signal(0)
  let node = f.ui.rich_text(
    f.scope,
    f.root,
    () => {
      let n = phase.get()
      let link = (text, key) => {
        @widgets.RichRun::new(text, key~, on_press=() => {
          pressed.push("\{key} in \{n}")
        })
      }
      match n {
        0 => [link("open", 1UL), link("close", 2UL)]
        1 => [link("close", 2UL), link("open again", 1UL)]
        // Two links of one key are told apart by their order.
        _ => [link("one", 1UL), link("two", 1UL)]
      }
    },
    size=10.0,
    color=p => p.text_primary,
  )
  f.frame_with(shaper)
  let (x, y) = center(f.driver.text_range_rects(node, 0, 4)[0])
  f.driver.push_pointer(x, y, Down)
  let open = f.focused()
  phase.set(1)
  f.frame_with(shaper)
  assert_eq(f.focused(), open)
  let place = f.driver.text_range_rects(node, 5, 15)[0]
  assert_eq(f.scene().abs_rect(open), Some(place))
  let (x, y) = center(place)
  f.driver.push_pointer(x, y, Up)
  ignore(f.press(@engine.vk_return))
  assert_eq(pressed, ["1 in 1", "1 in 1"])
  phase.set(2)
  f.frame_with(shaper)
  assert_eq(f.focused(), open)
  let links = f.scene().children_ids(node.id())
  assert_eq(links.length(), 3)
  assert_eq(links[1], open)
}

///|
test "a disabled link takes no input, looks disabled, and says so to assistive technology" {
  let f = layered_fx(w=200.0)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let pressed = []
  let on = f.scope.signal(false)
  let node = f.ui.rich_text(
    f.scope,
    f.root,
    () => {
      [
        @widgets.RichRun::new("docs", enabled=() => on.get(), on_press=() => {
          pressed.push("docs")
        }),
        @widgets.RichRun::new(" help", on_press=() => pressed.push("help")),
      ]
    },
    size=10.0,
    color=p => p.text_primary,
  )
  let link = () => {
    ax_view(f.driver.encode_ax_packet_v7(1U).unwrap()).filter(r => {
      r.role == 25U && r.label == "docs"
    })[0]
  }
  let ink = () => {
    let text = f.scene().children_ids(node.id())[0]
    f.scene().text_runs(text)[0].color()
  }
  f.frame_with(shaper)
  let (x, y) = center(f.driver.text_range_rects(node, 0, 4)[0])
  f.driver.push_pointer(x, y, Move)
  assert_false(f.driver.cursor() is Some(PointingHand))
  f.click_at(x, y)
  ignore(f.press(@engine.vk_tab))
  ignore(f.press(@engine.vk_return))
  assert_eq(pressed, ["help"])
  f.frame_with(shaper)
  assert_eq(link().flags & ax_enabled, 0U)
  assert_eq(ink(), Some(f.ui.palette.peek().text_disabled))
  on.set(true)
  f.frame_with(shaper)
  f.click_at(x, y)
  assert_eq(pressed, ["help", "docs"])
  f.frame_with(shaper)
  assert_true((link().flags & ax_enabled) != 0U)
  assert_eq(ink(), Some(f.ui.palette.peek().accent))
}

///|
test "AX omits the clipped link but keeps the entire paragraph" {
  let (f, _) = rich_fx(
    96.0,
    [],
    format=@engine.TextFormat::new(max_lines=1, ellipsis=true),
  )
  f.frame_with(@engine.DeterministicMetricsShaper::new())
  let ax = ax_view(f.driver.encode_ax_packet_v7(1U).unwrap())
  assert_eq(ax.filter(r => r.role == 25U).map(r => r.label), ["docs page"])
  assert_eq(ax.filter(r => r.role == 5U).map(r => r.label + r.value), [
    "see docs page or help.",
  ])
}
