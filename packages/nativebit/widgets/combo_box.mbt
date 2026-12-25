///|
/// The gap between the trigger and the popup, and the popup's margin inside the window.
let combo_gap_pt : Float = 4.0

///|
let combo_margin_pt : Float = 8.0

///|
/// The options whose label matches `query`, ranked as the command palette ranks titles. A blank
/// query keeps every option in order.
fn combo_matches(
  options : Array[SelectOption],
  query : String,
) -> Array[SelectOption] {
  if query.is_empty() {
    return options
  }
  filter_commands(options.map(opt => CommandItem::new(0U, opt.label)), query).map(m => {
      options[m.index]
    },
  )
}

///|
fn combo_chords() -> Array[(UInt32, SelectEvent)] {
  [
    (return_chord(), Confirm),
    (@engine.chord_key(0U, @engine.vk_keypad_enter), Confirm),
    (@engine.chord_key(0U, @engine.vk_up), Step(-1)),
    (@engine.chord_key(0U, @engine.vk_down), Step(1)),
    (@engine.chord_key(0U, @engine.vk_page_up), Page(-1)),
    (@engine.chord_key(0U, @engine.vk_page_down), Page(1)),
  ]
}

///|
/// A controlled, searchable picker: a trigger showing the selected option and, while open, a popup
/// layer anchored to it with a text field above the matching options. The caller owns `model` and
/// the selected key; `options` is a reactive read, and its keys must be unique and stable.
/// `active` and `top` in `model` index the matching options. `on_pick` gets the key of a confirmed
/// option, after the popup has closed and focus is back on the trigger.
///
/// Click, Space, Return, Up and Down open the popup, which takes focus into an empty field.
/// Typing filters by label (`fuzzy_match_score`), from committed text only: a live composition
/// leaves the options where they are. Up/Down and PageUp/PageDown move the active option past
/// disabled ones. The arrow buttons beside the field page through long lists.
/// Return or a click confirms. Escape, Tab, Shift+Tab and a press outside
/// cancel: nothing is picked, the query is dropped and focus returns to the trigger. A new query
/// starts at its first enabled match; when `options` changes, the active option is kept by key.
/// At most `visible_rows` options are mounted, fewer when the window has no room for them.
///
/// AX: the trigger is a combo box named `label` whose value is the selected option; it owns the
/// popup's list box. The field is named `search_label`.
///
/// Needs a layered root; without one the trigger is disabled. Returns the trigger.
pub fn Ui::combo_box(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  options : () -> Array[SelectOption],
  selected : () -> UInt64,
  on_pick : (UInt64) -> Unit,
  model : @signal.Signal[SelectModel],
  parts~ : SelectParts = SelectParts::new(),
  placeholder~ : String = "",
  search_label? : String,
  empty_label? : String,
  enabled~ : () -> Bool = always,
  visible_rows~ : Int32 = 8,
  width~ : Float = 200.0,
) -> @signal.NodeHandle {
  let rows = visible_rows.max(1)
  let source = sc.memo(() => options().copy())
  let trigger = self.add_box(sc, parent, key)
  let update = (ev : SelectEvent, shown : Array[SelectOption], count : Int32) => {
    let (next, outcome) = select_update(
      model.peek(),
      ev,
      shown,
      selected(),
      visible_rows=count,
    )
    model.set_if_changed(next) |> ignore
    if outcome is Picked(picked) {
      // Runs once the popup is gone. The layer's own restore waits for the next frame, so focus
      // goes back here, before the application can move it again.
      self.driver.push_app_input(sc, () => {
        self.driver.focus_id(trigger.id()) |> ignore
        on_pick(picked)
      })
      |> ignore
    }
  }
  let set_open = (want : Bool) => {
    update(if want { Open } else { Close }, source.peek(), rows)
  }
  let layered = self.combo_layer(
    sc,
    trigger,
    key,
    label,
    search_label,
    empty_label,
    source,
    selected,
    model,
    update,
    rows,
    width,
    parts,
    enabled,
    None,
  )
  let enabled = () => layered && enabled()
  let open = () => model.get().open && enabled()
  // A combo box disabled while open does not open again by itself.
  sc.effect(() => if !enabled() && model.get().open { set_open(false) })
  trigger.bind_layout(() => {
    let m = self.metrics.get()
    {
      ..@engine.LayoutStyle::default()
      .with_w(Pt(width))
      .with_h(Pt(m.control_h())),
      direction: Row,
      align_items: Center,
      flex_shrink: 0.0,
      gap: m.padding_pt,
      border_width: 1.0,
      pad_l: m.space(Md),
      pad_r: m.space(Md),
    }
  })
  let style = () => self.palette.get().input_style(disabled=!enabled())
  trigger.bind_paint(() => Some(style().paint(self.metrics.get().radius(Md))))
  trigger.bind_style_deltas(() => style().deltas(2.0))
  trigger.bind_control_flags(() => control_flags(enabled(), 0U))
  let selected_label = sc.memo(() => {
    let k = selected()
    match source.get().search_by(opt => opt.key == k) {
      Some(i) => source.get()[i].label
      None => ""
    }
  })
  if parts.before is Some(build) {
    build(sc, trigger)
  }
  let value_text = self.add_text(
    sc,
    trigger,
    part_key(key, 0x434D425F56414C55UL),
    () => {
      let shown = selected_label.get()
      if shown.is_empty() {
        placeholder
      } else {
        shown
      }
    },
    size=m => m.font_size_pt,
    color=p => {
      if !enabled() {
        p.text_disabled
      } else if selected_label.get().is_empty() {
        p.text_muted
      } else {
        p.text_primary
      }
    },
    layout={
      ..@engine.LayoutStyle::default(),
      flex_grow: 1.0,
      flex_shrink: 1.0,
      overflow: Clip,
    },
  )
  let clearing = self.clear_choice(sc, trigger, parts, enabled, () => {
    let k = selected()
    source.get().any(o => o.key == k)
  })
  let arrow_text = self.add_text(
    sc,
    trigger,
    part_key(key, 0x434D425F4152524FUL),
    () => if open() { "▴" } else { "▾" },
    size=m => m.label_size_pt,
    color=p => if enabled() { p.text_muted } else { p.text_disabled },
    layout={ ..@engine.LayoutStyle::default(), flex_shrink: 0.0, },
  )
  self.driver.set_ax_hidden(value_text, true) |> ignore
  self.driver.set_ax_hidden(arrow_text, true) |> ignore
  self.driver.on_action(trigger, () => set_open(!model.peek().open), keys=() => {
    let keys = [
      return_chord(),
      @engine.chord_key(0U, @engine.vk_up),
      @engine.chord_key(0U, @engine.vk_down),
    ].map(chord => (chord, () => set_open(true)))
    [..keys, ..clearing()]
  })
  |> ignore
  self.driver.on_ax_expand(trigger, set_open) |> ignore
  self.driver.set_ax_label(trigger, label) |> ignore
  sc.effect(() => {
    self.driver.set_ax_role(trigger, Some(ComboBox(open()))) |> ignore
    self.driver.set_ax_value(trigger, selected_label.get()) |> ignore
  })
  trigger
}

