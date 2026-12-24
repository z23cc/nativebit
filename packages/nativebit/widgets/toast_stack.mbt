///|
/// What one toast of a `Toasts` says. `duration_ms` is how long it stays, `0` until it is
/// dismissed; a toast with `progress`, from 0 to 1, stays unless a duration is given. The action
/// button runs its handler and dismisses the toast. Without `closable` there is no close button.
pub struct ToastSpec {
  text : String
  detail : String
  tone : Tone
  duration_ms : Int32
  progress : Float?
  closable : Bool
  priv action : (String, () -> Unit)?
}

///|
pub fn ToastSpec::new(
  text : String,
  detail~ : String = "",
  tone~ : Tone = Neutral,
  duration_ms? : Int32,
  progress? : Float,
  action? : (String, () -> Unit),
  closable~ : Bool = true,
) -> ToastSpec {
  let duration_ms = match (duration_ms, progress) {
    (Some(ms), _) => ms.max(0)
    (None, Some(_)) => 0
    (None, None) => 5000
  }
  { text, detail, tone, duration_ms, progress, closable, action, }
}

///|
priv struct ToastEntry {
  id : UInt64
  spec : ToastSpec
  /// Counts the updates, so that each one starts its time again.
  round : Int32
}

///|
/// How many toasts wait at most.
let toast_waiting_max : Int32 = 32

///|
/// The toasts of a window, oldest first. At most `limit` show; the rest wait, and their time does
/// not run until there is room. `Ui::toast_stack` shows them.
///
/// At most 32 wait. One more drops the oldest waiting toast that would have gone by itself, or
/// else the oldest waiting one, together with its action: `update` then answers `false` for it.
struct Toasts {
  scope : @signal.Scope
  entries : @signal.Signal[Array[ToastEntry]]
  limit : Int32
  mut next : UInt64
}

///|
/// A list that lives as long as `sc`; after that every call does nothing.
pub fn Toasts::new(sc : @signal.Scope, limit~ : Int32 = 3) -> Toasts {
  { scope: sc, entries: sc.signal([]), limit: limit.max(1), next: 0UL, }
}

///|
/// Adds a toast and returns its id, which is never used again.
pub fn Toasts::push(self : Toasts, spec : ToastSpec) -> UInt64 {
  self.next = self.next + 1UL
  let id = self.next
  if !self.scope.is_disposed() {
    let entries = self.entries.peek().copy()
    if entries.length() >= self.limit + toast_waiting_max {
      let mut drop = self.limit
      for i in self.limit..<entries.length() {
        if entries[i].spec.duration_ms > 0 {
          drop = i
          break
        }
      }
      entries.remove(drop) |> ignore
    }
    entries.push({ id, spec, round: 0, })
    self.entries.set(entries)
  }
  id
}

///|
/// Changes toast `id` where it is and starts its time again. `false`, with nothing shown, once it
/// is gone: a late answer does not bring back what the user dismissed.
pub fn Toasts::update(self : Toasts, id : UInt64, spec : ToastSpec) -> Bool {
  guard !self.scope.is_disposed() &&
    self.entries.peek().search_by(entry => entry.id == id) is Some(i) else {
    return false
  }
  let entries = self.entries.peek().copy()
  entries[i] = { id, spec, round: entries[i].round + 1, }
  self.entries.set(entries)
  true
}

///|
pub fn Toasts::dismiss(self : Toasts, id : UInt64) -> Unit {
  guard !self.scope.is_disposed() &&
    self.entries.peek().iter().any(entry => entry.id == id) else {
    return
  }
  self.entries.set(self.entries.peek().filter(entry => entry.id != id))
}

///|
pub fn Toasts::dismiss_all(self : Toasts) -> Unit {
  if !self.scope.is_disposed() && !self.entries.peek().is_empty() {
    self.entries.set([])
  }
}

///|
/// The ids that show, oldest first; a reactive read.
pub fn Toasts::visible(self : Toasts) -> Array[UInt64] {
  if self.scope.is_disposed() {
    []
  } else {
    let entries = self.entries.get()
    Array::makei(entries.length().min(self.limit), i => entries[i].id)
  }
}

///|
/// How many wait for room; a reactive read.
pub fn Toasts::queued(self : Toasts) -> Int32 {
  if self.scope.is_disposed() {
    0
  } else {
    (self.entries.get().length() - self.limit).max(0)
  }
}

