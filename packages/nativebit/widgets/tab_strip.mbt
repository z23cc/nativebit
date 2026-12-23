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
/// key and the index it goes to, as a drag passes each neighbour; a cancelled drag puts it back.
/// Without it tabs stay put.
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
  more_label~ : String = "Tabs out of view",
) -> @signal.NodeHandle {
  let scene = self.scene()
  let list = sc.memo(tabs)
  let cell_keys = part_key(key, 0x54534345UL)
  let index_of = (tab_key : UInt64) => {
    list.peek().search_by(tab => tab.key == tab_key)
  }
  // The tab in the Tab order: the selected one, or the first that can be.
  let stop = sc.memo(() => {
    let all = list.get()
    let on = selected()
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
  let view = self.add_box(sc, root, part_key(key, 0x54535657UL), layout={
    ..@engine.LayoutStyle::default(),
    direction: Row,
    flex_grow: 1.0,
    flex_shrink: 1.0,
    overflow: Clip,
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
  let cells : Map[UInt64, (@signal.NodeHandle, () -> @engine.LayoutRect)] = Map([],
  )
  let mounted = sc.signal(0)
  let step = (to : Int32, by : Int32) => {
    let all = list.peek()
    let mut i = to
    while i >= 0 && i < all.length() {
      if !all[i].disabled {
        on_select(all[i].key)
        return
      }
      i = i + by
    }
  }
  let close = (tab_key : UInt64) => {
    if on_close is Some(f) &&
      index_of(tab_key) is Some(i) &&
      list.peek()[i].closable {
      f(tab_key)
    }
  }
  let move_to = (tab_key : UInt64, to : Int32) => {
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
      cells[tab_key] = (cell, self.driver.watch_layout(cell))
      mounted.update(n => n + 1)
      s.on_cleanup(() => {
        cells.remove(tab_key)
        if !sc.is_disposed() {
          mounted.update(n => n + 1)
        }
      })
      self.strip_tab(
        s,
        cell,
        part_key(k, 0x54414220UL),
        () => tab.get(),
        () => selected() == tab_key,
        () => stop.get() == tab_key,
        enabled,
        () => on_select(tab_key),
        if on_close is Some(_) {
          Some(() => close(tab_key))
        } else {
          None
        },
        keys=() => {
          let at = index_of(tab_key).unwrap_or(0)
          let plain = (code : UInt32) => @engine.chord_key(0U, code)
          let moving = (code : UInt32) => {
            @engine.chord_key(@engine.mod_alt | @engine.mod_shift, code)
          }
          let out : Array[(UInt32, () -> Unit)] = [
            (plain(@engine.vk_left), () => step(at - 1, -1)),
            (plain(@engine.vk_right), () => step(at + 1, 1)),
            (plain(@engine.vk_home), () => step(0, 1)),
            (plain(@engine.vk_end), () => step(list.peek().length() - 1, -1)),
          ]
          if on_close is Some(_) {
            out.push((plain(@engine.vk_backspace), () => close(tab_key)))
            out.push((plain(@engine.vk_forward_delete), () => close(tab_key)))
          }
          if on_move is Some(_) {
            out.push((moving(@engine.vk_left), () => move_to(tab_key, at - 1)))
            out.push((moving(@engine.vk_right), () => move_to(tab_key, at + 1)))
          }
          out
        },
      )
      if on_move is Some(_) {
        let mut origin = -1
        self.driver.on_drag(cell, event => {
          match event.phase {
            Down =>
              origin = if enabled() {
                index_of(tab_key).unwrap_or(-1)
              } else {
                -1
              }
            Move =>
              // A press that shakes a little is still a click.
              if origin >= 0 && (event.x - event.start_x).abs() > 4.0 {
                let spans = list
                  .peek()
                  .map(tab => {
                    match cells.get(tab.key) {
                      Some((node, _)) =>
                        match scene.abs_rect(node.id()) {
                          Some(r) => (r.x, r.w)
                          None => (event.x, 0.0)
                        }
                      None => (event.x, 0.0)
                    }
                  })
                if index_of(tab_key) is Some(from) {
                  move_to(tab_key, tab_drop_index(spans, from, event.x))
                }
              }
            Up => origin = -1
            Cancel => {
              if origin >= 0 {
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
  let room = self.driver.watch_layout(root)
  let content = self.driver.watch_layout(row)
  let port = self.driver.watch_layout(view)
  // Compared with the whole strip, not with what the menu button leaves of it, so that showing the
  // button cannot make itself needed.
  let overflows = sc.memo(() => content().w > room().w + 0.5)
  let reveal = (tab_key : UInt64) => {
    guard cells.get(tab_key) is Some((_, rect)) && port().w > 0.0 else {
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
    reveal(selected())
  })
  let within = self.driver.watch_focus(row)
  let mut last_stop = stop.peek()
  sc.effect(() => {
    let now = stop.get()
    let moved = now != last_stop
    last_stop = now
    // Focus was on the tab that was the stop, or on one that has just been closed.
    let had = sc.graph().untrack(within)
    if moved && had && cells.get(now) is Some((cell, _)) {
      self.focus_soon(cell)
    }
  })
  let away : @signal.Signal[Array[StripTab]] = sc.signal([])
  let slot = self.fold_slot(sc, part_key(key, 0x54534D53UL), () => {
    overflows.get()
  })
  root.append(slot.node) |> ignore
  self.menu_button_glyph(
    sc,
    slot,
    part_key(key, 0x54534D42UL),
    more_label,
    part_key(key, 0x54534D4EUL),
    sc.signal(MenuModel::closed()),
    _ => {
      away
      .get()
      .mapi((i, tab) => {
        menu_action(
          tab.key,
          strip_tab_name(tab),
          i.reinterpret_as_uint(),
          disabled=tab.disabled,
        )
      })
    },
    i => {
      if away.peek().get(i.reinterpret_as_int()) is Some(tab) &&
        index_of(tab.key) is Some(_) {
        on_select(tab.key)
        self.focus_soon(cells.get(tab.key).map(c => c.0).unwrap_or(row))
      }
    },
    enabled,
    () => overflows.get(),
    () => cells.get(stop.peek()).map(c => c.0).unwrap_or(row),
    before_open=() => {
      let at = scene.scroll_offset(view.id()).unwrap_or((0.0, 0.0)).0
      let width = port().w
      away.set(
        list
        .peek()
        .filter(tab => {
          match cells.get(tab.key) {
            Some((_, rect)) => {
              let r = rect()
              r.x < at - 0.5 || r.x + r.w > at + width + 0.5
            }
            None => true
          }
        }),
      )
    },
  )
  root
}

///|
fn strip_tab_name(tab : StripTab) -> String {
  if tab.dirty {
    "\{tab.label}, unsaved"
  } else {
    tab.label
  }
}

///|
/// The label and the close button of one tab, in `cell`. The close button takes no focus: the keys
/// of the tab close it.
fn Ui::strip_tab(
  self : Ui,
  sc : @signal.Scope,
  cell : @signal.NodeHandle,
  key : UInt64,
  tab : () -> StripTab,
  selected : () -> Bool,
  is_stop : () -> Bool,
  enabled : () -> Bool,
  on_press : () -> Unit,
  on_close : (() -> Unit)?,
  keys~ : () -> Array[(UInt32, () -> Unit)],
) -> Unit {
  let on = () => enabled() && !tab().disabled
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
    let m = self.metrics.get()
    {
      ..@engine.LayoutStyle::default()
      .with_h(Pt(m.control_h() - tab_indicator_pt))
      .with_max_w(Pt(strip_tab_max_pt)),
      direction: Row,
      align_items: Center,
      flex_shrink: 0.0,
      pad_l: m.space(Md),
      pad_r: m.space(
        if on_close is Some(_) && tab().closable {
          Xs
        } else {
          Md
        },
      ),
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
  sc.effect(() => self.driver.set_ax_role(node, Some(Tab(selected()))) |> ignore)
  self.bind_ax_label(sc, node, () => strip_tab_name(tab()))
  let mark_box = {
    ..@engine.LayoutStyle::default().with_w(Pt(18.0)).with_h(Pt(18.0)),
    direction: Row,
    align_items: Center,
    justify_content: Center,
    flex_shrink: 0.0,
    margin_r: 6.0,
  }
  let closes = () => on_close is Some(_) && tab().closable
  @signal.show_in(sc, face, () => closes() || tab().dirty, ms => {
    let mark = self.new_box(ms, part_key(key, 0x434C4F53UL), layout=mark_box)
    mark.bind_paint(() => {
      Some({ ..@engine.PaintStyle::default(), radius: @nb.Corners::all(4.0), })
    })
    let live = () => closes() && enabled()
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
      self.driver.set_ax_label(mark, "Close \{tab().label}") |> ignore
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
}