///|
/// What the popup of a picker with several values adds to that of a combo box.
priv struct ComboMany {
  is_selected : (UInt64) -> Bool
  /// Fills the row between the field and the options, given the matching options.
  header : (@signal.Scope, @signal.NodeHandle, () -> Array[SelectOption]) -> Unit
  /// The keys that go to the tags while the field is empty.
  keys : () -> Array[(UInt32, () -> Unit)]
  /// Names the tag those keys have marked, or nothing.
  marked : () -> String
  unmark : () -> Unit
}

///|
let combo_header_pt : Float = 26.0

///|
/// The popup layer of `trigger`, up while `model` is open. Whether the root has layers.
fn Ui::combo_layer(
  self : Ui,
  sc : @signal.Scope,
  trigger : @signal.NodeHandle,
  key : UInt64,
  label : String,
  search_label : String?,
  empty_label : String?,
  source : @signal.Memo[Array[SelectOption]],
  selected : () -> UInt64,
  model : @signal.Signal[SelectModel],
  update : (SelectEvent, Array[SelectOption], Int32) -> Unit,
  rows : Int32,
  width : Float,
  parts : SelectParts,
  enabled : () -> Bool,
  many : ComboMany?,
) -> Bool {
  self.driver.show_layer(
    sc,
    () => model.get().open && enabled(),
    // Not modal, so the trigger stays in the AX tree as the owner of the list box.
    @signal.LayerSpec::new(
      part_key(key, 0x434D425F4C415952UL),
      topmost=true,
      autofocus=true,
      restore_focus=true,
      dismiss_on_outside=true,
      anchor_key=trigger.key(),
      placement=BottomStart,
      gap_pt=combo_gap_pt,
      margin_pt=combo_margin_pt,
    ),
    (s, mount) => {
      self.combo_popup(
        s, mount, trigger, key, label, search_label, empty_label, source, selected,
        model, update, rows, width, many, parts,
      )
    },
    on_dismiss=_ => update(Close, source.peek(), rows),
  )
}

