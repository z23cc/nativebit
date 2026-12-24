///|
/// How many parts of a path, from the second one on, give way to a "more" button of width `more`,
/// so that the rest fits in `room` and no more than `limit` parts show. The first and the last part
/// always stay; `limit` counts them, and `0` is no limit.
pub fn breadcrumb_hidden(
  widths : Array[Float],
  room : Float,
  more : Float,
  limit : Int32,
) -> Int32 {
  let n = widths.length()
  let most = (n - 2).max(0)
  let least = if limit <= 0 {
    0
  } else {
    (n - limit.max(2)).clamp(min=0, max=most)
  }
  let mut used = widths.fold(init=Float::from_int(0), (sum, w) => sum + w)
  for i in 1..<=least {
    used = used - widths[i]
  }
  let mut hidden = least
  while hidden < most && used + (if hidden > 0 { more } else { 0.0 }) > room {
    hidden = hidden + 1
    used = used - widths[hidden]
  }
  hidden
}

///|
/// The path to what is shown, outermost first. The last item is the current page and not a link;
/// the others call `on_open` with their key, which is unique in the path. When the path is wider
/// than its parent, or has more than `limit` items, the ones after the first go into a menu, as many
/// as it takes, so the first and the last always stay. The menu needs a layered root.
///
/// Each link is a Tab stop, as links in text are; Space and Return open it. Focus on a link that
/// moves into the menu goes to the "more" button. A disabled item is a
/// plain name. AX reads a group of links named `label`; NBAX has no current state, so the name of
/// the last item says that it is the current page.
pub fn Ui::breadcrumb(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  items : () -> Array[Choice],
  on_open : (UInt64) -> Unit,
  label? : String,
  limit~ : Int32 = 0,
  enabled~ : () -> Bool = always,
  more_label? : String,
) -> @signal.NodeHandle {
  let fold = self.fold_row(sc, parent, key)
  let { node: root, row, room, .. } = fold
  self.driver.set_ax_role(root, Some(Group)) |> ignore
  self.bind_ax_label(sc, root, () => {
    label.unwrap_or_else(() => self.word(Breadcrumb, "Breadcrumb"))
  })
  let slot_keys = part_key(key, 0x42435349UL)
  let more_key = part_key(key, 0x42434D53UL)
  let widths : Map[UInt64, () -> Float] = Map([])
  // Counts the slots that came and went, which `widths` itself cannot tell its readers.
  let slots = sc.signal(0)
  let measure = (k : UInt64) => {
    slots.get() |> ignore
    match widths.get(k) {
      Some(width) => width()
      None => (0.0 : Float)
    }
  }
  let parts = () => items().map(item => measure(part_key(slot_keys, item.key)))
  fold.ask(() => parts().fold(init=Float::from_int(0), (sum, w) => sum + w))
  let hidden = sc.memo(() => {
    breadcrumb_hidden(
      parts(),
      // Half a point for the rounding of a width that is just what the row asked for.
      room().map(w => w + 0.5).unwrap_or(fold_lane_pt),
      measure(more_key),
      limit,
    )
  })
  let menu_rows = (_ : UInt64) => {
    let path = items()
    let out : Array[MenuItem] = []
    for i in 1..<=hidden.get() {
      if path.get(i) is Some(item) {
        out.push(
          menu_action(
            item.key,
            item.label,
            i.reinterpret_as_uint(),
            disabled=item.disabled,
          ),
        )
      }
    }
    out
  }
  let model = sc.signal(MenuModel::closed())
  // Where focus goes from a link that folds: into the slot of the "more" button, once it is made.
  let mut more = row
  let natural = {
    ..@engine.LayoutStyle::default(),
    direction: Row,
    flex_shrink: 0.0,
  }
  @signal.for_each_in(
    sc,
    row,
    () => {
      let out : Array[UInt64] = []
      for i, item in items() {
        out.push(part_key(slot_keys, item.key))
        if i == 0 {
          out.push(more_key)
        }
      }
      out
    },
    (s, k) => {
      let index = s.memo(() => {
        items()
        .search_by(item => part_key(slot_keys, item.key) == k)
        .unwrap_or(-1)
      })
      let folded = k == more_key
      let slot = self.fold_slot(s, k, () => {
        if folded {
          hidden.get() > 0
        } else {
          index.get() < 1 || index.get() > hidden.get()
        }
      })
      widths[k] = slot.width
      slots.update(n => n + 1)
      s.on_cleanup(() => {
        widths.remove(k)
        if !sc.is_disposed() {
          slots.update(n => n + 1)
        }
      })
      if folded {
        self.breadcrumb_mark(s, slot.content)
        self.menu_button_glyph(
          s,
          slot,
          part_key(key, 0x42434D42UL),
          () => {
            more_label.unwrap_or_else(() => {
              self.word(HiddenPath, "Hidden parts of the path")
            })
          },
          part_key(key, 0x42434D4EUL),
          model,
          menu_rows,
          i => {
            if items().get(i.reinterpret_as_int()) is Some(item) {
              on_open(item.key)
            }
          },
          enabled,
          () => hidden.get() > 0,
          () => row,
        )
        more = slot.content
        return slot.node
      }
      let focus = self.driver.watch_focus(slot.content)
      s.effect(() => {
        if index.get() >= 1 && index.get() <= hidden.get() && focus() {
          self.focus_soon(more)
        }
      })
      let item = () => items().get(index.get())
      let name = () => item().map(item => item.label).unwrap_or("")
      let link = s.memo(() => {
        index.get() < items().length() - 1 &&
        enabled() &&
        item() is Some({ disabled: false, .. })
      })
      let current = s.memo(() => index.get() == items().length() - 1)
      @signal.show_in(s, slot.content, () => index.get() > 0, ms => {
        let host = self.new_box(ms, 0UL, layout=natural)
        self.breadcrumb_mark(ms, host)
        host
      })
      @signal.show_in(s, slot.content, () => link.get(), ls => {
        let host = self.new_box(ls, 0UL, layout=natural)
        let node = self.glyph_button(
          ls,
          host,
          part_key(k, 0x4C494E4BUL),
          name,
          name,
          () => if item() is Some(item) { on_open(item.key) },
          size=m => Float::from_double(m.row_h_pt),
        )
        self.driver.set_ax_role(node, Some(Link)) |> ignore
        host
      })
      @signal.show_in(s, slot.content, () => !link.get(), ts => {
        let host = self.new_box(ts, 0UL)
        host.bind_layout(() => {
          let m = self.metrics.get()
          {
            ..@engine.LayoutStyle::default().with_h(
              Pt(Float::from_double(m.row_h_pt)),
            ),
            direction: Row,
            align_items: Center,
            flex_shrink: 0.0,
            pad_l: m.space(Xs),
            pad_r: m.space(Xs),
          }
        })
        let text = self.add_text(
          ts,
          host,
          part_key(k, 0x54455854UL),
          name,
          size=m => m.font_size_pt,
          color=p => {
            if !enabled() {
              p.text_disabled
            } else if current.get() {
              p.text_primary
            } else {
              p.text_muted
            }
          },
        )
        ts.effect(() => {
          self.driver.set_ax_role(
            text,
            Some(if current.get() { CurrentText(Page) } else { StaticText }),
          )
          |> ignore
        })
        self.bind_ax_label(ts, text, () => {
          if current.get() {
            self.word(CurrentPage(name()), "\{name()}, current page")
          } else {
            name()
          }
        })
        host
      })
      slot.node
    },
  )
  root
}

///|
fn Ui::breadcrumb_mark(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
) -> Unit {
  let mark = self.add_text(
    sc,
    parent,
    0UL,
    () => "›",
    size=m => m.font_size_pt,
    color=p => p.text_muted,
  )
  self.driver.set_ax_hidden(mark, true) |> ignore
}
