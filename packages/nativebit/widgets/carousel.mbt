///|
/// More slides than this show "3 / 20" in place of dots.
let carousel_dots_max : Int32 = 10

///|
/// The slide `by` steps from `index` of `count`, or `index` when there is none that way: past an
/// end only a `wrap` carousel goes on, at the other one.
pub fn carousel_step(
  index : Int32,
  count : Int32,
  by : Int32,
  wrap : Bool,
) -> Int32 {
  guard count > 0 else { return 0 }
  let index = index.clamp(min=0, max=count - 1)
  if wrap {
    ((index + by) % count + count) % count
  } else {
    (index + by).clamp(min=0, max=count - 1)
  }
}

///|
/// Slides shown one at a time, `height` pt tall, with previous and next buttons and a dot for each.
/// The caller owns `index`, counted from 0; `on_change` gets the slide asked for. `build` fills a
/// slide each time it comes up and its scope ends when the next one does, so what must outlive that
/// belongs to the caller. `wrap` goes on from the last slide to the first.
///
/// Left, Right, Home and End work from any control in it that does not use them itself. The dots
/// are for the pointer and assistive technology and take no focus. AX reads a group named `label`,
/// the slide a group in it named by `name`.
///
/// It moves by itself only when `auto_ms`, the time each slide stays, is above 0, and then stands
/// still while the pointer or focus is on it, at the last slide without `wrap`, and in a hidden
/// window, which it does not wake. Give people a way to stop it that sets `auto_ms` to 0.
///
/// Pass the installed extension as `motion` to slide a new slide in from the side it lies on.
/// Reduced motion makes it jump, and stops the automatic change until the slide is changed by hand.
pub fn Ui::carousel(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  count : () -> Int32,
  index : () -> Int32,
  on_change : (Int32) -> Unit,
  build : (@signal.Scope, @signal.NodeHandle, Int32) -> Unit,
  name~ : (Int32) -> String = i => self.word(Slide(i + 1), "Slide \{i + 1}"),
  height~ : Float = 200.0,
  wrap~ : Bool = false,
  auto_ms~ : () -> Int32 = () => 0,
  enabled~ : () -> Bool = always,
  motion? : @signal.WorkbenchExt,
) -> @signal.NodeHandle {
  let total = sc.memo(() => count().max(0))
  let current = sc.memo(() => index().clamp(min=0, max=(total.get() - 1).max(0)))
  // Which way the change in hand goes, `0` when it did not start here.
  let mut way = 0
  let go = (to : Int32, by : Int32) => {
    if enabled() && to != current.peek() && to >= 0 && to < total.peek() {
      way = by
      on_change(to)
      way = 0
    }
  }
  let step = (by : Int32) => {
    go(carousel_step(current.peek(), total.peek(), by, wrap), by)
  }
  let root = self.add_box(sc, parent, key)
  root.bind_layout(() => {
    ..@engine.LayoutStyle::default(),
    direction: Column,
    flex_shrink: 0.0,
    gap: self.metrics.get().space(Sm),
  })
  self.driver.set_ax_role(root, Some(Group)) |> ignore
  self.driver.set_ax_label(root, label) |> ignore
  self.driver.on_keys(root, () => {
    let chord = (code : UInt32) => @engine.chord_key(0U, code)
    [
      (chord(self.inline_arrow(sc, false, false)), () => step(-1)),
      (chord(self.inline_arrow(sc, true, false)), () => step(1)),
      (chord(@engine.vk_home), () => go(0, -1)),
      (chord(@engine.vk_end), () => go(total.peek() - 1, 1)),
    ]
  })
  |> ignore
  let view = self.add_box(sc, root, part_key(key, 0x43525657UL), layout={
    ..@engine.LayoutStyle::default().with_h(Pt(height)),
    direction: Row,
    flex_shrink: 0.0,
    overflow: Clip,
  })
  self.driver.on_drag(view, touch_x=true, e => {
    let dx = self.inline_delta(sc, e.x - e.start_x)
    if e.phase is Up && dx.abs() >= 24 && dx.abs() > (e.y - e.start_y).abs() {
      self.driver.claim_drag() |> ignore
      step(if dx < 0 { 1 } else { -1 })
    }
  })
  |> ignore
  let width = self.driver.watch_layout(view)
  let slide_keys = part_key(key, 0x4352534CUL)
  let mut shown = -1
  @signal.for_each_in(
    sc,
    view,
    () => {
      if total.get() == 0 {
        []
      } else {
        [part_key(slide_keys, current.get().to_uint64())]
      }
    },
    (s, k) => {
      let at = current.peek()
      let slide = self.new_box(s, k, layout={
        ..@engine.LayoutStyle::default(),
        direction: Column,
        flex_grow: 1.0,
        flex_shrink: 1.0,
      })
      self.driver.set_ax_role(slide, Some(Group)) |> ignore
      self.bind_ax_label(s, slide, () => {
        self.word(
          SlidePosition(name(at), at + 1, total.get()),
          "\{name(at)}, \{at + 1} of \{total.get()}",
        )
      })
      if motion is Some(ext) && shown >= 0 {
        let side = if way != 0 { way } else { at - shown }
        let from = sc.graph().untrack(width).w *
          (if side < 0 { -1.0 } else { 1.0 })
        self.transition(slide, ext, [
          @engine.SpringSpec::new(
            TranslateX,
            @engine.SpringConfig::snappy(),
            initial=Scalar(self.inline_delta(sc, from).to_double()),
          ),
        ])
        |> ignore
        ext.bind_transform(slide, () => @engine.TransformStyle::default())
      }
      shown = at
      build(s, slide, at)
      slide
    },
  )
  let bar = self.add_box(sc, root, part_key(key, 0x43524252UL), layout={
    ..@engine.LayoutStyle::default(),
    direction: Row,
    align_items: Center,
    justify_content: Center,
    flex_shrink: 0.0,
  })
  let previous = self.glyph_button(
    sc,
    bar,
    part_key(key, 0x43525052UL),
    () => "‹",
    () => self.word(PreviousSlide, "Previous slide"),
    () => step(-1),
    enabled=() => enabled() && total.get() > 1 && (wrap || current.get() > 0),
  )
  let dot_keys = part_key(key, 0x43524454UL)
  @signal.for_each_in(
    sc,
    bar,
    () => {
      let n = total.get()
      if n > carousel_dots_max {
        [dot_keys]
      } else {
        Array::makei(n, i => part_key(dot_keys, i.to_uint64() + 1UL))
      }
    },
    (s, k) => {
      if k == dot_keys {
        let text = self.new_text(
          s,
          k,
          () => "\{current.get() + 1} / \{total.get()}",
          size=m => m.label_size_pt,
          color=p => if enabled() { p.text_muted } else { p.text_disabled },
        )
        self.driver.set_ax_hidden(text, true) |> ignore
        return text
      }
      let mut i = 0
      while part_key(dot_keys, i.to_uint64() + 1UL) != k {
        i = i + 1
      }
      let at = i
      self.carousel_dot(
        s,
        k,
        () => current.get() == at,
        enabled,
        () => name(at),
        () => go(at, 0),
      )
    },
  )
  let next = self.glyph_button(
    sc,
    bar,
    part_key(key, 0x43524E58UL),
    () => "›",
    () => self.word(NextSlide, "Next slide"),
    () => step(1),
    enabled=() => {
      enabled() && total.get() > 1 && (wrap || current.get() < total.get() - 1)
    },
  )
  let on_previous = self.driver.watch_focus(previous)
  let on_next = self.driver.watch_focus(next)
  sc.effect(() => {
    // The arrow a press just disabled would drop focus with it.
    guard !wrap && enabled() && total.get() > 1 else { return }
    if current.get() == 0 && on_previous() {
      self.driver.focus_id(next.id()) |> ignore
    } else if current.get() == total.get() - 1 && on_next() {
      self.driver.focus_id(previous.id()) |> ignore
    }
  })
  let hover = self.driver.watch_hover(root)
  let focus = self.driver.watch_focus(root)
  let timer = self.driver.timer(sc, () => {
    if !(motion is Some(ext) && ext.reduced_motion()) {
      step(1)
    }
  })
  sc.effect(() => {
    let ms = auto_ms()
    // Read also when it wraps: each slide starts the timer for the next one.
    let at = current.get()
    let more = total.get() > 1 && (wrap || at < total.get() - 1)
    if ms > 0 && more && enabled() {
      timer.start(ms)
    } else {
      timer.stop()
    }
  })
  sc.effect(() => timer.set_paused(hover() || focus() || !sc.is_shown()))
  root
}