///|
/// The popup of one opening: its query, matches and rows go with `sc` when it closes.
fn Ui::combo_popup(
  self : Ui,
  sc : @signal.Scope,
  mount : @signal.NodeHandle,
  trigger : @signal.NodeHandle,
  key : UInt64,
  label : String,
  search_label : String?,
  empty_label : String?,
  source : @signal.Memo[Array[SelectOption]],
  selected : () -> UInt64,
  model : @signal.Signal[SelectModel],
  update : (SelectEvent, Array[SelectOption], Int32) -> Unit,
  rows : Int32,
  width : Float,
  many : ComboMany?,
  parts : SelectParts,
) -> Unit {
  mount.write_layout({ ..@engine.LayoutStyle::default(), direction: Row, })
  |> ignore
  let buffer = @signal.TextBuffer::new(sc)
  let mut committed = ""
  let query = sc.memo(() => {
    buffer.display() |> ignore
    // A composition over a selection already took the selected text out of `text()`.
    if !buffer.is_composing() {
      committed = trim_spaces(buffer.text())
    }
    committed
  })
  let matches = sc.memo(() => combo_matches(source.get(), query.get()))
  let field_h = self.metrics.peek().control_h()
  // The options that fit on the roomier side of the trigger, where the layer is placed when they
  // do not all fit below it.
  let fit = sc.signal(rows)
  let refit = () => {
    let m = self.metrics.peek()
    let (_, vh) = self.driver.viewport()
    let count = match self.scene().window_rect(trigger.id()) {
      Some(r) if m.row_h_pt > 0.0 => {
        let below = vh - r.y - r.h
        let room = (if below > r.y { below } else { r.y.min(vh) }) -
          combo_gap_pt -
          combo_margin_pt
        // The panel's padding, border and field, and the gap below the field.
        let header = if many is Some(_) {
          combo_header_pt + m.padding_pt
        } else {
          0.0
        }
        let chrome : Float = 3.0 * m.padding_pt + 2.0 + field_h + header
        let extra = (if parts.above is Some(_) {
            field_h + m.padding_pt
          } else {
            0
          }) +
          (if parts.below is Some(_) { field_h + m.padding_pt } else { 0 })
        ((room - chrome - extra).to_double() /
        (
          option_height(parts.row_height, m.row_h_pt).to_double() +
          (if parts.group is Some(_) { 22 } else { 0 })
        ))
        .to_int()
        .clamp(min=1, max=rows)
      }
      _ => rows
    }
    fit.set_if_changed(count) |> ignore
    count
  }
  let mut last_query = ""
  let mut last_matches : Array[SelectOption]? = None
  // Synchronize on input too: the options can change before the next effect flush.
  let reconcile = () => {
    let shown = matches.peek()
    let q = query.peek()
    let count = refit()
    let m = model.peek()
    let renewed = q != last_query
    let active = match last_matches {
      _ if renewed =>
        if q.is_empty() {
          select_initial_active(shown, selected())
        } else {
          select_edge(shown, false)
        }
      // The page the user scrolled to may have no enabled option: keep -1 there.
      Some(old) if physical_equal(old, shown) => m.active
      Some(old) =>
        match old.get(m.active) {
          Some(was) =>
            match shown.search_by(opt => opt.key == was.key && !opt.disabled) {
              Some(i) => i
              None => select_initial_active(shown, selected())
            }
          None => select_initial_active(shown, selected())
        }
      None =>
        if select_enabled(shown, m.active) {
          m.active
        } else {
          select_initial_active(shown, selected())
        }
    }
    last_query = q
    last_matches = Some(shown)
    let top = select_window_top(
      if renewed {
        0
      } else {
        m.top
      },
      active,
      shown.length(),
      count,
    )
    model.set_if_changed({ open: true, active, top, }) |> ignore
    count
  }
  sc.effect(() => {
    query.get() |> ignore
    matches.get() |> ignore
    self.driver.watch_viewport() |> ignore
    self.metrics.get() |> ignore
    sc.graph().untrack(() => if model.peek().open { reconcile() |> ignore })
  })
  let dispatch = (ev : SelectEvent) => {
    guard model.peek().open else { return }
    let count = reconcile()
    update(ev, matches.peek(), count)
  }
  let current = () => {
    let m = model.get()
    if select_enabled(matches.get(), m.active) {
      m.active
    } else {
      -1
    }
  }
  let top = () => {
    select_window_top(
      model.get().top,
      current(),
      matches.get().length(),
      fit.get(),
    )
  }
  let panel = self.add_box(sc, mount, part_key(key, 0x434D425F50414E4CUL))
  panel.bind_layout(() => {
    let pad = self.metrics.get().padding_pt
    {
      ..@engine.LayoutStyle::default().with_w(Pt(width)),
      direction: Column,
      gap: pad,
      flex_shrink: 1.0,
      border_width: 1.0,
      pad_l: pad,
      pad_r: pad,
      pad_t: pad,
      pad_b: pad,
      overflow: Clip,
    }
  })
  panel.bind_paint(() => Some(self.overlay_paint(72, 12.0, 4.0)))
  // The popup's own trap: inside a modal dialog, the dialog's would take focus back from this
  // layer, and in the page Tab would wrap to the window's first control.
  panel.bind_focus_scope(() => @engine.scope_trap)
  // A press on the trigger counts as inside its anchored layer, so it is taken here.
  self.driver.on_press_outside(panel, () => {
    dispatch(Close)
    true
  })
  |> ignore
  self.driver.set_ax_role(panel, Some(Dialog)) |> ignore
  self.driver.set_ax_label(panel, label) |> ignore
  let search = self.row(sc, panel, gap=4.0)
  let field = self.text_input(
    sc,
    search,
    part_key(key, 0x434D425F494E5055UL),
    buffer,
    show_label=false,
    width~,
    input_h=field_h,
    layout=l => { ..l.with_w(Pt(0.0)), flex_grow: 1.0, },
  )
  self.bind_ax_label(sc, field, () => {
    match many {
      Some(m) if !(m.marked)().is_empty() => (m.marked)()
      _ => search_label.unwrap_or_else(() => self.word(Search, "Search"))
    }
  })
  @signal.show_in(sc, search, () => source.get().length() > fit.get(), buttons => {
    let pair = self.new_box(buttons, 0UL, layout={
      ..@engine.LayoutStyle::default(),
      direction: Row,
      flex_shrink: 0.0,
    })
    for previous in [true, false] {
      self.select_pager(
        buttons,
        pair,
        key,
        previous,
        () => {
          if previous {
            top() > 0
          } else {
            top() + fit.get() < matches.get().length()
          }
        },
        dispatch,
        size=@engine.LayoutStyle::default().with_w(Pt(28.0)).with_h(Pt(field_h)),
      )
    }
    pair
  })
  // With no additional controls Tab wraps onto the field, which counts as a blur.
  if !parts.interactive() {
    self.driver.on_blur(field, () => dispatch(Close)) |> ignore
  }
  self.driver.on_keys(
    field,
    () => {
      let keys = combo_chords().map(entry => {
        let ev = entry.1
        (entry.0, () => dispatch(ev))
      })
      if many is Some(m) && buffer.display().is_empty() {
        keys.append((m.keys)())
      }
      keys
    },
    repeat=chord => {
      combo_chords().any(entry => {
        entry.0 == chord && entry.1 is (Step(_) | Page(_))
      }) ||
      (many is Some(_) && arrow_repeats(chord))
    },
  )
  |> ignore
  if many is Some(m) {
    sc.effect(() => {
      if !buffer.display().is_empty() {
        sc.graph().untrack(m.unmark)
      }
    })
    let header = self.add_box(sc, panel, 0UL, layout={
      ..@engine.LayoutStyle::default().with_h(Pt(combo_header_pt)),
      direction: Row,
      align_items: Center,
      justify_content: SpaceBetween,
      flex_shrink: 0.0,
    })
    (m.header)(sc, header, () => matches.get())
  }
  if parts.above is Some(build) {
    build(sc, panel)
  }
  let is_selected = match many {
    Some(m) => m.is_selected
    None => k => k == selected()
  }
  let list = self.add_box(sc, panel, part_key(key, 0x434D425F4C495354UL))
  // As tall as the unfiltered list, so typing neither resizes the popup nor moves it to the other
  // side of the trigger.
  list.bind_layout(() => {
    let count = fit.get().min(source.get().length()).max(1)
    let mut headings = 0
    if parts.group is Some(group) {
      let mut prev = ""
      for i in top()..<(top() + count).min(matches.get().length()) {
        let g = group(matches.get()[i].key)
        if g != prev && !g.is_empty() {
          headings += 1
        }
        prev = g
      }
    }
    {
      ..@engine.LayoutStyle::default().with_h(
        Pt(
          Float::from_double(
            option_height(parts.row_height, self.metrics.get().row_h_pt).to_double() *
            count.to_double() +
            22.0 * headings.to_double(),
          ),
        ),
      ),
      direction: Column,
      flex_shrink: 0.0,
    }
  })
  self.driver.set_ax_role(list, Some(ListBox)) |> ignore
  self.driver.set_ax_label(list, label) |> ignore
  self.driver.set_ax_owner(list, Some(trigger)) |> ignore
  @signal.show_in(sc, list, () => matches.get().is_empty(), empty_scope => {
    self.new_text(
      empty_scope,
      part_key(key, 0x434D425F4E4F4E45UL),
      () => empty_label.unwrap_or_else(() => self.word(NoMatches, "No matches")),
      size=m => m.font_size_pt,
      color=p => p.text_muted,
      layout={ ..@engine.LayoutStyle::default(), flex_shrink: 0.0, },
    )
  })
  for slot in 0..<rows {
    let row = () => top() + slot
    @signal.show_in(
      sc,
      list,
      () => slot < fit.get() && row() < matches.get().length(),
      row_scope => {
        let item = self.combo_row(
          row_scope,
          part_key(key, 0x434D425F524F5700UL + slot.to_uint64()),
          () => matches.get().get(row()),
          () => @signal.AxPosition::new(row() + 1, matches.get().length()),
          () => current() == row(),
          is_selected,
          picked => dispatch(Pick(picked)),
          parts~,
        )
        self.option_row(row_scope, item, parts, () => matches.get(), row, top)
      },
    )
  }
  if parts.below is Some(build) {
    build(sc, panel)
  }
}