///|
/// The corner or edge a stack of toasts grows from.
#derive(Eq, Debug)
pub(all) enum ToastPlace {
  TopLeft
  TopCenter
  TopRight
  BottomLeft
  BottomCenter
  BottomRight
}

///|
/// Shows `toasts` in a stack over the window, dialogs included, the newest nearest the edge of
/// `place`. The stack takes no focus and no Escape of its own, and its key is unique in the window.
///
/// Time stands still for all of them while the pointer or keyboard focus is on the stack and while
/// the window is not the active one, and runs on for what was left. Tab reaches the buttons in it;
/// Escape on one of them dismisses its toast. AX hears each toast as a `Status` of its text, and
/// again when it is updated. A modal dialog or sheet keeps the keyboard until it closes, so until
/// then the buttons of a toast over it are for the pointer and AX only.
///
/// A press on the action button runs what the button said when the press began, and nothing if it
/// says something else by the time of the release. The toasts live no longer than the scope of
/// `toasts` or than the stack: when either goes, all of them do.
///
/// Pass the installed extension as `motion` to bring a toast in from the edge and to slide and
/// fade it out when it is dismissed or expires; the rest then close the gap.
/// Reduced motion, or no extension, removes it at once. While a toast leaves, its buttons
/// no longer answer, and the screen reader hears nothing extra. A programmatic
/// `Toasts::dismiss` is immediate.
pub fn Ui::toast_stack(
  self : Ui,
  sc : @signal.Scope,
  key : UInt64,
  toasts : Toasts,
  folded~ : Bool = false,
  place~ : ToastPlace = BottomRight,
  width~ : Float = 320.0,
  motion? : @signal.WorkbenchExt,
) -> Bool {
  if motion is Some(ext) && !physical_equal(ext.driver(), self.driver) {
    return false
  }
  let top = place is (TopLeft | TopCenter | TopRight)
  let margin : Float = 16.0
  let fitted = () => {
    width.min(self.driver.watch_viewport().0 - margin * 2.0).max(0.0)
  }
  // Clamped to the margins, so a far coordinate is the far edge.
  let far : Float = 1000000.0
  let x = if place is (TopRight | BottomRight) { far } else { 0.0 }
  let spec = @signal.LayerSpec::new(
    key,
    topmost=true,
    placement=ViewportOffset(x, if top { 0.0 } else { far }),
    margin_pt=margin,
  )
  // The list goes with its own scope, and its signal with it: only this one still tells the stack.
  let gone = sc.signal(false)
  let link = toasts.scope.child()
  link.on_cleanup(() => if !sc.is_disposed() { gone.set(true) })
  let visible = () => if gone.get() { [] } else { toasts.visible() }
  let shown = self.driver.show_layer(
    sc,
    () => !visible().is_empty(),
    spec,
    (ls, mount) => {
      let column = self.add_box(ls, mount, part_key(key, 0x54535443UL))
      let hover = self.driver.watch_hover(column)
      let focus = self.driver.watch_focus(column)
      let compact = () => folded && !hover() && !focus()
      column.bind_layout(() => {
        ..@engine.LayoutStyle::default().with_w(Pt(fitted())),
        direction: Column,
        gap: if compact() {
          0
        } else {
          self.metrics.get().space(Sm)
        },
        flex_shrink: 0.0,
      })
      let paused = ls.memo(() => {
        hover() || focus() || !self.driver.window_active()
      })
      let keys = part_key(key, 0x5453544BUL)
      @signal.for_each_in(
        ls,
        column,
        () => {
          let ids = visible().map(id => part_key(keys, id))
          if top {
            ids.rev_in_place()
          }
          ids
        },
        (s, k) => {
          let id = match
            toasts.visible().search_by(id => part_key(keys, id) == k) {
            Some(i) => toasts.visible()[i]
            None => 0UL
          }
          self.toast_card(
            s,
            k,
            toasts,
            id,
            paused,
            () => {
              if compact() {
                let ids = visible()
                ids.length() - 1 - ids.search_by(v => v == id).unwrap_or(0)
              } else {
                0
              }
            },
            if top {
              -1.0
            } else {
              1.0
            },
            motion,
          )
        },
      )
    },
    offset=() => {
      if place is (TopCenter | BottomCenter) {
        ((self.driver.watch_viewport().0 - fitted()) * 0.5 - margin, 0.0)
      } else {
        (0.0, 0.0)
      }
    },
  )
  if shown {
    sc.on_cleanup(() => {
      link.dispose()
      toasts.dismiss_all()
    })
  } else {
    link.dispose()
  }
  shown
}

