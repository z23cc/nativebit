///|
/// One place of a page row: a page, counted from 1, or a gap that stands for the pages between
/// its neighbours.
#derive(Eq, Debug)
pub(all) enum PageItem {
  Page(Int32)
  Gap
}

///|
/// What a page row shows for `page` of `total`: the first and last page, `siblings` pages on each
/// side of the current one, and a gap for every run of two or more hidden pages. A long row has
/// the same number of places on every page, so buttons do not move under the pointer. `page` is
/// clamped to the pages there are; no pages give an empty row.
pub fn pagination_items(
  page : Int32,
  total : Int32,
  siblings~ : Int32 = 1,
) -> Array[PageItem] {
  guard total > 0 else { return [] }
  let siblings = siblings.clamp(min=0, max=total)
  let page = page.clamp(min=1, max=total)
  let places = siblings * 2 + 5
  if total <= places {
    return Array::makei(total, i => Page(i + 1))
  }
  let start = (page - siblings).min(total - siblings * 2 - 2).max(3)
  let end = (page + siblings).max(siblings * 2 + 3).min(total - 2)
  let out : Array[PageItem] = [Page(1)]
  out.push(if start > 3 { Gap } else { Page(2) })
  for p in start..<=end {
    out.push(Page(p))
  }
  out.push(if end < total - 2 { Gap } else { Page(total - 1) })
  out.push(Page(total))
  out
}

