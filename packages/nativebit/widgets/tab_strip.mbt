///|
/// The widest a tab of a strip gets; a longer label is cut.
let strip_tab_max_pt : Float = 220.0

///|
/// One tab of a `Ui::tab_strip`: a document, a view. `key` is unique in the strip. `dirty` marks
/// unsaved work.
#derive(Eq, Debug)
pub struct StripTab {
  key : UInt64
  label : String
  dirty : Bool
  closable : Bool
  disabled : Bool
}

///|
pub fn StripTab::new(
  key : UInt64,
  label : String,
  dirty~ : Bool = false,
  closable~ : Bool = true,
  disabled~ : Bool = false,
) -> StripTab {
  { key, label, dirty, closable, disabled, }
}

///|
priv struct StripCell {
  node : @signal.NodeHandle
  rect : () -> @engine.LayoutRect
  /// Its width when it does not have to give way for the strip.
  full : () -> Float
}

///|
/// The close button of a tab and the room after it.
let strip_mark_pt : Float = 18.0

///|
let strip_mark_gap_pt : Float = 6.0

///|
/// The index `key` goes to when it is dragged with the pointer at `x`: the place of the tab under
/// the pointer once it is past that tab's middle, and its own place until then. `spans` are the
/// left edge and width of each tab in order.
pub fn tab_drop_index(
  spans : Array[(Float, Float)],
  from : Int32,
  x : Float,
) -> Int32 {
  let mut to = from
  for i, span in spans {
    let middle = span.0 + span.1 * 0.5
    if i < from && x < middle {
      return i
    }
    if i > from && x > middle {
      to = i
    }
  }
  to
}

