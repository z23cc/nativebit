///|
/// A tag, not in any parent yet. `on_remove` adds the ×; a `focusable` tag also takes Backspace and
/// Delete.
fn Ui::tag_box(
  self : Ui,
  sc : @signal.Scope,
  key : UInt64,
  label : () -> String,
  tone : Tone,
  on_remove : (() -> Unit)?,
  removable : () -> Bool,
  enabled : () -> Bool,
  focusable : Bool,
) -> @signal.NodeHandle {
  let node = self.new_box(sc, key)
  node.bind_layout(() => {
    let m = self.metrics.get()
    {
      ..@engine.LayoutStyle::default().with_h(Pt(m.label_size_pt + 12.0)),
      direction: Row,
      align_items: Center,
      flex_shrink: 0.0,
      gap: 2.0,
      pad_l: m.space(Sm),
      pad_r: if on_remove is Some(_) && removable() {
        3.0
      } else {
        m.space(Sm)
      },
    }
  })
  let style = (p : Palette) => p.control_style(Soft, tone~, disabled=!enabled())
  node.bind_paint(() => {
    Some(style(self.palette.get()).paint(self.metrics.get().radius(Sm)))
  })
  let text = self.add_text(sc, node, 0UL, label, size=m => m.label_size_pt, color=p => {
    style(p).foreground
  })
  if on_remove is Some(remove) {
    let can = () => enabled() && removable()
    @signal.show_in(sc, node, removable, child => {
      self.inline_glyph(
        child,
        part_key(key, 0x58425554UL),
        "×",
        () => {
          let name = label()
          self.word(Remove(name), "Remove \{name}")
        },
        () => if can() { remove() },
        can,
      )
    })
    if focusable {
      node.bind_control_flags(() => control_flags(enabled(), 0U))
      node.bind_style_deltas(() => {
        if enabled() {
          [
            {
              mask: @engine.StateMask::focus_visible(),
              patch: @engine.patch().outline(
                2.0,
                self.palette.get().focus_ring,
                offset_pt=0.0,
              ),
            },
          ]
        } else {
          []
        }
      })
      self.driver.on_keys(node, () => {
        if can() {
          [
            (@engine.chord_key(0U, @engine.vk_backspace), remove),
            (@engine.chord_key(0U, @engine.vk_forward_delete), remove),
          ]
        } else {
          []
        }
      })
      |> ignore
      self.driver.set_ax_hidden(text, true) |> ignore
      self.driver.set_ax_role(node, Some(Group)) |> ignore
      self.bind_ax_label(sc, node, label)
    }
  }
  node
}

///|
/// A short label such as a keyword or a filter. With `on_remove` it has a × and is a Tab stop
/// where Backspace and Delete remove it; the caller drops the tag. AX: plain text, or a `Group`
/// named by the label with a "Remove" button in it.
pub fn Ui::tag(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : () -> String,
  on_remove? : () -> Unit,
  tone~ : Tone = Neutral,
  enabled~ : () -> Bool = always,
) -> @signal.NodeHandle {
  let node = self.tag_box(
    sc, key, label, tone, on_remove, always, enabled, true,
  )
  parent.append(node) |> ignore
  node
}