///|
/// Moves through the pages of a list. The caller owns `page`, counted from 1; `on_change` gets
/// the page asked for, never the current one. Where the row of pages does not fit it becomes
/// "3 / 20" between previous and next.
///
/// The row is one Tab stop, entered on the current page: Left, Right, Home and End move focus and
/// Space or Return goes to the page. At either end the arrow button is disabled, and focus that was
/// on it moves to the current page; focus on a page button that goes moves there too, or to an
/// arrow in the short row. NBAX has no current state, so the name of the current page
/// says it.
pub fn Ui::pagination(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  page : () -> Int32,
  total : () -> Int32,
  on_change : (Int32) -> Unit,
  siblings~ : Int32 = 1,
  enabled~ : () -> Bool = always,
) -> @signal.NodeHandle {
  let current = sc.memo(() => page().clamp(min=1, max=total().max(1)))
  let count = sc.memo(() => total().max(0))
  let go = (to : Int32) => {
    if to >= 1 && to <= count.peek() && to != current.peek() {
      on_change(to)
    }
  }
  let gap = (m : Metrics) => m.space(Xs) * 0.5
  let fold = self.fold_row(sc, parent, key, gap~)
  let { node: root, row, room, .. } = fold
  self.driver.set_ax_role(root, Some(Group)) |> ignore
  self.driver.set_ax_label(root, label) |> ignore
  roving_horizontal(row) |> ignore
  let items = sc.memo(() => {
    pagination_items(current.get(), count.get(), siblings~)
  })
  // Digits are never wider than 0.7 em, so the row is known to fit before it is built.
  let need = (m : Metrics) => {
    let mut w = m.control_h() * 2.0 + gap(m) * 2.0
    for item in items.get() {
      let text = match item {
        Page(p) => p.to_string().length()
        Gap => 1
      }
      let digits = Float::from_int(text) * m.font_size_pt * 0.7 +
        m.space(Xs) * 2.0
      w = w + digits.max(m.control_h()) + gap(m)
    }
    w
  }
  fold.ask(() => need(self.metrics.get()))
  let short = sc.memo(() => {
    // Half a point for the rounding of a width that is just what the row asked for.
    room() is Some(w) && w + 0.5 < need(self.metrics.get())
  })
  let previous = self.glyph_button(
    sc,
    row,
    part_key(key, 0x50474246UL),
    () => "‹",
    () => self.word(PreviousPage, "Previous page"),
    () => go(current.peek() - 1),
    enabled=() => enabled() && current.get() > 1,
  )
  let pages : Map[UInt64, @signal.NodeHandle] = Map([])
  let page_keys = part_key(key, 0x50474B45UL)
  let gap_keys = part_key(key, 0x50474741UL)
  let page_key = (p : Int32) => part_key(page_keys, p.to_uint64())
  let gap_key = (i : Int32) => part_key(gap_keys, i.to_uint64())
  @signal.for_each_in(
    sc,
    row,
    () => {
      if short.get() {
        return [part_key(key, 0x50475348UL)]
      }
      let out : Array[UInt64] = []
      for i, item in items.get() {
        out.push(
          match item {
            Page(p) => page_key(p)
            Gap => gap_key(i)
          },
        )
      }
      out
    },
    (s, k) => {
      let host = self.new_box(s, k)
      host.bind_layout(() => {
        let m = self.metrics.get()
        {
          ..@engine.LayoutStyle::default().with_min_w(Pt(m.control_h())),
          direction: Row,
          align_items: Center,
          justify_content: Center,
          flex_shrink: 0.0,
        }
      })
      let mut number = 0
      if !short.peek() {
        for item in items.peek() {
          if item is Page(p) && page_key(p) == k {
            number = p
          }
        }
      }
      if number > 0 {
        let here = () => current.get() == number
        pages[k] = self.glyph_button(
          s,
          host,
          part_key(k, 0x42544EUL),
          () => number.to_string(),
          () => {
            if here() {
              self.word(
                CurrentPageNumber(number),
                "Page \{number}, current page",
              )
            } else {
              self.word(Page(number), "Page \{number}")
            }
          },
          () => go(number),
          enabled~,
          lit=here,
          flags=() => if here() { @engine.ctrl_roving_selected } else { 0U },
        )
        let button = pages[k]
        s.effect(() => {
          self.driver.set_ax_role(
            button,
            Some(if here() { CurrentButton(Page) } else { Button }),
          )
          |> ignore
        })
        s.on_cleanup(() => pages.remove(k))
      } else {
        let compact = short.peek()
        let text = self.add_text(
          s,
          host,
          part_key(k, 0x545854UL),
          () => {
            if compact {
              "\{current.get().min(count.get())} / \{count.get()}"
            } else {
              "…"
            }
          },
          size=m => m.font_size_pt,
          color=p => if enabled() { p.text_muted } else { p.text_disabled },
        )
        if compact {
          self.driver.set_ax_role(text, Some(CurrentText(Page))) |> ignore
          // Without pages there is none to name.
          s.effect(() => {
            self.driver.set_ax_hidden(text, count.get() == 0) |> ignore
          })
          self.bind_ax_label(s, text, () => {
            self.word(
              PagePosition(current.get(), count.get()),
              "Page \{current.get()} of \{count.get()}",
            )
          })
        } else {
          self.driver.set_ax_hidden(text, true) |> ignore
        }
      }
      host
    },
  )
  let next = self.glyph_button(
    sc,
    row,
    part_key(key, 0x50474657UL),
    () => "›",
    () => self.word(NextPage, "Next page"),
    () => go(current.peek() + 1),
    enabled=() => enabled() && current.get() < count.get(),
  )
  let previous_focus = self.driver.watch_focus(previous)
  let next_focus = self.driver.watch_focus(next)
  sc.effect(() => {
    // The arrow a press just disabled would drop focus with it.
    let at_start = current.get() <= 1
    let at_end = current.get() >= count.get()
    let lost = (at_start && previous_focus()) || (at_end && next_focus())
    guard lost && enabled() else { return }
    let to = match pages.get(page_key(current.get())) {
      Some(node) => node
      None => if at_start { next } else { previous }
    }
    self.focus_soon(to)
  })
  // A page button that had focus goes when the row turns short or the pages change.
  let within = self.driver.watch_focus(row)
  let scene = self.scene()
  let settle = self.driver.timer(sc, () => {
    guard enabled() && !scene.is_valid(scene.focused_id()) else { return }
    let to = match pages.get(page_key(current.peek())) {
      Some(node) => node
      None => if current.peek() < count.peek() { next } else { previous }
    }
    self.driver.focus_id(to.id()) |> ignore
  })
  sc.effect(() => {
    short.get() |> ignore
    items.get() |> ignore
    if sc.graph().untrack(within) {
      settle.start(0)
    }
  })
  root
}