///|
/// A row of document tabs that scrolls when it is wider than its parent, with a menu of the tabs
/// that are then out of view. The caller owns the tabs, their order and the selected key, and shows
/// what belongs to it: for a fixed set of pages with their panel use `Ui::tabs`.
///
/// `on_close` gets the key of a tab to close; without it, or on a tab that is not `closable`, there
/// is no close button. The caller may ask first, and picks what is selected next. `on_move` gets a
/// key and the index it goes to, as a drag passes each neighbour; a cancelled drag asks for its old
/// place back, unless the app has changed the other tabs since. Without it tabs stay put. A disabled
/// tab is neither selected nor closed.
///
/// The strip is one Tab stop, on the selected tab. Left, Right, Home and End select, past disabled
/// tabs; Delete and Backspace close; Alt+Shift+Left and Alt+Shift+Right move the tab. The selected
/// tab scrolls into view when it changes. AX reads a tab list named `label`; the name of a tab says
/// when it is unsaved. The menu needs a layered root.
pub fn Ui::tab_strip(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  tabs : () -> Array[StripTab],
  selected : () -> UInt64,
  on_select : (UInt64) -> Unit,
  on_close? : (UInt64) -> Unit,
  on_move? : (UInt64, Int32) -> Unit,
  enabled~ : () -> Bool = always,
  more_label? : String,
  groups? : TabGroups,
) -> @signal.NodeHandle {
  let scene = self.scene()
  let raw = sc.memo(tabs)
  let list = match groups {
    None => raw
    Some(g) =>
      sc.memo(() => g.project(raw.get(), self.driver.direction(sc) is Rtl))
  }
  let header = (k : UInt64) => {
    groups is Some(_) && !raw.get().any(t => t.key == k)
  }
  let cursor : @signal.Signal[UInt64?] = sc.signal(None)
  let choose = (k : UInt64, activate : Bool) => {
    if groups is Some(g) && header(k) {
      cursor.set(Some(k))
      if activate {
        (g.toggle)(k)
      }
    } else {
      cursor.set(None)
      on_select(k)
    }
  }
  let name = (tab : StripTab) => {
    let label = self.strip_tab_name(tab)
    if groups is Some(g) && !header(tab.key) && (g.owner)(tab.key) is Some(id) {
      (g.header)(id).0 + " · " + label
    } else {
      label
    }
  }
  let movable = on_move is Some(_) || groups is Some(_)
  let cell_keys = part_key(key, 0x54534345UL)
  let index_of = (tab_key : UInt64) => {
    list.peek().search_by(tab => tab.key == tab_key)
  }
  // The tab in the Tab order: the selected one, or the first that can be.
  let stop = sc.memo(() => {
    let all = list.get()
    let on = selected()
    if cursor.get() is Some(h) && all.any(t => t.key == h) {
      return h
    }
    if groups is Some(g) &&
      raw.get().any(t => t.key == on) &&
      (g.owner)(on) is Some(id) &&
      (g.header)(id).1 {
      return id
    }
    if all.iter().any(tab => tab.key == on && !tab.disabled) {
      on
    } else {
      match all.search_by(tab => !tab.disabled) {
        Some(i) => all[i].key
        None => 0UL
      }
    }
  })
  let root = self.add_box(sc, parent, key, layout={
    ..@engine.LayoutStyle::default().with_max_w(Pct(100.0)),
    direction: Row,
    align_items: Center,
    flex_shrink: 1.0,
    overflow: Clip,
  })
  let cells : Map[UInt64, StripCell] = Map([])
  let mounted = sc.signal(0)
  let view = self.add_box(sc, root, part_key(key, 0x54535657UL))
  let room = self.fold_room(sc, root, view)
  // The tabs' widths when none has to give way for the strip, and so the same at every width of
  // it: neither the menu button nor a tab cut to fit can change whether they are needed.
  let full = sc.memo(() => {
    mounted.get() |> ignore
    list
    .get()
    .map(tab => cells.get(tab.key).map(c => (c.full)()).unwrap_or(0.0))
  })
  let total = (cap : Float) => {
    let gaps = tab_gap_pt * Float::from_int((full.get().length() - 1).max(0))
    full.get().fold(init=gaps, (sum, w) => sum + w.min(cap))
  }
  let overflows = sc.memo(() => {
    room() is Some(w) && w > 0.0 && total(w) > w + 0.5
  })
  let slot = self.fold_slot(sc, part_key(key, 0x54534D53UL), () => {
    overflows.get()
  })
  root.append(slot.node) |> ignore
  let beside = () => if overflows.get() { (slot.width)() } else { 0.0 }
  view.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(
      Pt((total(fold_lane_pt) - beside()).max(0.0)),
    ),
    direction: Row,
    flex_grow: 1.0,
    flex_shrink: 1.0,
    overflow: Clip,
  })
  // A tab as wide as the strip would leave its close button out of reach.
  let cap = sc.memo(() => {
    match room() {
      Some(w) => (w - beside()).max(0.0)
      None => fold_lane_pt
    }
  })
  let row = self.add_box(sc, view, part_key(key, 0x54535257UL))
  row.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_h(Pt(self.metrics.get().control_h())),
    direction: Row,
    flex_shrink: 0.0,
    gap: tab_gap_pt,
  })
  self.driver.set_ax_role(row, Some(TabList)) |> ignore
  self.driver.set_ax_label(row, label) |> ignore
  let step = (to : Int32, by : Int32) => {
    let all = list.peek()
    let mut i = to
    while i >= 0 && i < all.length() {
      if !all[i].disabled {
        choose(all[i].key, false)
        return
      }
      i = i + by
    }
  }
  let close = (tab_key : UInt64) => {
    if on_close is Some(f) &&
      index_of(tab_key) is Some(i) &&
      list.peek()[i].closable &&
      !list.peek()[i].disabled {
      f(tab_key)
    }
  }
  let move_to = (tab_key : UInt64, to : Int32) => {
    if groups is Some(g) && index_of(tab_key) is Some(i) {
      g.move_to(raw.peek(), list.peek(), i, to)
      return
    }
    if on_move is Some(f) &&
      index_of(tab_key) is Some(from) &&
      to != from &&
      to >= 0 &&
      to < list.peek().length() {
      f(tab_key, to)
    }
  }
  @signal.for_each_in(
    sc,
    row,
    () => list.get().map(tab => part_key(cell_keys, tab.key)),
    (s, k) => {
      let tab_key = match
        list.peek().search_by(tab => part_key(cell_keys, tab.key) == k) {
        Some(i) => list.peek()[i].key
        None => 0UL
      }
      let empty = StripTab::new(tab_key, "")
      let tab = s.memo(() => {
        let all = list.get()
        match all.search_by(tab => tab.key == tab_key) {
          Some(i) => all[i]
          None => empty
        }
      })
      let cell = self.new_box(s, k)
      let tab_node = part_key(k, 0x54414220UL)
      if groups is Some(g) {
        let line = self.add_box(s, cell, part_key(tab_node, 0x475250UL))
        let is_member = () => !header(tab_key) && (g.owner)(tab_key) is Some(_)
        // Each member bridges the gap to its header or the preceding member.
        line.bind_layout(() => {
          let style = {
            ..@engine.LayoutStyle::default().with_h(Pt(2.0)),
            margin_b: -2.0,
            flex_shrink: 0.0,
          }
          style.with_inline(
            self.driver.direction(s),
            margin_start=if is_member() { -tab_gap_pt } else { 0.0 },
          )
        })
        line.bind_paint(() => {
          if header(tab_key) || is_member() {
            Some({
              ..@engine.PaintStyle::default(),
              bg: self.palette.get().text_disabled,
            })
          } else {
            None
          }
        })
        self.driver.set_ax_hidden(line, true) |> ignore
      }
      let full = self.strip_tab(
        s,
        cell,
        tab_node,
        () => cap.get(),
        () => tab.get(),
        () => {
          let all = list.get()
          all
          .search_by(t => t.key == tab_key)
          .bind(i => @signal.AxPosition::new(i + 1, all.length()))
        },
        () => selected() == tab_key,
        () => stop.get() == tab_key,
        enabled,
        () => choose(tab_key, true),
        if on_close is Some(_) {
          Some(() => close(tab_key))
        } else {
          None
        },
        ax_name=() => name(tab.get()),
        keys=() => {
          let at = index_of(tab_key).unwrap_or(0)
          let plain = (code : UInt32) => @engine.chord_key(0U, code)
          let moving = (code : UInt32) => {
            @engine.chord_key(@engine.mod_alt | @engine.mod_shift, code)
          }
          let out : Array[(UInt32, () -> Unit)] = [
            (plain(self.inline_arrow(sc, false, false)), () => step(at - 1, -1)),
            (plain(self.inline_arrow(sc, true, false)), () => step(at + 1, 1)),
            (plain(@engine.vk_home), () => step(0, 1)),
            (plain(@engine.vk_end), () => step(list.peek().length() - 1, -1)),
          ]
          if on_close is Some(_) {
            out.push((plain(@engine.vk_backspace), () => close(tab_key)))
            out.push((plain(@engine.vk_forward_delete), () => close(tab_key)))
          }
          if movable {
            out.push(
              (
                moving(self.inline_arrow(sc, false, false)),
                () => move_to(tab_key, at - 1),
              ),
            )
            out.push(
              (
                moving(self.inline_arrow(sc, true, false)),
                () => move_to(tab_key, at + 1),
              ),
            )
          }
          out
        },
      )
      cells[tab_key] = {
        node: cell,
        rect: self.driver.watch_layout(cell),
        full,
      }
      mounted.update(n => n + 1)
      s.on_cleanup(() => {
        cells.remove(tab_key)
        if !sc.is_disposed() {
          mounted.update(n => n + 1)
        }
      })
      if movable {
        let mut pending = -1
        let mut origin = -1
        let mut asked = false
        let mut before : Array[UInt64] = []
        let order = () => list.peek().map(tab => tab.key)
        let on_close_button = (event : @signal.DragEvent) => {
          let mark = scene.find_unique_by_key(part_key(tab_node, 0x434C4F53UL))
          on_close is Some(_) &&
          tab.peek().closable &&
          scene.abs_rect(mark) is Some(r) &&
          event.x >= r.x &&
          event.x < r.x + r.w &&
          event.y >= r.y &&
          event.y < r.y + r.h
        }
        self.driver.on_drag(cell, event => {
          match event.phase {
            Down => {
              before = order()
              pending = -1
              asked = false
              origin = if enabled() &&
                !tab.peek().disabled &&
                !on_close_button(event) {
                index_of(tab_key).unwrap_or(-1)
              } else {
                -1
              }
            }
            Move =>
              // A press that shakes a little is still a click.
              if origin >= 0 && (event.x - event.start_x).abs() > 4.0 {
                self.driver.claim_drag() |> ignore
                let spans = list
                  .peek()
                  .map(tab => {
                    match cells.get(tab.key) {
                      Some({ node, .. }) =>
                        match scene.abs_rect(node.id()) {
                          Some(r) => (r.x, r.w)
                          None => (event.x, 0.0)
                        }
                      None => (event.x, 0.0)
                    }
                  })
                if index_of(tab_key) is Some(from) {
                  let to = if self.driver.direction(sc) is Rtl {
                    tab_drop_index(
                      spans.map(r => (-r.0 - r.1, r.1)),
                      from,
                      -event.x,
                    )
                  } else {
                    tab_drop_index(spans, from, event.x)
                  }
                  asked = asked || to != from
                  if groups is Some(g) {
                    pending = if header(tab_key) &&
                      !header(list.peek()[to].key) &&
                      (g.owner)(list.peek()[to].key) == Some(tab_key) {
                      -1
                    } else {
                      to
                    }
                  } else {
                    move_to(tab_key, to)
                  }
                }
              }
            Up => {
              if origin >= 0 && pending >= 0 && enabled() && before == order() {
                move_to(tab_key, pending)
              }
              origin = -1
            }
            Cancel => {
              // Only the moves of this drag are undone. Where the app refused them there are none,
              // and an order it changed otherwise since the press is its own.
              let others = (keys : Array[UInt64]) => {
                keys.filter(k => k != tab_key)
              }
              if groups is None &&
                origin >= 0 &&
                asked &&
                others(order()) == others(before) {
                move_to(tab_key, origin)
              }
              origin = -1
            }
          }
        })
        |> ignore
      }
      cell
    },
  )
  let port = self.driver.watch_layout(view)
  let reveal = (tab_key : UInt64) => {
    guard cells.get(tab_key) is Some({ rect, .. }) && port().w > 0.0 else {
      return
    }
    let r = rect()
    guard r.w > 0.0 else { return }
    let at = scene.scroll_offset_d(view.id()).unwrap_or((0.0, 0.0)).0
    let left = r.x.to_double()
    let right = left + r.w.to_double()
    let width = port().w.to_double()
    let want = if left < at || r.w > port().w {
      left
    } else if right > at + width {
      right - width
    } else {
      return
    }
    scene.apply_scroll_request(view.id(), want, 0.0) |> ignore
  }
  // Runs again when the tab is laid out, moves or the strip is resized, and leaves the scroll
  // position alone otherwise.
  sc.effect(() => {
    mounted.get() |> ignore
    reveal(if groups is Some(_) { stop.get() } else { selected() })
  })
  let within = self.driver.watch_focus(row)
  let mut last_stop = stop.peek()
  sc.effect(() => {
    let now = stop.get()
    let moved = now != last_stop
    last_stop = now
    // Focus was on the tab that was the stop, or on one that has just been closed.
    let had = sc.graph().untrack(within)
    if moved && had && cells.get(now) is Some({ node, .. }) {
      self.focus_soon(node)
    }
  })
  // Which tabs the open menu lists. What their rows say is read from the tabs as they are.
  let away : @signal.Signal[Array[UInt64]] = sc.signal([])
  self.menu_button_glyph(
    sc,
    slot,
    part_key(key, 0x54534D42UL),
    () => {
      more_label.unwrap_or_else(() => self.word(HiddenTabs, "Tabs out of view"))
    },
    part_key(key, 0x54534D4EUL),
    sc.signal(MenuModel::closed()),
    _ => {
      let out : Array[MenuItem] = []
      for i, tab_key in away.get() {
        if list.get().iter().find_first(tab => tab.key == tab_key) is Some(tab) {
          out.push(
            menu_action(
              tab.key,
              name(tab),
              i.reinterpret_as_uint(),
              disabled=tab.disabled,
            ),
          )
        }
      }
      out
    },
    i => {
      if away.peek().get(i.reinterpret_as_int()) is Some(tab_key) &&
        index_of(tab_key) is Some(at) &&
        !list.peek()[at].disabled {
        choose(tab_key, true)
        self.focus_soon(cells.get(tab_key).map(c => c.node).unwrap_or(row))
      }
    },
    enabled,
    () => overflows.get(),
    () => cells.get(stop.peek()).map(c => c.node).unwrap_or(row),
    before_open=() => {
      let at = scene.scroll_offset(view.id()).unwrap_or((0.0, 0.0)).0
      let width = port().w
      away.set(
        list
        .peek()
        .filter(tab => {
          if header(tab.key) {
            return true
          }
          match cells.get(tab.key) {
            Some({ rect, .. }) => {
              let r = rect()
              r.x < at - 0.5 || r.x + r.w > at + width + 0.5
            }
            None => true
          }
        })
        .map(tab => tab.key),
      )
    },
  )
  root
}