///|
/// One window slot, showing whichever option `entry` names now.
fn Ui::combo_row(
  self : Ui,
  sc : @signal.Scope,
  key : UInt64,
  entry : () -> SelectOption?,
  position : () -> @signal.AxPosition?,
  is_active : () -> Bool,
  in_value : (UInt64) -> Bool,
  pick : (UInt64) -> Unit,
  parts~ : SelectParts = SelectParts::new(),
) -> @signal.NodeHandle {
  let item = self.new_box(sc, key)
  let name = () => entry().map_or("", opt => opt.label)
  let disabled = () => entry().map_or(true, opt => opt.disabled)
  let is_selected = () => entry().map_or(false, opt => in_value(opt.key))
  item.bind_layout(() => {
    let m = self.metrics.get()
    {
      ..@engine.LayoutStyle::default().with_h(
        Pt(option_height(parts.row_height, m.row_h_pt)),
      ),
      direction: Row,
      align_items: Center,
      flex_shrink: 0.0,
      gap: m.padding_pt,
      pad_l: m.padding_pt,
      pad_r: m.padding_pt,
    }
  })
  item.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      bg: if is_active() {
        self.palette.get().bg_active
      } else {
        @nb.Color::transparent()
      },
      radius: @nb.Corners::all(self.metrics.get().radius(Sm)),
    })
  })
  item.bind_style_deltas(() => {
    if disabled() {
      []
    } else {
      [
        {
          mask: @engine.StateMask::hover(),
          patch: @engine.patch().bg(self.palette.get().bg_hover),
        },
      ]
    }
  })
  item.bind_control_flags(() => {
    if disabled() {
      @engine.ctrl_disabled
    } else {
      0U
    }
  })
  // A click confirms the option the row showed in the accepted frame (rule G).
  self.driver.bind_record_key(item, () => entry().map(opt => opt.key)) |> ignore
  self.driver.on_action(item, () => {
    if self.driver.input_record() is Some(picked) {
      pick(picked)
    }
  })
  |> ignore
  if parts.row is Some(draw) {
    self.option_drawing(sc, item, () => entry().map(o => o.key), (s, p, k) => {
      draw(s, p, k, is_active, is_selected)
    })
  } else {
    let text = self.add_text(
      sc,
      item,
      0UL,
      name,
      size=m => m.font_size_pt,
      color=p => if disabled() { p.text_disabled } else { p.text_primary },
      layout={
        ..@engine.LayoutStyle::default(),
        flex_grow: 1.0,
        flex_shrink: 1.0,
        overflow: Clip,
      },
    )
    let mark = self.add_text(
      sc,
      item,
      0UL,
      () => if is_selected() { "✓" } else { "" },
      size=m => m.font_size_pt,
      color=p => if disabled() { p.text_disabled } else { p.accent },
      layout={ ..@engine.LayoutStyle::default(), flex_shrink: 0.0, },
    )
    self.driver.set_ax_hidden(text, true) |> ignore
    self.driver.set_ax_hidden(mark, true) |> ignore
  }
  self.bind_ax_label(sc, item, () => {
    match (parts.group, entry()) {
      (Some(group), Some(opt)) => grouped_name(group(opt.key), opt.label)
      _ => name()
    }
  })
  sc.effect(() => {
    self.driver.set_ax_role(
      item,
      position().map(pos => OptionItem(is_selected(), is_active(), pos)),
    )
    |> ignore
  })
  item
}