///|
fn Ui::carousel_dot(
  self : Ui,
  sc : @signal.Scope,
  key : UInt64,
  current : () -> Bool,
  enabled : () -> Bool,
  name : () -> String,
  on_press : () -> Unit,
) -> @signal.NodeHandle {
  let node = self.new_box(sc, key, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(18.0)).with_h(Pt(24.0)),
    direction: Row,
    align_items: Center,
    justify_content: Center,
    flex_shrink: 0.0,
  })
  node.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), radius: @nb.Corners::all(6.0), })
  })
  node.bind_style_deltas(() => {
    self.palette.get().control_style(Ghost, disabled=!enabled()).deltas(0.0)
  })
  node.bind_control_flags(() => control_flags(enabled(), 0U, focusable=false))
  let dot = self.add_box(sc, node, part_key(key, 0x444F5420UL), layout={
    ..@engine.LayoutStyle::default().with_w(Pt(8.0)).with_h(Pt(8.0)),
    flex_shrink: 0.0,
  })
  dot.bind_paint(() => {
    let p = self.palette.get()
    Some({
      ..@engine.PaintStyle::default(),
      bg: if !enabled() {
        p.border
      } else if current() {
        p.accent
      } else {
        p.text_disabled
      },
      radius: @nb.Corners::all(4.0),
    })
  })
  self.driver.set_ax_hidden(dot, true) |> ignore
  self.driver.on_action(node, on_press) |> ignore
  self.driver.set_ax_role(node, Some(Button)) |> ignore
  self.bind_ax_label(sc, node, () => {
    if current() {
      self.word(CurrentSlide(name()), "\{name()}, current")
    } else {
      name()
    }
  })
  node
}