///|
fn Ui::strip_tab_name(self : Ui, tab : StripTab) -> String {
  if tab.dirty {
    self.word(Unsaved(tab.label), "\{tab.label}, unsaved")
  } else {
    tab.label
  }
}

///|
/// The label and the close button of one tab, in `cell`. The close button takes no focus: the keys
/// of the tab close it. The label gives way so that the tab is at most `cap` wide; the result is its
/// width without that.
fn Ui::strip_tab(
  self : Ui,
  sc : @signal.Scope,
  cell : @signal.NodeHandle,
  key : UInt64,
  cap : () -> Float,
  tab : () -> StripTab,
  position : () -> @signal.AxPosition?,
  selected : () -> Bool,
  is_stop : () -> Bool,
  enabled : () -> Bool,
  on_press : () -> Unit,
  on_close : (() -> Unit)?,
  ax_name~ : () -> String,
  keys~ : () -> Array[(UInt32, () -> Unit)],
) -> () -> Float {
  let on = () => enabled() && !tab().disabled
  let closes = () => on_close is Some(_) && tab().closable
  let mark_w = () => {
    if closes() || tab().dirty {
      strip_mark_pt + strip_mark_gap_pt
    } else {
      0.0
    }
  }
  let pads = () => {
    let m = self.metrics.get()
    (m.space(Md), m.space(if closes() { Xs } else { Md }))
  }
  let over = self.driver.watch_hover(cell)
  cell.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_h(Pt(self.metrics.get().control_h())),
    direction: Column,
    flex_shrink: 0.0,
  })
  cell.bind_paint(() => {
    let p = self.palette.get()
    Some({
      ..@engine.PaintStyle::default(),
      bg: if selected() {
        p.bg_elevated
      } else if over() && on() {
        p.bg_hover
      } else {
        @nb.Color::transparent()
      },
      radius: @nb.Corners::all(self.metrics.get().radius(Md)),
    })
  })
  let face = self.add_box(sc, cell, part_key(key, 0x46414345UL), layout={
    ..@engine.LayoutStyle::default(),
    direction: Row,
    align_items: Center,
    flex_grow: 1.0,
  })
  let node = self.add_box(sc, face, key)
  node.bind_layout(() => {
    let (pad_l, pad_r) = pads()
    {
      ..@engine.LayoutStyle::default()
      .with_h(Pt(self.metrics.get().control_h() - tab_indicator_pt))
      .with_max_w(Pt(strip_tab_max_pt.min(cap() - mark_w()).max(0.0))),
      direction: Row,
      align_items: Center,
      flex_shrink: 0.0,
      pad_l,
      pad_r,
      overflow: Clip,
    }
  })
  node.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      radius: @nb.Corners::all(self.metrics.get().radius(Md)),
    })
  })
  node.bind_style_deltas(() => {
    if on() {
      [
        {
          mask: @engine.StateMask::focus_visible(),
          patch: @engine.patch().outline(
            2.0,
            self.palette.get().focus_ring,
            offset_pt=-2.0,
          ),
        },
      ]
    } else {
      []
    }
  })
  node.bind_control_flags(() => control_flags(on(), 0U, focusable=is_stop()))
  let text = self.add_text(
    sc,
    node,
    part_key(key, 0x4C41424CUL),
    () => tab().label,
    size=m => m.font_size_pt,
    color=p => {
      if !on() {
        p.text_disabled
      } else if selected() {
        p.text_primary
      } else {
        p.text_muted
      }
    },
    layout={ ..@engine.LayoutStyle::default(), flex_shrink: 0.0, },
  )
  self.driver.set_ax_hidden(text, true) |> ignore
  self.driver.on_action(node, on_press, keys=() => {
    [(return_chord(), on_press), ..keys()]
  })
  |> ignore
  sc.effect(() => {
    self.driver.set_ax_role(
      node,
      position().map(pos => TabItem(selected(), pos)),
    )
    |> ignore
  })
  self.bind_ax_label(sc, node, ax_name)
  let mark_box = {
    ..@engine.LayoutStyle::default()
    .with_w(Pt(strip_mark_pt))
    .with_h(Pt(strip_mark_pt)),
    direction: Row,
    align_items: Center,
    justify_content: Center,
    flex_shrink: 0.0,
  }
  @signal.show_in(sc, face, () => closes() || tab().dirty, ms => {
    let mark = self.new_box(ms, part_key(key, 0x434C4F53UL), layout=mark_box)
    mark.bind_layout(() => {
      mark_box.with_inline(
        self.driver.direction(sc),
        margin_end=strip_mark_gap_pt,
      )
    })
    mark.bind_paint(() => {
      Some({ ..@engine.PaintStyle::default(), radius: @nb.Corners::all(4.0), })
    })
    let live = () => closes() && on()
    mark.bind_style_deltas(() => {
      if live() {
        self.palette.get().control_style(Ghost).deltas(0.0)
      } else {
        []
      }
    })
    mark.bind_control_flags(() => control_flags(live(), 0U, focusable=false))
    let glyph = self.add_text(
      ms,
      mark,
      part_key(key, 0x474C5950UL),
      () => if tab().dirty && !(over() && live()) { "●" } else { "×" },
      size=m => m.font_size_pt,
      color=p => if live() { p.text_muted } else { p.text_disabled },
    )
    self.driver.set_ax_hidden(glyph, true) |> ignore
    ms.effect(() => {
      self.driver.set_ax_hidden(mark, !closes()) |> ignore
      self.driver.set_ax_role(mark, Some(Button)) |> ignore
      self.driver.set_ax_label(
        mark,
        self.word(CloseTab(tab().label), "Close \{tab().label}"),
      )
      |> ignore
    })
    if on_close is Some(f) {
      self.driver.on_action(mark, () => if live() { f() }) |> ignore
    }
    mark
  })
  let bar = self.add_box(
    sc,
    cell,
    part_key(key, 0x42415220UL),
    layout=@engine.LayoutStyle::default().with_h(Pt(tab_indicator_pt)),
  )
  bar.bind_paint(() => {
    let p = self.palette.get()
    Some({
      ..@engine.PaintStyle::default(),
      bg: if !selected() {
        @nb.Color::transparent()
      } else if on() {
        p.accent
      } else {
        p.text_disabled
      },
    })
  })
  self.driver.set_ax_hidden(bar, true) |> ignore
  let label = self.driver.watch_layout(text)
  () => {
    let (pad_l, pad_r) = pads()
    (label().w + pad_l + pad_r).min(strip_tab_max_pt) + mark_w()
  }
}
