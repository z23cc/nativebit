///|
/// How far the pointer goes before it is a swipe, or a movement up or down that is none.
let swipe_slop : Float = 6.0

///|
/// The part of the row's width past which letting go runs the outermost action.
let swipe_full : Float = 0.6

///|
/// The least width of an action.
let swipe_action_min : Float = 64.0

///|
/// The edge of a row its actions come from: `Leading` is the left one.
#derive(Eq, Debug)
pub(all) enum SwipeSide {
  Leading
  Trailing
}

///|
/// One action of a `Ui::swipe_row`. `run` gets the row's `id()` as the user saw it.
pub struct SwipeAction {
  label : String
  run : (UInt64) -> Unit
  tone : Tone
  enabled : () -> Bool
}

///|
pub fn SwipeAction::new(
  label : String,
  run : (UInt64) -> Unit,
  tone~ : Tone = Neutral,
  enabled~ : () -> Bool = always,
) -> SwipeAction {
  { label, run, tone, enabled, }
}

///|
/// A row that is dragged sideways to show the actions beside it. The first action of a side is at
/// the edge of the row. With `full_swipe`, dragging most of the way across and letting go runs it:
/// leave that off for an action that cannot be undone.
///
/// The caller owns `open`: the record whose row stands open, and on which side. One Signal for
/// all rows of a list keeps a single one open. The row closes, by writing `None`, before it runs an
/// action, on a press outside it or on its content, and on Escape; `Ui::close_swipe_on_scroll`
/// closes it when its list scrolls. `id()` names the record the row shows and may change under it:
/// a swipe is for the record that was on screen when it began, and ends without one that has gone.
///
/// `content` fills the row; `on_press` makes it a button. A drag presses neither it nor a control in
/// the content. A text field, slider or other drag there keeps a press on it to itself.
///
/// Every action is also in the menu of the "…" button at the end of the row, for the keyboard and
/// AX, so it needs a layered root. Buttons that a closed row covers are neither Tab stops nor in
/// AX. AX reads the row as a group named `label()`.
///
/// Pass the installed extension as `motion`. Without it, and under reduced motion, the row opens
/// and closes at once. Returns the row.
pub fn Ui::swipe_row(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  id : () -> UInt64,
  label : () -> String,
  open : @signal.Signal[(UInt64, SwipeSide)?],
  content : (@signal.Scope, @signal.NodeHandle) -> Unit,
  leading~ : Array[SwipeAction] = [],
  trailing~ : Array[SwipeAction] = [],
  on_press? : (UInt64) -> Unit,
  full_swipe~ : Bool = false,
  enabled~ : () -> Bool = always,
  menu_label? : String,
  motion? : @signal.WorkbenchExt,
) -> @signal.NodeHandle {
  let graph = sc.graph()
  let leading = leading.copy()
  let trailing = trailing.copy()
  // Nothing in it reaches past its right edge: a clipped box that does is a scroller, and would
  // take the wheel from the list.
  let root = self.add_box(sc, parent, key, layout={
    ..@engine.LayoutStyle::default().with_w(Pct(100.0)),
    direction: Row,
    flex_shrink: 0.0,
    overflow: Clip,
  })
  self.driver.set_ax_role(root, Some(Group)) |> ignore
  self.bind_ax_label(sc, root, label)
  self.driver.bind_record_key(root, () => Some(id())) |> ignore
  let width = {
    let rect = self.driver.watch_layout(root)
    () => rect().w
  }
  // Which side is open for the record shown now.
  let side = sc.memo(() => {
    match open.get() {
      Some((of_, side)) if of_ == id() && enabled() => Some(side)
      _ => None
    }
  })
  // How far the content stands to the right of its place.
  let shift : @signal.Signal[Float] = sc.signal(0.0)
  let dragging = sc.signal(false)
  let widths : (@signal.Signal[Float], @signal.Signal[Float]) = (
    sc.signal(0.0),
    sc.signal(0.0),
  )
  let close = () => if side.peek() is Some(_) { open.set(None) }
  let run = (action : SwipeAction, record : UInt64) => {
    close()
    if (action.enabled)() && enabled() {
      (action.run)(record)
    }
  }
  let more_key = part_key(key, 0x4D4F5245UL)
  let mount = (s : @signal.Scope, slot : @signal.NodeHandle, at : SwipeSide) => {
    let (actions, out) = match at {
      Leading => (leading, widths.0)
      Trailing => (trailing, widths.1)
    }
    if actions.is_empty() {
      return
    }
    self.swipe_panel(
      s,
      slot,
      part_key(key, if at is Leading { 0x4C454144UL } else { 0x54524149UL }),
      at,
      actions,
      () => {
        match at {
          Leading => shift.get().max(0.0)
          Trailing => (-shift.get()).max(0.0)
        }
      },
      () => side.get() == Some(at) || shift.get() != 0.0 || dragging.get(),
      () => side.get() == Some(at),
      enabled,
      id,
      run,
      out,
      more_key,
    )
  }
  mount(sc, root, Leading)
  // As wide as what the actions leave, while what is in it keeps the width of the row.
  let place = self.add_box(sc, root, part_key(key, 0x504C4143UL))
  place.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_min_w(Pt(0.0)),
    direction: Row,
    flex_grow: 1.0,
    flex_shrink: 1.0,
    margin_l: shift.get().min(0.0),
  })
  let face = self.add_box(sc, place, part_key(key, 0x46414345UL))
  face.bind_layout(() => {
    let w = width()
    let base = {
      ..@engine.LayoutStyle::default(),
      direction: Row,
      align_items: Center,
      flex_shrink: 0.0,
    }
    if w > 0.0 {
      base.with_w(Pt(w))
    } else {
      { ..base, flex_grow: 1.0, }
    }
  })
  let surface = self.add_box(sc, face, part_key(key, 0x53555246UL), layout={
    ..@engine.LayoutStyle::default().with_min_w(Pt(0.0)),
    direction: Row,
    align_items: Center,
    flex_grow: 1.0,
    flex_shrink: 1.0,
    align_self: Stretch,
  })
  content(sc, surface)
  if on_press is Some(press) {
    self.driver.bind_record_key(surface, () => Some(id())) |> ignore
    surface.bind_control_flags(() => control_flags(enabled(), 0U))
    surface.bind_style_deltas(() => {
      let p = self.palette.get()
      [
        {
          mask: @engine.StateMask::hover(),
          patch: @engine.patch().bg(p.bg_hover),
        },
        {
          mask: @engine.StateMask::active(),
          patch: @engine.patch().bg(p.bg_active),
        },
        {
          mask: @engine.StateMask::focus_visible(),
          patch: @engine.patch().outline(2.0, p.focus_ring, offset_pt=-2.0),
        },
      ]
    })
    let go = () => {
      let record = match self.driver.input_record() {
        Some(k) => k
        None => id()
      }
      press(record)
    }
    self.driver.on_action(surface, go, keys=() => [(return_chord(), go)])
    |> ignore
    self.driver.set_ax_role(surface, Some(Button)) |> ignore
    self.bind_ax_label(sc, surface, label)
  }
  if !leading.is_empty() || !trailing.is_empty() {
    self.swipe_menu(
      sc,
      face,
      more_key,
      () => menu_label.unwrap_or_else(() => self.word(Actions, "Actions")),
      [..leading, ..trailing],
      enabled,
      id,
      run,
    )
  }
  mount(sc, root, Trailing)
  let actions_of = (at : SwipeSide) => {
    if at is Leading {
      leading
    } else {
      trailing
    }
  }
  // Until a frame has measured the actions of a side they are at least this wide.
  let limit = (at : SwipeSide) => {
    (if at is Leading { widths.0 } else { widths.1 })
    .get()
    .max(swipe_action_min * Float::from_int(actions_of(at).length()))
  }
  let mut to : Float = 0.0
  let glide : Ref[() -> Unit] = Ref(() => ())
  let timer = self.driver.timer(sc, () => (glide.val)())
  glide.val = () => {
    let next = to + (shift.peek() - to) * 0.62
    let moves = motion is Some(ext) && !ext.reduced_motion()
    if !moves || (next - to).abs() < 0.5 {
      shift.set(to)
    } else {
      shift.set(next)
      timer.start(16)
    }
  }
  sc.on_cleanup(() => glide.val = () => ())
  sc.effect(() => {
    let goal : Float = match side.get() {
      Some(Leading) => limit(Leading)
      Some(Trailing) => -limit(Trailing)
      None => 0.0
    }
    let held = dragging.get()
    graph.untrack(() => {
      to = goal
      if held || shift.peek() == to {
        timer.stop()
      } else {
        (glide.val)()
      }
    })
  })
  self.driver.on_press_outside(root, () => {
    close()
    false
  })
  |> ignore
  self.driver.on_keys(root, () => {
    if side.get() is Some(_) {
      [(@engine.chord_key(0U, @engine.vk_escape), close)]
    } else {
      []
    }
  })
  |> ignore
  // Escape reaches the row through the focus. A swipe that opened it while nothing had the focus
  // gives it to a button in view: the leading actions push the "…" out of it, so that is only for
  // when none of them is enabled.
  let mut swiped = false
  sc.effect(() => {
    let at = side.get()
    guard swiped else { return }
    swiped = false
    let target = match at {
      Some(Leading) => {
        let index = leading.search_by(a => graph.untrack(a.enabled))
        match index {
          Some(i) => {
            let panel = part_key(key, 0x4C454144UL)
            Some(part_key_at(panel, 0x414354UL, i.to_uint64()))
          }
          None => Some(more_key)
        }
      }
      Some(Trailing) => Some(more_key)
      None => None
    }
    if target is Some(k) {
      self.driver.focus_id(self.scene().find_unique_by_key(k)) |> ignore
    }
  })
  // Whether the drag has turned out to go sideways, and where it began.
  let mut across : Bool? = None
  let mut from : Float = 0.0
  self.driver.on_drag(face, touch_x=true, event => {
    let dx = event.x - event.start_x
    let dy = event.y - event.start_y
    // The user meant the record of the frame that was pressed, not one that took its row since.
    let same = event.record == Some(graph.untrack(id))
    match event.phase {
      Down => {
        across = None
        from = shift.peek()
        // A press on an open row closes it and is nothing else.
        if side.peek() is Some(_) {
          self.driver.claim_drag() |> ignore
        }
      }
      Move => {
        guard enabled() else { return }
        if across is None && (dx.abs() > swipe_slop || dy.abs() > swipe_slop) {
          // A drag up or down is no press either.
          self.driver.claim_drag() |> ignore
          across = Some(same && dx.abs() > dy.abs())
          if across == Some(true) {
            dragging.set(true)
          }
        }
        guard across == Some(true) else { return }
        let most = (at : SwipeSide) => {
          if actions_of(at).is_empty() {
            (0.0 : Float)
          } else if full_swipe {
            width()
          } else {
            limit(at)
          }
        }
        shift.set(
          graph.untrack(() => {
            (from + dx).clamp(min=-most(Trailing), max=most(Leading))
          }),
        )
      }
      Up => {
        guard across == Some(true) else {
          close()
          return
        }
        across = None
        dragging.set(false)
        guard enabled() && same && event.record is Some(record) else { return }
        let at = if shift.peek() > 0.0 { Leading } else { Trailing }
        let gone = shift.peek().abs()
        let wide = graph.untrack(() => limit(at))
        if full_swipe &&
          gone > wide &&
          gone > graph.untrack(width) * swipe_full &&
          actions_of(at).get(0) is Some(action) &&
          (action.enabled)() {
          run(action, record)
        } else if gone > 0.0 && gone >= wide / 2.0 {
          swiped = !self.scene().focused_id().is_present()
          open.set(Some((record, at)))
        } else {
          close()
        }
      }
      Cancel => {
        across = None
        dragging.set_if_changed(false) |> ignore
      }
    }
  })
  |> ignore
  root
}