///|
/// `from` is the side of its place the card comes from: `-1` above, `1` below.
fn Ui::toast_card(
  self : Ui,
  sc : @signal.Scope,
  key : UInt64,
  toasts : Toasts,
  id : UInt64,
  paused : @signal.Memo[Bool],
  depth : () -> Int32,
  from : Float,
  motion : @signal.WorkbenchExt?,
) -> @signal.NodeHandle {
  // What it said last, for as long as its nodes outlive it.
  let mut last : ToastEntry = { id, spec: ToastSpec::new(""), round: 0, }
  let entry = () => {
    if !toasts.scope.is_disposed() &&
      toasts.entries.get().iter().find_first(entry => entry.id == id)
      is Some(entry) {
      last = entry
    }
    last
  }
  let spec = () => entry().spec
  let dismiss = () => toasts.dismiss(id)
  let leaving = sc.signal(false)
  let exit_timer = self.driver.timer(sc, dismiss)
  let mut leaving_round = -1
  // With motion, a dismissal first plays the exit, then removes the toast; an action
  // cannot run twice because every press checks `leaving` first.
  let exit = () => {
    guard !leaving.peek() else { return }
    match motion {
      Some(ext) if !ext.reduced_motion() => {
        leaving_round = entry().round
        leaving.set(true)
        exit_timer.start(280)
      }
      _ => dismiss()
    }
  }
  sc.effect(() => {
    if leaving.get() && entry().round != leaving_round {
      leaving.set(false)
      exit_timer.stop()
    }
  })
  let card = self.new_box(sc, key)
  card.bind_layout(() => {
    let n = depth()
    if n > 0 {
      let inset = Float::from_int(n) * 6
      return {
        ..@engine.LayoutStyle::default().with_h(Pt(8)),
        margin_l: inset,
        margin_r: inset,
        flex_shrink: 0,
        overflow: Clip,
        pad_t: 8,
        border_width: 1,
      }
    }
    let m = self.metrics.get()
    {
      ..@engine.LayoutStyle::default(),
      direction: Column,
      gap: m.space(Sm),
      flex_shrink: 0.0,
      border_width: 1.0,
      pad_l: m.space(Md),
      pad_r: m.space(Sm),
      pad_t: m.space(Sm),
      pad_b: m.space(Sm),
    }
  })
  card.bind_paint(() => {
    let paint = self.overlay_paint(72, 12.0, 4.0)
    Some({ ..paint, opacity: if leaving.get() { 0.0 } else { 1.0 }, })
  })
  if motion is Some(ext) {
    self.transition(card, ext, [
      @engine.SpringSpec::new(
        TranslateY,
        @engine.SpringConfig::snappy(),
        initial=Scalar((from * 24.0).to_double()),
      ),
      @engine.SpringSpec::new(
        Opacity,
        @engine.SpringConfig::snappy(),
        initial=Scalar(0.0),
      ),
    ])
    |> ignore
    ext.bind_transform(card, () => {
      ..@engine.TransformStyle::default(),
      translate_y_pt: if leaving.get() {
        from * 24.0
      } else {
        0.0
      },
    })
  }
  self.driver.on_keys(card, () => {
    [(@engine.chord_key(0U, @engine.vk_escape), exit)]
  })
  |> ignore

  let head = self.add_box(sc, card, part_key(key, 0x48454144UL))
  head.bind_layout(() => {
    ..@engine.LayoutStyle::default(),
    direction: Row,
    gap: self.metrics.get().space(Sm),
    flex_shrink: 0.0,
  })
  let bar = self.add_box(sc, head, part_key(key, 0x42415220UL))
  bar.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pt(3.0)),
    flex_shrink: 0.0,
    margin_t: self.metrics.get().space(Xs),
    margin_b: self.metrics.get().space(Xs),
  })
  bar.bind_paint(() => {
    let p = self.palette.get()
    let tone = spec().tone
    Some({
      ..@engine.PaintStyle::default(),
      bg: if tone is Neutral {
        p.border
      } else {
        p.tone(tone)
      },
      radius: @nb.Corners::all(1.5),
    })
  })
  let body = self.add_box(sc, head, part_key(key, 0x424F4459UL))
  body.bind_layout(() => {
    let m = self.metrics.get()
    {
      ..@engine.LayoutStyle::default(),
      direction: Column,
      gap: 2.0,
      flex_grow: 1.0,
      flex_shrink: 1.0,
      pad_t: m.space(Xs),
      pad_b: m.space(Xs),
    }
  })
  self.driver.set_ax_role(body, Some(Status)) |> ignore
  self.bind_ax_label(sc, body, () => {
    let spec = spec()
    if spec.detail.is_empty() {
      spec.text
    } else {
      "\{spec.text}. \{spec.detail}"
    }
  })
  let text = self.add_text(
    sc,
    body,
    part_key(key, 0x54455854UL),
    () => spec().text,
    size=m => m.font_size_pt,
    color=p => p.text_primary,
    wrap=true,
  )
  self.driver.set_ax_hidden(text, true) |> ignore
  @signal.show_in(sc, body, () => !spec().detail.is_empty(), child => {
    let detail = self.new_text(
      child,
      part_key(key, 0x44455441UL),
      () => spec().detail,
      size=m => m.label_size_pt,
      color=p => p.text_muted,
      wrap=true,
    )
    self.driver.set_ax_hidden(detail, true) |> ignore
    detail
  })
  let small = (m : Metrics) => Float::from_double(m.row_h_pt)
  @signal.show_in(sc, head, () => spec().action is Some(_), child => {
    let host = self.new_box(child, part_key(key, 0x41435448UL), layout={
      ..@engine.LayoutStyle::default(),
      direction: Row,
      flex_shrink: 0.0,
    })
    // What a held press is on: the toast may be updated before the release.
    let mut held : (String, () -> Unit)? = None
    let button = self.button(
      child,
      host,
      part_key(key, 0x4143544EUL),
      () => spec().action.map(action => action.0).unwrap_or(""),
      () => {
        guard !leaving.peek() else { return }
        let pressed = held
        held = None
        guard spec().action is Some((name, now)) else { return }
        let run = match pressed {
          Some((was, run)) => if was == name { run } else { return }
          None => now
        }
        // The handler may update this very toast, which is then not over.
        let round = entry().round
        run()
        if entry().round == round {
          exit()
        }
      },
      variant=Soft,
      layout=l => {
        let m = self.metrics.get()
        { ..l.with_h(Pt(small(m))), pad_l: m.space(Sm), pad_r: m.space(Sm), }
      },
    )
    self.driver.on_drag(button, event => {
      match event.phase {
        Down => held = spec().action
        Move => ()
        Up => {
          // The click follows only for a release on the button.
          let r = event.rect
          if event.x < r.x ||
            event.x >= r.x + r.w ||
            event.y < r.y ||
            event.y >= r.y + r.h {
            held = None
          }
        }
        Cancel => held = None
      }
    })
    |> ignore
    host
  })
  @signal.show_in(sc, head, () => spec().closable, child => {
    let host = self.new_box(child, part_key(key, 0x434C5348UL), layout={
      ..@engine.LayoutStyle::default(),
      direction: Row,
      flex_shrink: 0.0,
    })
    self.glyph_button(
      child,
      host,
      part_key(key, 0x434C4F53UL),
      () => "×",
      () => {
        let name = spec().text
        self.word(Dismiss(name), "Dismiss \{name}")
      },
      exit,
      size=small,
    )
    |> ignore
    host
  })
  @signal.show_in(sc, card, () => spec().progress is Some(_), child => {
    let host = self.new_box(child, part_key(key, 0x50524748UL), layout={
      ..@engine.LayoutStyle::default(),
      direction: Column,
      flex_shrink: 0.0,
    })
    let bar = self.progress(child, host, part_key(key, 0x50524F47UL), "", () => {
      spec().progress.unwrap_or(0.0)
    })
    // The card has no width of its own for the bar to take a percentage of; it stretches instead.
    bar.write_layout({
      ..@engine.LayoutStyle::default().with_h(Pt(4.0)),
      direction: Row,
      flex_shrink: 0.0,
      overflow: Clip,
    })
    |> ignore
    // The bar takes its name once, and an update can change the text.
    self.bind_ax_label(child, bar, () => spec().text)
    host
  })
  let timer = self.driver.timer(sc, exit)
  let time = sc.memo(() => (entry().round, spec().duration_ms))
  sc.effect(() => {
    let (_, ms) = time.get()
    if ms > 0 {
      timer.start(ms)
    } else {
      timer.stop()
    }
  })
  sc.effect(() => timer.set_paused(paused.get()))
  card
}
