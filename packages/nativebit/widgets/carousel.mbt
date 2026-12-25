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
/// The stops a carousel with `count` slides and `visible` shown at once can land on.
fn carousel_stops(
  count : Int32,
  visible : Int32,
  by_page : Bool,
  wrap : Bool,
) -> Array[Int32] {
  guard count > 0 else { return [] }
  let vis = visible.max(1).min(count)
  let max_start = if wrap { count - 1 } else { (count - vis).max(0) }
  if !by_page {
    return Array::makei(max_start + 1, i => i)
  }
  let stops : Array[Int32] = []
  let mut i = 0
  while i <= max_start {
    stops.push(i)
    if i == max_start {
      break
    }
    i = (i + vis).min(max_start)
  }
  stops
}

///|
/// Slides shown one or several at a time, `height` pt tall, with previous and next buttons and a
/// dot for each stop. The caller owns `index`, counted from 0; `on_change` gets the slide asked
/// for. `visible` shows that many full slides side by side; `by_page` steps by `visible` instead of
/// one; `peek` shows that many points of the neighbouring slide on each side where one exists.
/// `build` fills each mounted slide and its scope ends when that slide leaves the view, so what
/// must outlive that belongs to the caller. `wrap` goes on from the last slide to the first.
///
/// Left, Right, Home and End work from any control in it that does not use them itself. All
/// mounted slides stay in the focus order. The dots are for the pointer and assistive technology
/// and take no focus. AX reads a group named `label` (with the visible range as its value when
/// more than one slide shows), and each slide a group in it named by `name`.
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
  visible~ : Int32 = 1,
  by_page~ : Bool = false,
  peek~ : Float = 0.0,
) -> @signal.NodeHandle {
  let total = sc.memo(() => count().max(0))
  let vis = sc.memo(() => visible.max(1).min(total.get().max(1)))
  let max_start = () => {
    if wrap {
      (total.get() - 1).max(0)
    } else {
      (total.get() - vis.get()).max(0)
    }
  }
  let current = sc.memo(() => index().clamp(min=0, max=max_start()))
  let peek_pt : Float = if peek.is_finite() && peek > 0.0 { peek } else { 0.0 }
  let gap = () => {
    if visible > 1 || peek_pt > 0.0 {
      self.metrics.get().space(Sm)
    } else {
      0.0
    }
  }
  // Which way the change in hand goes, `0` when it did not start here.
  let mut way = 0
  let go = (to : Int32, by : Int32) => {
    let hi = sc.graph().untrack(max_start)
    if enabled() && to != current.peek() && to >= 0 && to <= hi {
      way = by
      on_change(to)
      way = 0
    }
  }
  let step = (dir : Int32) => {
    let by = dir * (if by_page { vis.peek() } else { 1 })
    let to = if wrap {
      carousel_step(current.peek(), total.peek(), by, true)
    } else {
      (current.peek() + by).clamp(min=0, max=sc.graph().untrack(max_start))
    }
    go(to, dir)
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
  sc.effect(() => {
    let n = total.get()
    let v = vis.get()
    if n > 0 && v > 1 {
      let first = current.get() + 1
      let last = (current.get() + v - 1) % n + 1
      self.driver.set_ax_value(
        root,
        self.word(SlideRange(first, last, n), "\{first} to \{last} of \{n}"),
      )
      |> ignore
    } else {
      self.driver.set_ax_value(root, "") |> ignore
    }
  })
  self.driver.on_keys(root, () => {
    let chord = (code : UInt32) => @engine.chord_key(0U, code)
    [
      (chord(self.inline_arrow(sc, false, false)), () => step(-1)),
      (chord(self.inline_arrow(sc, true, false)), () => step(1)),
      (chord(@engine.vk_home), () => go(0, -1)),
      (chord(@engine.vk_end), () => go(sc.graph().untrack(max_start), 1)),
    ]
  })
  |> ignore
  let view = self.add_box(sc, root, part_key(key, 0x43525657UL))
  view.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_h(Pt(height)),
    direction: Row,
    flex_shrink: 0.0,
    gap: gap(),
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
  let prev_keys = part_key(key, 0x4352504BUL)
  let next_keys = part_key(key, 0x43524E4BUL)
  let has_prev = () => {
    peek_pt > 0.0 && total.get() > vis.get() && (wrap || current.get() > 0)
  }
  let has_next = () => {
    peek_pt > 0.0 &&
    total.get() > vis.get() &&
    (wrap || current.get() < max_start())
  }
  let peek_w = () => peek_pt.min((width().w / 4.0).max(0.0))
  let slide_w = () => {
    let w = width().w
    let g = gap()
    let p = peek_w()
    let v = Float::from_int(vis.get())
    let taken = (if has_prev() { p + g } else { 0.0 }) +
      (if has_next() { p + g } else { 0.0 }) +
      g * (v - 1.0)
    ((w - taken) / v).max(1.0)
  }
  let mount_slide = (
    s : @signal.Scope,
    k : UInt64,
    at : Int32,
    layout : @engine.LayoutStyle,
  ) => {
    let slide = self.new_box(s, k, layout~)
    self.driver.set_ax_role(slide, Some(Group)) |> ignore
    self.bind_ax_label(s, slide, () => {
      self.word(
        SlidePosition(name(at), at + 1, total.get()),
        "\{name(at)}, \{at + 1} of \{total.get()}",
      )
    })
    build(s, slide, at)
    slide
  }
  let mount_peek = (
    slot_key : UInt64,
    key_ns : UInt64,
    active : () -> Bool,
    slide_idx : () -> Int32,
    align_end : Bool,
  ) => {
    guard peek_pt > 0.0 else { return }
    let slot = self.add_box(sc, view, slot_key)
    slot.bind_layout(() => {
      ..@engine.LayoutStyle::default().with_w(
        Pt(if active() { peek_w() } else { 0.0 }),
      ),
      direction: Row,
      justify_content: if align_end {
        End
      } else {
        Start
      },
      flex_shrink: 0.0,
      overflow: Clip,
    })
    @signal.for_each_in(
      sc,
      slot,
      () => {
        if active() {
          [part_key(key_ns, slide_idx().to_uint64())]
        } else {
          []
        }
      },
      (s, k) => {
        let at = sc.graph().untrack(slide_idx)
        let slide = mount_slide(s, k, at, {
          ..@engine.LayoutStyle::default().with_w(
            Pt(sc.graph().untrack(slide_w)),
          ),
          direction: Column,
          flex_shrink: 0.0,
        })
        slide.bind_layout(() => {
          ..@engine.LayoutStyle::default().with_w(Pt(slide_w())),
          direction: Column,
          flex_shrink: 0.0,
        })
        slide
      },
    )
  }
  mount_peek(
    part_key(key, 0x43525053UL),
    prev_keys,
    has_prev,
    () => (current.get() - 1 + total.get()) % total.get(),
    true,
  )
  let mut shown = -1
  let track = if peek_pt > 0.0 {
    let box = self.add_box(sc, view, part_key(key, 0x43525452UL))
    box.bind_layout(() => {
      ..@engine.LayoutStyle::default().with_w(Pt(0.0)),
      direction: Row,
      flex_grow: 1.0,
      flex_shrink: 1.0,
      gap: gap(),
    })
    box
  } else {
    view
  }
  @signal.for_each_in(
    sc,
    track,
    () => {
      let n = total.get()
      if n == 0 {
        []
      } else {
        let start = current.get()
        Array::makei(vis.get(), j => {
          part_key(slide_keys, ((start + j) % n).to_uint64())
        })
      }
    },
    (s, k) => {
      let n = total.peek()
      let start = current.peek()
      let mut at = start
      for j in 0..<vis.peek() {
        let idx = (start + j) % n
        if part_key(slide_keys, idx.to_uint64()) == k {
          at = idx
          break
        }
      }
      let slide = mount_slide(s, k, at, {
        ..@engine.LayoutStyle::default().with_w(Pt(0.0)),
        direction: Column,
        flex_grow: 1.0,
        flex_shrink: 1.0,
      })
      if motion is Some(ext) && shown >= 0 {
        let side = if way != 0 { way } else { start - shown }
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
      shown = start
      slide
    },
  )
  mount_peek(
    part_key(key, 0x43524E53UL),
    next_keys,
    has_next,
    () => (current.get() + vis.get()) % total.get(),
    false,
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
    enabled=() => {
      enabled() && total.get() > vis.get() && (wrap || current.get() > 0)
    },
  )
  let dot_keys = part_key(key, 0x43524454UL)
  let stops = sc.memo(() => {
    carousel_stops(total.get(), vis.get(), by_page, wrap)
  })
  @signal.for_each_in(
    sc,
    bar,
    () => {
      let list = stops.get()
      if list.length() > carousel_dots_max {
        [dot_keys]
      } else {
        list.map(i => part_key(dot_keys, i.to_uint64() + 1UL))
      }
    },
    (s, k) => {
      if k == dot_keys {
        let text = self.new_text(
          s,
          k,
          () => {
            let n = total.get()
            let v = vis.get()
            if v > 1 && n > 0 {
              let first = current.get() + 1
              let last = (current.get() + v - 1) % n + 1
              "\{first}–\{last} / \{n}"
            } else {
              "\{current.get() + 1} / \{n}"
            }
          },
          size=m => m.label_size_pt,
          color=p => if enabled() { p.text_muted } else { p.text_disabled },
        )
        self.driver.set_ax_hidden(text, true) |> ignore
        return text
      }
      let list = stops.peek()
      let mut at = 0
      for stop in list {
        if part_key(dot_keys, stop.to_uint64() + 1UL) == k {
          at = stop
          break
        }
      }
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
      enabled() &&
      total.get() > vis.get() &&
      (wrap || current.get() < max_start())
    },
  )
  let on_previous = self.driver.watch_focus(previous)
  let on_next = self.driver.watch_focus(next)
  sc.effect(() => {
    // The arrow a press just disabled would drop focus with it.
    guard !wrap && enabled() && total.get() > vis.get() else { return }
    if current.get() == 0 && on_previous() {
      self.driver.focus_id(next.id()) |> ignore
    } else if current.get() == max_start() && on_next() {
      self.driver.focus_id(previous.id()) |> ignore
    }
  })
  let in_view = self.driver.watch_focus(view)
  let mut had_view_focus = false
  sc.effect(() => {
    let now = in_view()
    let _ = current.get()
    if had_view_focus &&
      !now &&
      !self.scene().focused_id().is_present() &&
      enabled() &&
      total.get() > 0 {
      self.focus_soon(track)
    }
    had_view_focus = now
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
    let more = total.get() > vis.get() && (wrap || at < max_start())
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