///|
/// Closes the open `Ui::swipe_row` when `list`, the node its rows scroll in, moves.
pub fn Ui::close_swipe_on_scroll(
  self : Ui,
  sc : @signal.Scope,
  list : @signal.NodeHandle,
  open : @signal.Signal[(UInt64, SwipeSide)?],
) -> Unit {
  let scroll = self.driver.watch_scroll(list)
  let mut last = sc.graph().untrack(() => scroll.offset())
  sc.effect(() => {
    let now = scroll.offset()
    if now != last {
      last = now
      open.set_if_changed(None) |> ignore
    }
  })
}

///|
/// The actions of one side, as wide as the content leaves open. They keep their own width at the
/// edge of the content, and past them shows the outermost one's colour.
fn Ui::swipe_panel(
  self : Ui,
  sc : @signal.Scope,
  root : @signal.NodeHandle,
  key : UInt64,
  at : SwipeSide,
  actions : Array[SwipeAction],
  gap : () -> Float,
  shown : () -> Bool,
  usable : () -> Bool,
  enabled : () -> Bool,
  id : () -> UInt64,
  run : (SwipeAction, UInt64) -> Unit,
  width : @signal.Signal[Float],
  refuge : UInt64,
) -> Unit {
  let look = (action : SwipeAction) => {
    self.palette
    .get()
    .control_style(Solid, disabled=!(action.enabled)(), tone=action.tone)
  }
  let slot = self.add_box(sc, root, key)
  slot.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pt(gap())),
    direction: Row,
    flex_shrink: 0.0,
  })
  slot.bind_paint(() => {
    let style = look(actions[0]).paint(0.0)
    Some(if gap() > 0.0 { style } else { @engine.PaintStyle::default() })
  })
  let focused = self.driver.watch_focus(slot)
  sc.effect(() => {
    let covered = !usable()
    // Focus must not be lost with the button it is on.
    if covered && sc.graph().untrack(focused) {
      self.driver.focus_id(self.scene().find_unique_by_key(refuge)) |> ignore
    }
    self.driver.set_hidden(slot, covered) |> ignore
  })
  let shown = sc.memo(shown)
  @signal.show_in(sc, slot, () => shown.get(), sc => {
    let row = self.new_box(sc, part_key(key, 0x524F57UL))
    row.bind_layout(() => {
      ..@engine.LayoutStyle::default(),
      direction: Row,
      flex_shrink: 0.0,
      margin_l: if at is Leading {
        gap() - width.get()
      } else {
        0.0
      },
    })
    let rect = self.driver.watch_layout(row)
    sc.effect(() => {
      let w = rect().w
      if w > 0.0 {
        width.set_if_changed(w) |> ignore
      }
    })
    let order = if at is Leading { actions } else { actions.rev() }
    for action in order {
      let index = actions.search_by(a => physical_equal(a, action)).unwrap()
      let on = () => enabled() && (action.enabled)()
      let node = self.add_box(
        sc,
        row,
        part_key_at(key, 0x414354UL, index.to_uint64()),
      )
      node.bind_layout(() => {
        let m = self.metrics.get()
        {
          ..@engine.LayoutStyle::default().with_min_w(Pt(swipe_action_min)),
          direction: Row,
          align_items: Center,
          justify_content: Center,
          flex_shrink: 0.0,
          pad_l: m.space(Md),
          pad_r: m.space(Md),
        }
      })
      node.bind_paint(() => Some(look(action).paint(0.0)))
      // The clip of the row cuts an outline that is not inside.
      node.bind_style_deltas(() => {
        let style = look(action)
        let ring : @engine.StateDelta = {
          mask: @engine.StateMask::focus_visible(),
          patch: @engine.patch().outline(2.0, style.foreground, offset_pt=-4.0),
        }
        [..style.deltas(0.0), ring]
      })
      node.bind_control_flags(() => control_flags(on(), 0U))
      self.driver.bind_record_key(node, () => Some(id())) |> ignore
      let press = () => {
        let record = match self.driver.input_record() {
          Some(k) => k
          None => id()
        }
        run(action, record)
      }
      self.driver.on_action(node, press, keys=() => [(return_chord(), press)])
      |> ignore
      self.driver.set_ax_role(node, Some(Button)) |> ignore
      self.driver.set_ax_label(node, action.label) |> ignore
      let face = self.add_text(
        sc,
        node,
        part_key_at(key, 0x54455854UL, index.to_uint64()),
        () => action.label,
        size=m => m.font_size_pt,
        color=_ => look(action).foreground,
        // It is measured while the row is still shut and leaves it no room.
        layout={ ..@engine.LayoutStyle::default(), flex_shrink: 0.0, },
      )
      self.driver.set_ax_hidden(face, true) |> ignore
    }
    row
  })
}

