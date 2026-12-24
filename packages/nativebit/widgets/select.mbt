///|
let page_btn_h_pt : Float = 20.0

///|
fn select_chords(open : Bool) -> Array[(UInt32, SelectEvent)] {
  let b : Array[(UInt32, SelectEvent)] = [
    (return_chord(), Confirm),
    (@engine.chord_key(0U, @engine.vk_up), Step(-1)),
    (@engine.chord_key(0U, @engine.vk_down), Step(1)),
    (@engine.chord_key(0U, @engine.vk_home), Edge(false)),
    (@engine.chord_key(0U, @engine.vk_end), Edge(true)),
  ]
  if open {
    b.push((@engine.chord_key(0U, @engine.vk_page_up), Page(-1)))
    b.push((@engine.chord_key(0U, @engine.vk_page_down), Page(1)))
    b.push((@engine.chord_key(0U, @engine.vk_escape), Close))
    b.push((@engine.chord_key(0U, @engine.vk_space), Confirm))
  }
  b
}

///|
/// A controlled, non-editable Select that opens its list inline, below the trigger and in the
/// flow of its parent, never as an overlay. The caller owns `model` (open, active option, first
/// visible option), the selected key and the options; `on_pick` gets the key of a committed
/// option.
///
/// Focus stays on the trigger while the list is open. Click toggles the list and Space opens a
/// closed one; Return and, while open, Space confirm the active option (Return opens a closed list
/// without committing); Tab, Shift+Tab and a press outside close it; Up/Down step, Home/End
/// jump, PageUp/PageDown page an open list, and Esc closes it. A list longer than `visible_rows` shows a window
/// that follows the active option, with ▴/▾ page buttons around it. `disabled` options are
/// drawn but never active, picked or focusable. AX: the trigger is a combo box named `label`
/// whose value is the selected option, the list a list box that belongs to it.
///
/// Returns the trigger.
pub fn Ui::select(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  options : Array[SelectOption],
  selected : () -> UInt64,
  on_pick : (UInt64) -> Unit,
  model : @signal.Signal[SelectModel],
  placeholder~ : String = "",
  enabled~ : () -> Bool = always,
  visible_rows~ : Int32 = 8,
  width~ : Float = 200.0,
) -> @signal.NodeHandle {
  let rows = if visible_rows < 1 { 1 } else { visible_rows }
  let n = options.length()
  let dispatch = (ev : SelectEvent) => {
    let (next, outcome) = select_update(
      model.peek(),
      ev,
      options,
      selected(),
      visible_rows=rows,
    )
    model.set_if_changed(next) |> ignore
    if outcome is Picked(picked) {
      on_pick(picked)
    }
  }
  let open = () => model.get().open && enabled()
  let current = () => {
    let m = model.get()
    if select_enabled(options, m.active) {
      m.active
    } else {
      -1
    }
  }
  let top = () => select_window_top(model.get().top, current(), n, rows)
  let wrap = self.add_box(sc, parent, part_key(key, 0x57524150UL), layout={
    ..@engine.LayoutStyle::default().with_w(Pt(width)),
    direction: Column,
    gap: 4.0,
  })
  let trigger = self.add_box(sc, wrap, key)
  trigger.bind_layout(() => {
    let m = self.metrics.get()
    {
      ..@engine.LayoutStyle::default().with_h(Pt(m.control_h())),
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
  let selected_label = sc.memo(() => {
    let k = selected()
    for opt in options {
      if opt.key == k {
        return opt.label
      }
    }
    ""
  })
  let shown = () => selected_label.get()
  let value_text = self.add_text(
    sc,
    trigger,
    part_key(key, 0x56414C55UL),
    () => if shown().is_empty() { placeholder } else { shown() },
    size=m => m.font_size_pt,
    color=p => {
      if !enabled() {
        p.text_disabled
      } else if shown().is_empty() {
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
  let arrow_text = self.add_text(
    sc,
    trigger,
    part_key(key, 0x41525257UL),
    () => if open() { "▴" } else { "▾" },
    size=m => m.label_size_pt,
    color=p => if enabled() { p.text_muted } else { p.text_disabled },
    layout={ ..@engine.LayoutStyle::default(), flex_shrink: 0.0, },
  )
  // The trigger's own value and arrow are drawn text: the combo box already carries the value.
  self.driver.set_ax_hidden(value_text, true) |> ignore
  self.driver.set_ax_hidden(arrow_text, true) |> ignore
  // Leaving the select by Tab, Shift+Tab, Ctrl+Tab or a press elsewhere closes the list.
  self.driver.on_blur(trigger, () => dispatch(Close)) |> ignore
  // An open list takes the press that closes it, as the Elm popup does, so it does not also land
  // on the control below.
  self.driver.on_press_outside(wrap, () => {
    if model.peek().open && enabled() {
      dispatch(Close)
      true
    } else {
      false
    }
  })
  |> ignore
  trigger.bind_control_flags(() => control_flags(enabled(), 0U))
  self.driver.on_action(
    trigger,
    () => dispatch(if model.peek().open { Close } else { Open }),
    keys=() => {
      let keys = select_chords(open()).map(entry => {
        let ev = entry.1
        (entry.0, () => dispatch(ev))
      })
      if !open() {
        return keys
      }
      let chords = options.map(o => {
        if o.disabled {
          0U
        } else {
          first_letter_chord(o.label)
        }
      })
      [
        ..keys,
        ..choice_keys(chords, current, i => {
          model.set_if_changed({
            open: true,
            active: i,
            top: select_window_top(model.peek().top, i, n, rows),
          })
          |> ignore
        }),
      ]
    },
    // Navigation keys may repeat; Return, Space and Esc act once.
    repeat=chord => {
      select_chords(true).any(entry => {
        entry.0 == chord && entry.1 is (Step(_) | Edge(_) | Page(_))
      })
    },
  )
  |> ignore
  // AX Expand and Collapse name a state: asking for the one the list is in does nothing.
  self.driver.on_ax_expand(trigger, want => {
    if want != model.peek().open {
      dispatch(if want { Open } else { Close })
    }
  })
  |> ignore
  self.driver.set_ax_label(trigger, label) |> ignore
  sc.effect(() => {
    self.driver.set_ax_role(trigger, Some(ComboBox(open()))) |> ignore
    self.driver.set_ax_value(trigger, shown()) |> ignore
  })
  @signal.show_in(sc, wrap, open, panel_scope => {
    let panel = self.new_box(panel_scope, part_key(key, 0x50414E4CUL), layout={
      ..@engine.LayoutStyle::default(),
      direction: Column,
      border_width: 1.0,
      pad_l: 4.0,
      pad_r: 4.0,
      pad_t: 4.0,
      pad_b: 4.0,
    })
    panel.bind_paint(() => {
      let p = self.palette.get()
      Some({
        ..@engine.PaintStyle::default(),
        bg: p.bg_elevated,
        border_color: p.border,
        radius: @nb.Corners::all(self.metrics.get().radius(Md)),
      })
    })
    // A click on the panel's padding must not fall through to what lies below it.
    self.driver.on_action(panel, () => dispatch(Open)) |> ignore
    self.driver.set_ax_role(panel, Some(Group)) |> ignore
    let pager = (previous : Bool) => {
      self.select_pager(
        panel_scope,
        panel,
        key,
        previous,
        () => if previous { top() > 0 } else { top() + rows < n },
        dispatch,
      )
    }
    if n > rows {
      pager(true)
    }
    let list = self.add_box(panel_scope, panel, part_key(key, 0x4C495354UL), layout={
      ..@engine.LayoutStyle::default(),
      direction: Column,
      flex_shrink: 0.0,
    })
    self.driver.set_ax_role(list, Some(ListBox)) |> ignore
    self.driver.set_ax_label(list, label) |> ignore
    self.driver.set_ax_owner(list, Some(trigger)) |> ignore
    // Options are fixed for this mount. Only the visible indices own row scopes.
    let first = panel_scope.memo(top)
    @signal.for_each_in(
      panel_scope,
      list,
      () => {
        let start = first.get()
        Array::makei(rows.min(n - start), offset => (start + offset).to_uint64())
      },
      (row_scope, index) => {
        let i = index.to_int()
        let opt = options[i]
        let item = self.new_box(row_scope, part_key(key, opt.key + 0x4F5054UL))
        item.bind_layout(() => {
          let m = self.metrics.get()
          {
            ..@engine.LayoutStyle::default().with_h(
              Pt(Float::from_double(m.row_h_pt)),
            ),
            direction: Row,
            align_items: Center,
            flex_shrink: 0.0,
            gap: m.padding_pt,
            pad_l: m.padding_pt,
            pad_r: m.padding_pt,
          }
        })
        let is_selected = () => selected() == opt.key
        let is_active = () => current() == i
        item.bind_paint(() => {
          let p = self.palette.get()
          Some({
            ..@engine.PaintStyle::default(),
            bg: if is_active() && !opt.disabled {
              p.bg_active
            } else {
              @nb.Color::transparent()
            },
            radius: @nb.Corners::all(self.metrics.get().radius(Sm)),
          })
        })
        item.bind_style_deltas(() => {
          if opt.disabled {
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
          if opt.disabled {
            @engine.ctrl_disabled
          } else {
            0U
          }
        })
        let text = self.add_text(
          row_scope,
          item,
          0UL,
          () => opt.label,
          size=m => m.font_size_pt,
          color=p => if opt.disabled { p.text_disabled } else { p.text_primary },
          layout={
            ..@engine.LayoutStyle::default(),
            flex_grow: 1.0,
            flex_shrink: 1.0,
            overflow: Clip,
          },
        )
        let mark = self.add_text(
          row_scope,
          item,
          0UL,
          () => if is_selected() { "✓" } else { "" },
          size=m => m.font_size_pt,
          color=p => if opt.disabled { p.text_disabled } else { p.accent },
          layout={ ..@engine.LayoutStyle::default(), flex_shrink: 0.0, },
        )
        self.driver.set_ax_hidden(text, true) |> ignore
        self.driver.set_ax_hidden(mark, true) |> ignore
        if !opt.disabled {
          self.driver.on_action(item, () => dispatch(Pick(opt.key))) |> ignore
        }
        self.driver.set_ax_label(item, opt.label) |> ignore
        row_scope.effect(() => {
          self.driver.set_ax_role(
            item,
            Some(
              OptionItem(
                is_selected(),
                is_active(),
                @signal.AxPosition::new(i + 1, n).unwrap(),
              ),
            ),
          )
          |> ignore
        })
        item
      },
    )
    if n > rows {
      pager(false)
    }
    panel
  })
  trigger
}

///|
/// The search field or trigger keeps keyboard focus while a page button is pressed.
fn Ui::select_pager(
  self : Ui,
  panel_scope : @signal.Scope,
  panel : @signal.NodeHandle,
  key : UInt64,
  previous : Bool,
  on : () -> Bool,
  dispatch : (SelectEvent) -> Unit,
  size~ : @engine.LayoutStyle = @engine.LayoutStyle::default().with_h(
    Pt(page_btn_h_pt),
  ),
) -> Unit {
  let btn = self.add_box(
    panel_scope,
    panel,
    part_key(key, if previous { 0x50475550UL } else { 0x5047444EUL }),
    layout={
      ..size,
      direction: Row,
      align_items: Center,
      justify_content: Center,
      flex_shrink: 0.0,
    },
  )
  btn.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      radius: @nb.Corners::all(self.metrics.get().radius(Sm)),
    })
  })
  btn.bind_style_deltas(() => {
    if on() {
      let p = self.palette.get()
      [
        {
          mask: @engine.StateMask::active(),
          patch: @engine.patch().bg(p.bg_active),
        },
        {
          mask: @engine.StateMask::hover(),
          patch: @engine.patch().bg(p.bg_hover),
        },
      ]
    } else {
      []
    }
  })
  btn.bind_control_flags(() => if on() { 0U } else { @engine.ctrl_disabled })
  let glyph = self.add_text(
    panel_scope,
    btn,
    0UL,
    () => if previous { "▴" } else { "▾" },
    size=m => m.label_size_pt,
    color=p => if on() { p.text_muted } else { p.text_disabled },
    layout=@engine.LayoutStyle::default(),
  )
  self.driver.set_ax_hidden(glyph, true) |> ignore
  self.driver.on_action(btn, () => dispatch(Page(if previous { -1 } else { 1 })))
  |> ignore
  self.driver.set_ax_role(btn, Some(Button)) |> ignore
  self.driver.set_ax_label(
    btn,
    if previous {
      "Previous options"
    } else {
      "Next options"
    },
  )
  |> ignore
}
