///|
priv enum GridBand {
  Group(Int32)
  Heading
  Filter(@signal.Signal[Map[UInt64, String]])
  Record(
    Int32,
    RowState,
    (@signal.Scope, @signal.NodeHandle, Int32, Int32, RowState) -> Unit,
  )
  Summary((UInt64) -> String)
}

///|
fn GridView::bind_col_actions(
  self : GridView,
  ui : Ui,
  cell : @signal.NodeHandle,
  click : (() -> Unit)?,
  step : (Int32) -> Unit,
  drop : (Int32) -> Unit,
) -> Unit {
  let (f, sc, can_move) = (self.features, self.scope, self.on_toggle is None)
  let keys = () => {
    let ks = click.map_or([], fn_ => [(return_chord(), fn_)])
    if can_move {
      let ka = @engine.chord_key(
        @engine.mod_alt,
        ui.inline_arrow(sc, false, false),
      )
      let kb = @engine.chord_key(
        @engine.mod_alt,
        ui.inline_arrow(sc, true, false),
      )
      ks.push((ka, () => step(-1)))
      ks.push((kb, () => step(1)))
    }
    ks
  }
  match click {
    Some(fn_) => ui.driver.on_action(cell, fn_, keys~) |> ignore
    None => ui.driver.on_keys(cell, keys) |> ignore
  }
  guard can_move else { return }
  let _ = ui.driver.on_drag(cell, e => {
    guard e.phase is Up &&
      (f.enabled)() &&
      (e.x - e.start_x).abs() > 4.0 &&
      ui.scene().abs_rect(self.scroll.node.id()) is Some(r) &&
      e.window_y >= r.y - 8.0 &&
      e.window_y <= r.y + r.h + 8.0 else {
      return
    }
    let dx = (e.window_x - r.x).to_double()
    let sx = (self.inline_sx)()
    let vw = self.layout.width.get().to_double()
    if self.plan.hit_x(dx, sx, vw, ui.driver.direction(sc)) is Some(t) {
      drop(t)
    }
  })
}