///|
/// The "…" button with all actions, for those who do not swipe.
fn Ui::swipe_menu(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : () -> String,
  actions : Array[SwipeAction],
  enabled : () -> Bool,
  id : () -> UInt64,
  run : (SwipeAction, UInt64) -> Unit,
) -> Unit {
  let model = sc.signal(MenuModel::closed())
  // It names the layer too, so it is one of its own for each row in the window.
  let menu_id = part_key(key, 0x4D454E55UL)
  let mut record = 0UL
  let items = (_ : UInt64) => {
    actions.mapi((i, action) => {
      menu_action(
        i.to_uint64() + 1UL,
        action.label,
        i.reinterpret_as_uint(),
        disabled=!(action.enabled)(),
      )
    })
  }
  let open = sc.memo(() => model.get().is_open())
  let set_open = (want : Bool) => {
    guard want != open.peek() && (enabled() || !want) else { return }
    if want {
      record = id()
      // Pressed for a record that has gone since.
      guard self.driver.input_record().unwrap_or(record) == record else {
        return
      }
      model.set(menu_update(model.peek(), Open(menu_id), items).0)
    } else {
      model.set(MenuModel::closed())
    }
  }
  let node = self.glyph_button(
    sc,
    parent,
    key,
    () => "…",
    label,
    () => set_open(!open.peek()),
    enabled~,
    lit=() => open.get(),
    keys=() => [(@engine.chord_key(0U, @engine.vk_down), () => set_open(true))],
  )
  sc.effect(() => {
    self.driver.set_ax_role(node, Some(Disclosure(open.get()))) |> ignore
  })
  self.driver.bind_record_key(node, () => Some(id())) |> ignore
  self.driver.on_ax_expand(node, set_open) |> ignore
  // The menu speaks for the record it was opened on.
  sc.effect(() => {
    let now = id()
    let on = enabled()
    if open.get() && (now != record || !on) {
      model.set(MenuModel::closed())
    }
  })
  self.menu(
    sc,
    model,
    items,
    command => {
      if actions.get(command.reinterpret_as_int()) is Some(action) {
        run(action, record)
      }
    },
    anchor_key=key,
    placement=BottomEnd,
  )
}