///|
/// Removable tags in one row, which scrolls sideways when they do not fit. `tags` is a reactive
/// read whose keys are non-zero and unique; a `disabled` tag stays but cannot be removed.
/// `on_remove` gets the key of a tag to drop.
///
/// The row is one Tab stop: Left and Right move between tags, Backspace and Delete remove the
/// focused one and focus goes to the next, or to the one before when it was the last. AX: a
/// `Group` named `label`.
pub fn Ui::tag_group(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  tags : () -> Array[Choice],
  on_remove : (UInt64) -> Unit,
  tone~ : Tone = Neutral,
  enabled~ : () -> Bool = always,
) -> @signal.NodeHandle {
  let source = sc.memo(() => tags().copy())
  let row = self.add_box(sc, parent, key)
  row.bind_layout(() => {
    ..@engine.LayoutStyle::default(),
    direction: Row,
    align_items: Center,
    flex_shrink: 1.0,
    gap: self.metrics.get().space(Xs),
    // Keeps the focus outline of a tag inside the clip.
    pad_l: 2.0,
    pad_r: 2.0,
    pad_t: 2.0,
    pad_b: 2.0,
    overflow: Clip,
  })
  self.driver.set_ax_role(row, Some(Group)) |> ignore
  self.driver.set_ax_label(row, label) |> ignore
  let nodes : Map[UInt64, @signal.NodeHandle] = Map([])
  let scene = self.scene()
  // Scrolls the row until the whole tag shows. A clipped node cannot take focus.
  let reveal = (tag : @signal.NodeHandle) => {
    if scene.abs_rect(row.id()) is Some(box) &&
      scene.abs_rect(tag.id()) is Some(r) &&
      scene.scroll_offset(row.id()) is Some((x, y)) {
      let left = r.x - box.x - 2.0
      let right = r.x + r.w - box.x - box.w + 2.0
      let by : Float = if left < 0.0 {
        left
      } else if right > 0.0 {
        right
      } else {
        0.0
      }
      if by != 0.0 {
        scene.set_scroll_offset(row.id(), x + by, y)
      }
    }
  }
  let focus_tag = (k : UInt64) => {
    if nodes.get(k) is Some(tag) {
      reveal(tag)
      self.driver.focus_id(tag.id()) |> ignore
    }
  }
  let move_by = (delta : Int32) => {
    () => {
      let all = source.peek()
      let focused = scene.focused_id()
      let at = all.search_by(t => {
        nodes.get(t.key) is Some(n) && n.id() == focused
      })
      if at is Some(i) {
        focus_tag(all[(i + delta + all.length()) % all.length()].key)
      }
    }
  }
  self.driver.on_keys(
    row,
    () => {
      [
        (@engine.chord_key(0U, @engine.vk_left), move_by(-1)),
        (@engine.chord_key(0U, @engine.vk_right), move_by(1)),
      ]
    },
    repeat=arrow_repeats,
  )
  |> ignore
  @signal.for_each_in(sc, row, () => source.get().map(t => t.key), (child, k) => {
    let mut last = ""
    let find = () => source.get().iter().find_first(t => t.key == k)
    let node = self.tag_box(
      child,
      part_key_at(key, 0x54414700UL, k),
      () => {
        // A tag on its way out keeps its text.
        if find() is Some(t) {
          last = t.label
        }
        last
      },
      tone,
      Some(() => {
        let all = source.peek()
        if all.search_by(t => t.key == k) is Some(i) {
          let near = match all.get(i + 1) {
            Some(t) => Some(t)
            None => all.get(i - 1)
          }
          if near is Some(t) {
            focus_tag(t.key)
          }
        }
        on_remove(k)
      }),
      () => find() is Some({ disabled: false, .. }),
      enabled,
      true,
    )
    nodes[k] = node
    child.on_cleanup(() => nodes.remove(k))
    // Tab can land on a tag that is only partly in view.
    let focused = self.driver.watch_focus(node)
    child.effect(() => if focused() { reveal(node) })
    node
  })
  // For the single Tab stop. A horizontal group would take Left and Right before the row's keys and
  // skip the tags that are scrolled out of view.
  roving_vertical(row) |> ignore
  row
}