///|
fn GridView::band(
  self : GridView,
  ui : Ui,
  sc : @signal.Scope,
  row : @signal.NodeHandle,
  band : GridBand,
  key : UInt64,
) -> Unit {
  let f = self.features
  let is_rec = band is Record(_, _, _)
  let def = @engine.LayoutStyle::default()
  let elev = () => {
    let bg = ui.palette.get().bg_elevated
    Some({ ..@engine.PaintStyle::default(), bg, })
  }
  let add_cap = (cs, cell, lbl) => {
    let lay = { ..def.with_w(Pt(0.0)), flex_grow: 1.0, overflow: Clip, }
    let cap = ui.add_text(
      cs,
      cell,
      0UL,
      lbl,
      size=m => m.label_size_pt,
      color=p => p.text_primary,
      layout=lay,
    )
    ui.driver.set_ax_hidden(cap, true) |> ignore
  }
  let add_rule = (s, parent, mix) => {
    let paint = (p : Palette) => {
      ..@engine.PaintStyle::default(),
      bg: mix_code(p.border, p.text_muted, mix),
    }
    let r = ui.surface(s, parent, paint~)
    ui.driver.set_ax_hidden(r, true) |> ignore
    r
  }
  if !is_rec {
    row.bind_layout(() => {
      let h0 = Float::from_double(ui.metrics.get().row_h_pt)
      let h = if band is Filter(_) { h0 + 8.0 } else { h0 }
      let w = Float::from_double(self.plan.geom.get().sheet_w)
      { ..def.with_h(Pt(h)).with_w(Pt(w)), direction: Row, flex_shrink: 0.0, }
    })
    row.bind_paint(elev)
  }
  // Pinned zones sit above the free window (`z=1`). Local offsets inside each zone
  // are measured from the zone's start so wide sheets keep sub-pixel precision.
  for zi, zone in ([Left, Free, Right] : Array[GridPin]) {
    let zbox = ui.add_box(sc, row, 0UL)
    if !is_rec && !(zone is Free) {
      zbox.bind_paint(elev)
    }
    zbox.bind_layout(() => {
      let (g, dir) = (self.plan.geom.get(), ui.driver.direction(sc))
      if zone is Free {
        let (a, b) = self.win.get()
        let x0 = Float::from_double(g.offsets[a])
        let w = Float::from_double(g.offsets[b] - g.offsets[a])
        let st = def.with_h(Pct(100.0)).with_w(Pt(w))
        let st = st.with_inline(dir, margin_start=x0, margin_end=-x0 - w)
        return { ..st, direction: Row, flex_shrink: 0.0, }
      }
      let w = if zone is Left { g.left_w } else { g.right_w }
      let mut x = 0.0
      if w > 0.0 {
        let (sx, vw) = ((self.inline_sx)(), self.layout.width.get().to_double())
        let (isx, vwd, _) = g.inline_view(sx, vw)
        x = if zone is Left { isx } else { isx + vwd - w }
      }
      let (wf, xf) = (Float::from_double(w), Float::from_double(x))
      let abs = def
        .with_h(Pct(100.0))
        .with_w(Pt(wf))
        .with_absolute(start=Pt(xf), top=Pt(0.0), z=1)
      { ..abs, direction: Row, }
    })
    if band is Group(level) {
      let run_keys = () => {
        let ord = self.plan.order.get()
        guard level < ord.runs.length() else { return [] }
        let (a, b) = if zone is Free { self.win.get() } else { (0, 0) }
        let ok = (r : GroupRun) => {
          r.zone == zone && (!(zone is Free) || (r.end > a && r.start < b))
        }
        ord.runs[level].filter(ok).map(r => r.key)
      }
      @signal.for_each_in(sc, zbox, run_keys, (cs, rkey) => {
        let find_run = () => {
          let ord = self.plan.order.get()
          guard level < ord.runs.length() else { return None }
          ord.runs[level]
          .search_by(r => r.key == rkey)
          .map(i => ord.runs[level][i])
        }
        let cols_p = self.plan.order.peek().cols
        let fid = find_run().map_or(0UL, r => cols_p[r.start].id)
        let cell = ui.new_box(cs, data_grid_group_key(key, level, fid))
        cell.bind_layout(() => {
          guard find_run() is Some(r) else { return def.with_w(Pt(0.0)) }
          let (ord, g, (a, b)) = (
            self.plan.order.get(),
            self.plan.geom.get(),
            self.win.get(),
          )
          let dir = ui.driver.direction(sc)
          let za = [0, a, ord.right_start][zi]
          let sa = if zone is Free { r.start.max(a) } else { r.start }
          let sb = if zone is Free { r.end.min(b) } else { r.end }
          let rx0 = Float::from_double(g.offsets[sa] - g.offsets[za])
          let w = (Float::from_double(g.offsets[sb] - g.offsets[za]) - rx0).max(
            0.0,
          )
          let mut sticky : Float = 0.0
          if zone is Free {
            let (isx, _, _) = g.inline_view(
              (self.inline_sx)(),
              self.layout.width.get().to_double(),
            )
            sticky = Float::from_double(
              (isx + g.left_w - g.offsets[sa]).clamp(
                min=0.0,
                max=(w.to_double() - 32.0).max(0.0),
              ),
            )
          }
          let st = def.with_h(Pct(100.0)).with_w(Pt(w))
          let st = st.with_inline(
            dir,
            margin_start=rx0,
            margin_end=-rx0 - w,
            pad_start=6.0 + sticky,
            pad_end=6.0,
          )
          {
            ..st,
            direction: Row,
            align_items: Center,
            flex_shrink: 0.0,
            overflow: Clip,
          }
        })
        add_cap(cs, cell, () => find_run().map_or("", r => r.title))
        let bar = add_rule(cs, cell, 42)
        bar.bind_layout(() => {
          guard find_run() is Some(r) else { return def.with_h(Pt(0.0)) }
          let (a, b) = self.win.get()
          let free = zone is Free
          let gs : Float = if !free || r.start >= a { 5.0 } else { 0.0 }
          let ge : Float = if !free || r.end <= b { 5.0 } else { 0.0 }
          let h = def.with_h(Pt(1.5))
          h.with_absolute(start=Pt(gs), end=Pt(ge), bottom=Pt(2.0), z=1)
        })
        cell.bind_control_flags(() => control_flags((f.enabled)(), 0U))
        cs.effect(() => {
          if find_run() is Some(r) &&
            @signal.AxCell::new(level + 1, r.start + 1, columns=r.end - r.start)
            is Some(ac) {
            ui.driver.set_ax_label(cell, r.title) |> ignore
            ui.driver.set_ax_role(cell, Some(ColumnHeader(ac, Unsorted)))
            |> ignore
          }
        })
        let move_to = (t : Int32) => {
          if (f.enabled)() && find_run() is Some(r) {
            f.move_span(self.plan.order.peek(), r.start, r.end, t, level)
          }
        }
        let step = (d : Int32) => {
          if find_run() is Some(r) {
            move_to(if d < 0 { r.start - 1 } else { r.end })
          }
        }
        self.bind_col_actions(ui, cell, None, step, move_to)
        cell
      })
      continue
    }
    let ids = self.zone_ids[zi]
    @signal.for_each_in(sc, zbox, () => ids.get(), (cs, id) => {
      let source = self.plan.source_by_id[id]
      let col = self.layout.columns[source]
      let cell = ui.new_box(
        cs,
        if band is Heading {
          data_grid_header_key(key, id)
        } else {
          0UL
        },
      )
      let index = () => self.plan.order.get().by_id.get(id).unwrap_or(-1)
      let has_res = band is Heading &&
        self.layout.resize is Some(_) &&
        col.width_pt > 0.0
      cell.bind_layout(() => {
        let i = index()
        guard i >= 0 else { return def.with_w(Pt(0.0)) }
        let za = [0, self.win.get().0, self.plan.order.get().right_start][zi]
        let w = self.plan.geom.get().local_w(za, i)
        let flt = band is Filter(_)
        let (ps, pv) : (Float, Float) = if flt {
          (3.0, 2.0)
        } else {
          (6.0, 0.0)
        }
        let pe : Float = if has_res { 0.0 } else { ps }
        let st = def
          .with_h(Pct(100.0))
          .with_w(Pt(w))
          .with_inline(ui.driver.direction(sc), pad_start=ps, pad_end=pe)
        {
          ..st,
          pad_t: pv,
          pad_b: pv,
          overflow: Clip,
          flex_shrink: 0.0,
          direction: Row,
          align_items: Center,
        }
      })
      let selected = () => {
        guard band is Record(n, _, _) && f.range.get() is Some(r) else {
          return false
        }
        let i = index()
        n >= r.row.min(r.end_row) &&
        n <= r.row.max(r.end_row) &&
        i >= r.col.min(r.end_col) &&
        i <= r.col.max(r.end_col)
      }
      cs.effect(() => {
        let i = index()
        guard i >= 0 else { return }
        let (lvls, hrows) = (self.plan.order.get().levels, self.head_rows())
        if band is Heading {
          let sorts = f.sorts.get()
          return ui.ax_column_at(
            cell,
            col,
            lvls + 1,
            i,
            sorts.search_by(x => x.column == id).map(j => sorts[j].dir),
          )
        }
        let (r1, sel) = match band {
          Filter(_) => (lvls + 2, false)
          Record(n, _, _) => (n + hrows + 1, selected())
          Summary(_) => ((self.total)().max(0) + hrows + 1, false)
          _ => return
        }
        if @signal.AxCell::new(r1, i + 1) is Some(ac) {
          ui.driver.set_ax_role(cell, Some(Cell(ac, sel))) |> ignore
        }
      })
      cell.bind_paint(() => {
        // Unpinned cells share the row background. Only pinned cells
        // need an opaque surface over scrolling siblings.
        if is_rec && !selected() && zone is Free {
          return None
        }
        let p = ui.palette.get()
        let bg = match band {
          Record(_, _, _) if selected() => p.bg_selected
          Record(_, s, _) if (s.active)() => p.bg_hover
          Record(_, _, _) => p.bg_surface
          _ => p.bg_elevated
        }
        Some({ ..@engine.PaintStyle::default(), bg, })
      })
      match band {
        Group(_) => ()
        Heading => {
          ui.driver.set_ax_label(cell, col.title) |> ignore
          add_cap(cs, cell, () => {
            let sorts = f.sorts.get()
            match sorts.search_by(s => s.column == id) {
              Some(i) => {
                let mark = if sorts[i].dir == Ascending {
                  " ↑"
                } else {
                  " ↓"
                }
                col.title +
                mark +
                (if self.on_toggle is Some(_) {
                  ""
                } else {
                  (i + 1).to_string()
                })
              }
              None => col.title
            }
          })
          cell.bind_control_flags(() => control_flags((f.enabled)(), 0U))
          let sort = () => {
            guard col.sortable && (f.enabled)() else { return }
            if self.on_toggle is Some(cb) {
              return cb(id)
            }
            let sorts = f.sorts.peek().copy()
            match sorts.search_by(s => s.column == id) {
              Some(i) if sorts[i].dir == Ascending =>
                sorts[i] = { column: id, dir: Descending, }
              Some(i) => sorts.remove(i) |> ignore
              None => sorts.push({ column: id, dir: Ascending, })
            }
            f.sorts.set(sorts)
          }
          let move_leaf = (target : Int32) => {
            let ord = self.plan.order.peek()
            guard (f.enabled)() && ord.by_id.get(id) is Some(cur) else {
              return
            }
            let depth = ord.paths[cur].length()
            if depth > 0 {
              f.move_span(ord, cur, cur + 1, target, depth)
            } else if target >= 0 && target < ord.cols.length() {
              f.reorder(id, ord.cols[target].id)
            }
          }
          self.bind_col_actions(
            ui,
            cell,
            Some(sort),
            d => move_leaf(index() + d),
            move_leaf,
          )
          if self.layout.resize is Some(resize) && col.width_pt > 0.0 {
            let cur_w = () => {
              let i = index()
              guard i >= 0 else { return col.width_pt }
              self.plan.geom.get().widths[i]
            }
            ui.grid_resize_handle(cs, cell, key, col, resize, cur_w, f.enabled)
          }
        }
        Filter(fmap) => {
          let buf = @signal.TextBuffer::new(
            cs,
            initial=fmap.peek().get(id).unwrap_or(""),
            submit_composition=true,
          )
          cs.effect(() => {
            let ext = fmap.get().get(id).unwrap_or("")
            if !buf.is_composing() && buf.text() != ext {
              buf.set_text(ext) |> ignore
            }
          })
          cs.effect(() => {
            let txt = buf.display()
            if !buf.is_composing() && txt != fmap.peek().get(id).unwrap_or("") {
              let next = fmap.peek().copy()
              if txt.is_empty() {
                next.remove(id)
              } else {
                next[id] = txt
              }
              fmap.set(next)
            }
          })
          let fkey = data_grid_mix(data_grid_mix(key, 0x4447464C54520000UL), id)
          let input = ui.text_input(
            cs,
            cell,
            fkey,
            buf,
            label=col.title,
            show_label=false,
            enabled=f.enabled,
            input_h=30.0,
            layout=l => l.with_w(Pct(100.0)),
          )
          ui.placeholder(cs, input, () => ui.word(Search, "Search"))
          let frect = ui.driver.watch_layout(input)
          cs.effect(() => {
            if self.filter_focus.get() == Some(id) {
              let _ = frect()
              if ui.driver.focus_id(input.id()) {
                self.filter_focus.set(None)
              }
            }
          })
          let step_f = (d : Int32) => {
            let (ord, next) = (self.plan.order.peek(), index() + d)
            if next >= 0 && next < ord.cols.length() {
              self.reveal_col(next)
              self.filter_focus.set(Some(ord.cols[next].id))
            } else if d > 0 {
              self.focus_body(ui)
            }
          }
          let clear = () => {
            if !buf.text().is_empty() {
              ignore(buf.set_text(""))
            } else {
              self.focus_body(ui)
            }
          }
          let tab = @engine.normalize_chord(@engine.vk_tab, 0U, "")
          let stab = @engine.normalize_chord(
            @engine.vk_tab, @engine.mod_shift, "",
          )
          let _ = ui.driver.on_keys(input, () => {
            [
              (tab, () => step_f(1)),
              (stab, () => step_f(-1)),
              (return_chord(), () => self.focus_body(ui)),
              (@engine.chord_key(0U, @engine.vk_escape), clear),
            ]
          })
        }
        Summary(get) =>
          ui.text(cs, cell, () => get(id), size=12.0, color=p => p.text_primary)
          |> ignore
        Record(n, state, render) => {
          if f.commit is None && f.group is None {
            render(cs, cell, n, source, { ..state, selected, })
          } else {
            let editing = () => {
              self.edit.get() is Some(e) &&
              e.id == id &&
              n < (self.total)() &&
              (self.row_key)(n) == e.key
            }
            let grouped = () => {
              f.group is Some(group) &&
              n < (self.total)() &&
              group(n) is Some(_)
            }
            let build = (s : @signal.Scope) => {
              let box = ui.new_box(s, 0UL)
              box.bind_layout(() => {
                ..def.with_w(Pct(100.0)).with_h(Pct(100.0)),
                direction: Row,
                align_items: Center,
              })
              box
            }
            @signal.show_in(cs, cell, () => !editing() && !grouped(), s => {
              let box = build(s)
              render(s, box, n, source, { ..state, selected, })
              box
            })
            @signal.show_in(cs, cell, () => grouped() && index() == 0, s => {
              let box = build(s)
              let info = () => {
                match f.group {
                  Some(g) if n < (self.total)() => g(n).unwrap_or(("", false))
                  _ => ("", false)
                }
              }
              let _ = ui.disclosure_header(
                s,
                box,
                ui.next_key(),
                () => info().0,
                () => info().1,
                _ => (f.toggle)(n),
                f.enabled,
                embedded=true,
              )
              box
            })
            @signal.show_in(cs, cell, editing, s => {
              let box = ui.new_box(s, 0UL)
              box.bind_layout(() => {
                ..def.with_w(Pct(100.0)).with_h(Pct(100.0)),
                direction: Column,
              })
              self.editor(ui, s, box, col.title)
              box
            })
          }
          if self.on_toggle is None {
            let _ = ui.driver.on_action(cell, () => {
              if (f.enabled)() && n < (self.total)() {
                self.visit(ui, n, index(), false)
              }
            })
          }
        }
      }
      cell
    })
  }
  for is_left in [true, false] {
    let edge = add_rule(sc, row, 35)
    edge.bind_layout(() => {
      let g = self.plan.geom.get()
      let (sx, vw) = ((self.inline_sx)(), self.layout.width.get().to_double())
      let (isx, vwd, max_x) = g.inline_view(sx, vw)
      let ok_l = is_left && g.left_w > 0.0 && isx > 0.5
      let ok_r = !is_left && g.right_w > 0.0 && isx + 0.5 < max_x
      let show = g.total_w > g.left_w + g.right_w + 0.5 && (ok_l || ok_r)
      let dx = if is_left {
        isx + g.left_w - 1.0
      } else {
        isx + vwd - g.right_w
      }
      let w : Float = if show { 1.0 } else { 0.0 }
      let st = def.with_w(Pt(w)).with_h(Pct(100.0))
      st.with_absolute(start=Pt(Float::from_double(dx)), top=Pt(0.0), z=2)
    })
  }
}
