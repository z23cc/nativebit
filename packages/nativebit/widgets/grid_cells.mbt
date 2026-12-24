///|
priv enum GridBand {
  Heading
  Record(
    Int32,
    RowState,
    (@signal.Scope, @signal.NodeHandle, Int32, Int32, RowState) -> Unit,
  )
  Summary((UInt64) -> String)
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
  let bounds : Map[UInt64, @signal.NodeHandle] = Map([])
  let order = () => self.order.get()
  if !(band is Record(_, _, _)) {
    row.bind_layout(() => {
      ..@engine.LayoutStyle::default()
      .with_h(Pt(Float::from_double(ui.metrics.get().row_h_pt)))
      .with_w(Pt(self.width.get())),
      direction: Row,
      flex_shrink: 0.0,
    })
  }
  // Paint pinned cells last. Compensated margins keep each cell's origin
  // relative to the sheet, independent of its paint order.
  @signal.for_each_in(
    sc,
    row,
    () => {
      let ids = []
      for pinned in [false, true] {
        for c in order() {
          if (c.pin != Free) == pinned {
            ids.push(c.id)
          }
        }
      }
      ids
    },
    (cs, id) => {
      let source = self.layout.columns.search_by(c => c.id == id).unwrap()
      let col = self.layout.columns[source]
      let cell = ui.new_box(
        cs,
        if band is Heading {
          data_grid_header_key(key, id)
        } else {
          0UL
        },
      )
      let index = () => order().search_by(c => c.id == id).unwrap_or(-1)
      cell.bind_layout(() => {
        let i = index()
        guard i >= 0 else {
          return @engine.LayoutStyle::default().with_w(Pt(0.0))
        }
        let widths = self.widths.get()
        let mut x : Float = 0.0
        for j in 0..<i {
          x += widths[j]
        }
        match order()[i].pin {
          Free => ()
          Left => x += Float::from_double(self.scroll.offset().0)
          Right =>
            x += Float::from_double(self.scroll.offset().0) +
              self.layout.width.get() -
              self.width.get()
        }
        let w = widths[i]
        {
          ..@engine.LayoutStyle::default()
          .with_h(Pct(100.0))
          .with_w(Pt(w))
          .with_inline(
            ui.driver.direction(sc),
            margin_start=x,
            margin_end=-x - w,
          ),
          overflow: Clip,
          flex_shrink: 0.0,
          pad_l: 6.0,
          pad_r: 6.0,
          direction: Row,
          align_items: Center,
        }
      })
      let selected = () => {
        if band is Record(n, _, _) && f.range.get() is Some(r) {
          let i = index()
          n >= r.row.min(r.end_row) &&
          n <= r.row.max(r.end_row) &&
          i >= r.col.min(r.end_col) &&
          i <= r.col.max(r.end_col)
        } else {
          false
        }
      }
      cs.effect(() => {
        let i = index()
        guard i >= 0 else { return }
        match band {
          Heading => {
            let sorts = f.sorts.get()
            ui.ax_column(
              cell,
              col,
              i,
              sorts.search_by(x => x.column == id).map(j => sorts[j].dir),
            )
          }
          Record(n, _, _) =>
            ui.driver.set_ax_role(
              cell,
              Some(Cell(@signal.AxCell::new(n + 2, i + 1).unwrap(), selected())),
            )
            |> ignore
          Summary(_) =>
            ui.driver.set_ax_role(
              cell,
              Some(
                Cell(
                  @signal.AxCell::new((self.total)().max(0) + 2, i + 1).unwrap(),
                  false,
                ),
              ),
            )
            |> ignore
        }
      })
      cell.bind_paint(() => {
        // Unpinned cells share the row background. Only pinned cells
        // need an opaque surface over scrolling siblings.
        if band is Record(_, _, _) && !selected() {
          let i = index()
          if i < 0 || order()[i].pin == Free {
            return None
          }
        }
        let p = ui.palette.get()
        Some({
          ..@engine.PaintStyle::default(),
          bg: if selected() {
            p.bg_selected
          } else if band is Record(_, s, _) {
            if (s.active)() {
              p.bg_hover
            } else {
              p.bg_surface
            }
          } else {
            p.bg_elevated
          },
        })
      })
      match band {
        Heading => {
          let label = () => {
            let sorts = f.sorts.get()
            if sorts.search_by(s => s.column == id) is Some(i) {
              col.title +
              (if sorts[i].dir == Ascending { " ↑" } else { " ↓" }) +
              (i + 1).to_string()
            } else {
              col.title
            }
          }
          ui.driver.set_ax_label(cell, col.title) |> ignore
          let caption = ui.add_text(
            cs,
            cell,
            0UL,
            label,
            size=m => m.label_size_pt,
            color=p => p.text_primary,
            layout={
              ..@engine.LayoutStyle::default().with_w(Pt(0.0)),
              flex_grow: 1.0,
              overflow: Clip,
            },
          )
          ui.driver.set_ax_hidden(caption, true) |> ignore
          cell.bind_control_flags(() => control_flags((f.enabled)(), 0U))

          let sort = () => {
            guard col.sortable && (f.enabled)() else { return }
            let sorts = f.sorts.peek().copy()
            if sorts.search_by(s => s.column == id) is Some(i) {
              if sorts[i].dir == Ascending {
                sorts[i] = { column: id, dir: Descending, }
              } else {
                sorts.remove(i) |> ignore
              }
            } else {
              sorts.push({ column: id, dir: Ascending, })
            }
            f.sorts.set(sorts)
          }
          let shift = (delta : Int32) => {
            let i = index() + delta
            if (f.enabled)() && i >= 0 && i < order().length() {
              f.reorder(id, order()[i].id)
            }
          }
          ui.driver.on_action(cell, sort, keys=() => {
            [
              (return_chord(), sort),
              (
                @engine.chord_key(
                  @engine.mod_alt,
                  ui.inline_arrow(sc, false, false),
                ),
                () => shift(-1),
              ),
              (
                @engine.chord_key(
                  @engine.mod_alt,
                  ui.inline_arrow(sc, true, false),
                ),
                () => shift(1),
              ),
            ]
          })
          |> ignore
          bounds[id] = cell
          cs.on_cleanup(() => bounds.remove(id))
          ui.driver.on_drag(cell, e => {
            if e.phase is Up && (f.enabled)() && (e.x - e.start_x).abs() > 4.0 {
              for hit in ui.driver.drop_path(e.window_x, e.window_y) {
                if order().search_by(c => {
                    bounds.get(c.id) is Some(node) && node.id() == hit
                  })
                  is Some(i) {
                  f.reorder(id, order()[i].id)
                  break
                }
              }
            }
          })
          |> ignore
          if self.layout.resize is Some(resize) && col.width_pt > 0.0 {
            ui.grid_resize_handle(
              cs,
              cell,
              key,
              col,
              resize,
              () => self.layout.widths.get()[source],
              f.enabled,
            )
          }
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
                ..@engine.LayoutStyle::default()
                .with_w(Pct(100.0))
                .with_h(Pct(100.0)),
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
                if f.group is Some(group) && n < (self.total)() {
                  group(n).unwrap_or(("", false))
                } else {
                  ("", false)
                }
              }
              ui.disclosure_header(
                s,
                box,
                ui.next_key(),
                () => info().0,
                () => info().1,
                _ => (f.toggle)(n),
                f.enabled,
                embedded=true,
              )
              |> ignore
              box
            })
            @signal.show_in(cs, cell, editing, s => {
              let box = ui.new_box(s, 0UL)
              box.bind_layout(() => {
                ..@engine.LayoutStyle::default()
                .with_w(Pct(100.0))
                .with_h(Pct(100.0)),
                direction: Column,
              })
              self.editor(ui, s, box, col.title)
              box
            })
          }
          ui.driver.on_action(cell, () => {
            if (f.enabled)() && n < (self.total)() {
              self.visit(ui, n, index(), false)
            }
          })
          |> ignore
        }
      }
      cell
    },
  )
}