///|
/// A searchable picker for several options. The caller owns the selected keys, in the order they
/// were picked, and `model`; `options` is a reactive read, and its keys must be non-zero, unique
/// and stable. `on_change` gets the next keys.
///
/// - The trigger shows the selected options as tags, each with a ×: the first `max_tags`, then
///   "+N". They stay in one row, which scrolls sideways.
/// - It opens as `combo_box` does and closes with Escape, Tab or a press outside. Return or a
///   click on an option adds or removes it and the popup stays open, keeping its query.
/// - "Select all" adds every enabled option that matches the query, "Clear" empties the selection.
///   On the trigger, primary+A and primary+Backspace do the same.
/// - Backspace on the trigger, or in the empty search field, removes the last option.
/// - A disabled option keeps its state: it cannot be picked, removed or cleared. Neither can a
///   selected key that no option has now: it stays in the value, unseen, and is not counted.
/// - AX: a combo box named `label` whose value lists the selected options.
///
/// Needs a layered root; without one the trigger is disabled. Returns the trigger.
pub fn Ui::multi_select(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  options : () -> Array[SelectOption],
  selected : () -> Array[UInt64],
  on_change : (Array[UInt64]) -> Unit,
  model : @signal.Signal[SelectModel],
  parts~ : SelectParts = SelectParts::new(),
  placeholder~ : String = "",
  search_label? : String,
  empty_label? : String,
  max_tags~ : Int32 = 3,
  enabled~ : () -> Bool = always,
  visible_rows~ : Int32 = 8,
  width~ : Float = 280.0,
) -> @signal.NodeHandle {
  let rows = visible_rows.max(1)
  let max_tags = max_tags.max(1)
  let graph = sc.graph()
  let source = sc.memo(() => options().copy())
  let option = (k : UInt64) => source.get().iter().find_first(o => o.key == k)
  let held = () => graph.untrack(selected)
  // Whether the user can take `k` out of the value. What has no option now cannot be seen, so it
  // must not go unnoticed either.
  let removable = (k : UInt64) => option(k) is Some({ disabled: false, .. })
  // The first enabled option of the value, for the popup to open at, or the key of no option.
  let seed = () => {
    selected()
    .iter()
    .find_first(removable)
    .unwrap_or_else(() => {
      for k = 0UL; option(k) is Some(_); k = k + 1UL {

      } nobreak {
        k
      }
    })
  }
  let send = (next : Array[UInt64]) => if next != held() { on_change(next) }
  let drop_key = (k : UInt64) => {
    if removable(k) {
      send(held().filter(x => x != k))
    }
  }
  let toggle = (k : UInt64) => {
    if held().contains(k) {
      drop_key(k)
    } else {
      send([..held(), k])
    }
  }
  let erase = () => {
    if held().rev_iter().find_first(removable) is Some(k) {
      drop_key(k)
    }
  }
  let clear = () => send(held().filter(k => !removable(k)))
  let select_all = (shown : Array[SelectOption]) => {
    let next = held().copy()
    for opt in shown {
      if !opt.disabled && !next.contains(opt.key) {
        next.push(opt.key)
      }
    }
    send(next)
  }
  let trigger = self.add_box(sc, parent, key)
  let update = (ev : SelectEvent, shown : Array[SelectOption], count : Int32) => {
    let before = model.peek()
    let (next, outcome) = select_update(
      before,
      ev,
      shown,
      graph.untrack(seed),
      visible_rows=count,
    )
    if outcome is Picked(k) {
      let active = shown.search_by(o => o.key == k).unwrap_or(before.active)
      model.set_if_changed({ ..before, active, }) |> ignore
      toggle(k)
    } else {
      model.set_if_changed(next) |> ignore
    }
  }
  let set_open = (want : Bool) => {
    update(if want { Open } else { Close }, source.peek(), rows)
  }
  let header = (
    s : @signal.Scope,
    row : @signal.NodeHandle,
    matches : () -> Array[SelectOption],
  ) => {
    let small = (l : @engine.LayoutStyle) => {
      ..l.with_h(Pt(combo_header_pt)),
      pad_l: 8.0,
      pad_r: 8.0,
    }
    self.button(
      s,
      row,
      part_key(key, 0x4D53414CUL),
      () => self.word(SelectAll, "Select all"),
      () => select_all(graph.untrack(matches)),
      enabled=() => {
        let keys = selected()
        matches().any(o => !o.disabled && !keys.contains(o.key))
      },
      focusable=false,
      variant=Ghost,
      layout=small,
    )
    |> ignore
    self.button(
      s,
      row,
      part_key(key, 0x4D53434CUL),
      () => self.word(Clear, "Clear"),
      clear,
      enabled=() => selected().any(removable),
      focusable=false,
      variant=Ghost,
      layout=small,
    )
    |> ignore
  }
  let layered = self.combo_layer(
    sc,
    trigger,
    key,
    label,
    search_label,
    empty_label,
    source,
    seed,
    model,
    update,
    rows,
    width,
    parts,
    enabled,
    Some({ is_selected: k => selected().contains(k), header, erase, }),
  )
  let enabled = () => layered && enabled()
  let open = () => model.get().open && enabled()
  sc.effect(() => if !enabled() && model.get().open { set_open(false) })
  trigger.bind_layout(() => {
    let m = self.metrics.get()
    {
      ..@engine.LayoutStyle::default()
      .with_w(Pt(width))
      .with_max_w(Pct(100.0))
      .with_h(Pt(m.control_h())),
      direction: Row,
      align_items: Center,
      flex_shrink: 0.0,
      gap: m.padding_pt,
      border_width: 1.0,
      pad_l: m.space(Xs),
      pad_r: m.space(Md),
    }
  })
  let style = () => self.palette.get().input_style(disabled=!enabled())
  trigger.bind_paint(() => Some(style().paint(self.metrics.get().radius(Md))))
  trigger.bind_style_deltas(() => style().deltas(2.0))
  trigger.bind_control_flags(() => control_flags(enabled(), 0U))
  // Keys without an option have no name to show; they stay in the value.
  let named = sc.memo(() => selected().filter(k => option(k) is Some(_)))
  if parts.before is Some(build) {
    build(sc, trigger)
  }
  let strip = self.add_box(sc, trigger, 0UL, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(0.0)),
    direction: Row,
    align_items: Center,
    flex_grow: 1.0,
    gap: 4.0,
    overflow: Clip,
  })
  @signal.show_in(sc, strip, () => named.get().is_empty(), child => {
    let text = self.new_text(
      child,
      0UL,
      () => placeholder,
      size=m => m.font_size_pt,
      color=p => if enabled() { p.text_muted } else { p.text_disabled },
      layout={ ..@engine.LayoutStyle::default(), margin_l: 8.0, },
    )
    self.driver.set_ax_hidden(text, true) |> ignore
    text
  })
  @signal.for_each_in(
    sc,
    strip,
    () => named.get().iter().take(max_tags).to_array(),
    (child, k) => {
      let mut last = ""
      self.tag_box(
        child,
        part_key_at(key, 0x54414700UL, k),
        () => {
          if option(k) is Some(o) {
            last = o.label
          }
          last
        },
        Neutral,
        Some(() => drop_key(k)),
        () => removable(k),
        enabled,
        false,
      )
    },
  )
  let more = () => named.get().length() - max_tags
  @signal.show_in(sc, strip, () => more() > 0, child => {
    let text = self.new_text(
      child,
      0UL,
      () => "+\{more()}",
      size=m => m.label_size_pt,
      color=p => if enabled() { p.text_muted } else { p.text_disabled },
      layout={ ..@engine.LayoutStyle::default(), flex_shrink: 0.0, },
    )
    self.driver.set_ax_hidden(text, true) |> ignore
    text
  })
  let clearing = self.clear_choice(sc, trigger, parts, enabled, () => {
    !selected().is_empty()
  })
  let arrow = self.add_text(
    sc,
    trigger,
    0UL,
    () => if open() { "▴" } else { "▾" },
    size=m => m.label_size_pt,
    color=p => if enabled() { p.text_muted } else { p.text_disabled },
    layout={ ..@engine.LayoutStyle::default(), flex_shrink: 0.0, },
  )
  self.driver.set_ax_hidden(arrow, true) |> ignore
  self.driver.on_action(trigger, () => set_open(!model.peek().open), keys=() => {
    let primary = self.driver.primary_mod()
    [
      (return_chord(), () => set_open(true)),
      (@engine.chord_key(0U, @engine.vk_up), () => set_open(true)),
      (@engine.chord_key(0U, @engine.vk_down), () => set_open(true)),
      (@engine.chord_key(0U, @engine.vk_backspace), erase),
      (@engine.chord_char(primary, 'a'), () => select_all(source.peek())),
      ..if parts.clear is None {
        [(@engine.chord_key(primary, @engine.vk_backspace), clear)]
      } else {
        clearing()
      },
    ]
  })
  |> ignore
  self.driver.on_ax_expand(trigger, set_open) |> ignore
  self.driver.set_ax_label(trigger, label) |> ignore
  sc.effect(() => {
    self.driver.set_ax_role(trigger, Some(ComboBox(open()))) |> ignore
    let names = named.get().map(k => option(k).map_or("", o => o.label))
    self.driver.set_ax_value(trigger, names.join(", ")) |> ignore
  })
  trigger
}
