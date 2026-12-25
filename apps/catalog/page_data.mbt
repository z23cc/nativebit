///|
fn data_page(d : Demo, sc : @signal.Scope, page : @signal.NodeHandle) -> Unit {
  let ui = d.ui
  if d.open == "rtl" {
    ui.driver.bind_direction(sc, () => Rtl, root=page)
  }
  if d.open == "sort" {
    return sort_demo(d, sc, page)
  }
  if d.open == "board" {
    return board_demo(d, sc, page)
  }
  if d.open == "sheets" {
    sheet_demo(d, sc, page)
  }
  d.section(
    sc,
    page,
    "Release history",
    "Scroll through 5,000 builds by month, or use the arrow keys.",
    body => {
      let summary = ui.surface(sc, body, layout={
        ..@engine.LayoutStyle::default()
        .with_w(Pct(100))
        .with_repeat(96, Fit)
        .with_dense(),
        gap: 8,
      })
      for i, label in ["Builds", "Passed", "Skipped"] {
        let card = ui.surface(
          sc,
          summary,
          layout={
            ..@engine.LayoutStyle::default()
            .with_h(Pt(48))
            .with_flow(reverse=true),
            direction: Row,
            align_items: Baseline,
            justify_content: SpaceEvenly,
            pad_t: 10,
          },
          paint=p => {
            ..@engine.PaintStyle::default(),
            bg: p.tone_soft(Accent),
            radius: @nb.Corners::all(6),
          },
        )
        let count = ["5,000", "4,000", "1,000"][i]
        ui.text(sc, card, () => label, size=12, color=p => p.text_primary)
        |> ignore
        ui.text(sc, card, () => count, size=17, color=p => p.text_primary)
        |> ignore
      }
      let build = sc.signal(1)
      let history = sc.signal(-1)
      let chosen = sc.signal(2)
      let number = i => (5000 - i).to_string()
      ui.lazy_grid(
        sc,
        body,
        1494UL,
        () => 5000,
        item_pt=36,
        viewport_h=108,
        min_cell_width=80,
        item_label=number,
        active=sc.signal(-1),
        selected=build,
        label="Builds",
        (s, cell, i, state) => {
          let tile = ui.surface(
            s,
            cell,
            layout={
              ..@engine.LayoutStyle::default().with_h(Pt(32)),
              direction: Row,
              align_items: Center,
              justify_content: Center,
              gap: 6,
              border_width: 1,
              margin_l: 2,
              margin_r: 2,
              margin_t: 2,
            },
            paint=p => {
              ..@engine.PaintStyle::default(),
              bg: if (state.selected)() {
                p.tone_soft(Accent)
              } else {
                p.bg_input
              },
              border_color: if (state.active)() {
                p.tone(Accent)
              } else {
                p.bg_input
              },
              radius: @nb.Corners::all(6),
            },
          )
          ui.surface(
            s,
            tile,
            layout=@engine.LayoutStyle::default().with_w(Pt(7)).with_h(Pt(7)),
            paint=p => {
              ..@engine.PaintStyle::default(),
              bg: if i % 5 == 2 {
                p.text_muted
              } else {
                p.success
              },
              radius: @nb.Corners::all(4),
            },
          )
          |> ignore
          ui.text(s, tile, () => number(i), size=13, color=p => {
            if (state.selected)() {
              p.tone_text(Accent)
            } else {
              p.text_primary
            }
          })
          |> ignore
        },
        on_activate=i => {
          let row = i + i / 5 + 1
          history.set(row)
          chosen.set(row)
        },
      )
      |> ignore
      let area = ui.scroll_area(sc, body, 1450UL, height=192, label="History", auto_hide=() => {
        false
      })
      ui.driver
      .surface_ext()
      .bind_group(area.viewport, () => {
        let (_, first, _, last) = area.scroll.at_edge()
        @engine.Group::new(
          top_pt=if first { 0 } else { 12 },
          bottom_pt=if last { 0 } else { 16 },
        )
      })
      |> ignore
      let months = [
        "December", "November", "October", "September", "August", "July", "June",
        "May", "April", "March", "February", "January",
      ]
      let headers = Array::makei(1000, i => i * 6)
      ui.lazy_list(
        sc,
        area.viewport,
        1451UL,
        () => 6000,
        item_pt=32,
        page=area.scroll,
        headers=() => headers,
        active=history,
        selected=chosen,
        on_activate=i => if i % 6 != 0 { build.set(i - i / 6 - 1) },
        label="Builds",
        (s, row, i, state) => {
          let group = i / 6
          let title = i % 6 == 0
          let line = ui.surface(
            s,
            row,
            layout={
              ..@engine.LayoutStyle::default().with_h(Pt(32)),
              direction: Row,
              align_items: Center,
              pad_l: 10,
              pad_r: 22,
              justify_content: SpaceBetween,
            },
            paint=p => {
              ..@engine.PaintStyle::default(),
              bg: if title {
                p.bg_active
              } else if (state.active)() || (state.selected)() {
                p.tone_soft(Accent)
              } else {
                p.bg_surface
              },
            },
          )
          let name = if title {
            months[group % 12] + " " + (2026 - group / 12).to_string()
          } else {
            "Build #" + (5001 - group * 5 - i % 6).to_string()
          }
          ui.text(s, line, () => name, size=14, color=p => p.text_primary)
          |> ignore
          if !title {
            ui.text(
              s,
              line,
              () => if i % 3 == 0 { "Skipped" } else { "Passed" },
              size=13,
              layout=@engine.LayoutStyle::default().with_absolute(
                end=Pt(22),
                top=Pt(7),
              ),
              color=p => if i % 3 == 0 { p.text_muted } else { p.success },
            )
            |> ignore
          }
        },
      )
      |> ignore
      if d.open == "push" {
        ui.driver.scene().set_scroll_offset_d(area.viewport.id(), 0, 176)
      }
    },
  )
  d.section(sc, page, "Build timeline", "Scroll sideways to snap to a build.", body => {
    let l = ui.lazy_list(
      sc,
      body,
      1452UL,
      () => 5000,
      item_pt=116,
      viewport_h=48,
      vertical=false,
      active=sc.signal(-1),
      selected=sc.signal(0),
      label="Timeline",
      (s, row, i, state) => {
        let cell = ui.surface(
          s,
          row,
          layout={
            ..@engine.LayoutStyle::default().with_h(Pt(48)),
            align_items: Center,
            justify_content: Center,
            margin_r: 6,
          },
          paint=p => {
            ..@engine.PaintStyle::default(),
            bg: if (state.active)() || (state.selected)() {
              p.tone_soft(Accent)
            } else {
              p.bg_input
            },
            radius: @nb.Corners::all(6),
          },
        )
        ui.text(s, cell, () => "Build #" + (5000 - i).to_string(), size=14, color=p => {
          p.text_primary
        })
        |> ignore
      },
    )
    l.scroll.snap(item_pt=116, vertical=false)
  })
  d.section(
    sc,
    page,
    "Async value",
    "Refresh the build report in one second. The last result stays visible.",
    body => {
      let mut fail = d.open == "failed"
      let mut count = 0
      let deliver : Ref[() -> Unit] = Ref(() => ())
      let timer = ui.driver.timer(sc, () => (deliver.val)())
      let report : @signal.AsyncValue[Int32, String] = sc.async_value(run => {
        count += 1
        let result = if fail {
          Err("Build service offline.")
        } else {
          Ok(count)
        }
        fail = false
        deliver.val = () => run.finish(result)
        if count == 1 && (d.open == "ready" || d.open == "failed") {
          (deliver.val)()
        } else {
          run.on_cancel(() => timer.stop())
          timer.start(1000)
        }
      })
      let actions = d.line(sc, body)
      ui.button(
        sc,
        actions,
        1406UL,
        () => "Reload",
        () => report.refetch(),
        primary=true,
      )
      |> ignore
      ui.button(sc, actions, 1407UL, () => "Simulate failure", () => {
        fail = true
        report.refetch()
      })
      |> ignore
      ui.async_view(
        sc,
        body,
        1408UL,
        report,
        (s, panel, read) => {
          ui.text(
            s,
            panel,
            () => "Build #" + read().to_string() + " · 3 targets passed",
            size=15,
            color=p => p.text_primary,
          )
          |> ignore
        },
        message=e => e,
        motion=ui.driver.surface_ext(),
      )
      |> ignore
    },
  )
  sort_demo(d, sc, page)
  d.section(sc, page, "Table", "Build artifacts by platform.", body => {
    let rows = [
      ["macOS", "Universal", "18 MB"],
      ["Windows", "x64", "16 MB"],
      ["Linux", "ARM64", "14 MB"],
    ]
    ui.table(
      sc,
      body,
      1402UL,
      [
        { title: "Platform", width: Share(1.0), align: Start, },
        { title: "Target", width: Content, align: Start, },
        { title: "Size", width: Fixed(74.0), align: End, },
      ],
      3,
      (i, j) => rows[i][j],
      footer=j => ["Total", "", "48 MB"][j],
    )
    |> ignore
  })
  d.section(
    sc,
    page,
    "Data grid",
    "Sort by multiple headers. Use F2 to edit and Shift with arrows to select a range.",
    body => {
      let columns = [
        @widgets.DataGridColumn::new(
          1UL,
          "Project",
          sortable=true,
          width_pt=124.0,
        ),
        @widgets.DataGridColumn::new(
          2UL,
          "Owner",
          sortable=true,
          width_pt=138.0,
        ),
        @widgets.DataGridColumn::new(
          3UL,
          "Stage",
          sortable=true,
          width_pt=112.0,
        ),
        @widgets.DataGridColumn::new(
          4UL,
          "Region",
          sortable=true,
          width_pt=110.0,
        ),
      ]
      let rows = sc.signal([
        ["Atlas", "Iris", "Review", "East"],
        ["Cedar", "Alex", "Ready", "North"],
        ["Lumen", "Maya", "Build", "East"],
        ["Orbit", "Rae", "Build", "West"],
        ["Pine", "Maya", "Review", "South"],
        ["Studio", "Leon", "Ready", "West"],
      ])
      let order = sc.signal([0, 1, 2, 3, 4, 5])
      let open = sc.signal(true)
      let value = (i : Int32, id : UInt64) => {
        if i == 0 {
          ""
        } else {
          rows.get()[order.get()[i - 1]][id.to_int() - 1]
        }
      }
      let features = @widgets.GridFeatures::new(
        sc,
        columns,
        value,
        commit=(key, id, text, done) => {
          if text == "" {
            done(Some("Required"))
            return
          }
          let copy = rows.peek().copy()
          let i = key.to_int() - 1
          copy[i] = copy[i].copy()
          copy[i][id.to_int() - 1] = text
          rows.set(copy)
          done(None)
        },
        group=i => if i == 0 { Some(("Active", open.get())) } else { None },
        toggle=_ => open.set(!open.peek()),
        footer=id => if id == 1UL { "6 projects" } else { "" },
      )
      features.pin(1UL, Left)
      sc.effect(() => {
        features.pin(4UL, if ui.is_compact(640.0) { Free } else { Right })
      })
      sc.effect(() => {
        let sorts = features.sorts.get()
        let data = rows.get()
        let next = [0, 1, 2, 3, 4, 5]
        next.sort_by((a, b) => {
          for s in sorts {
            let j = s.column.to_int() - 1
            let cmp = data[a][j].compare(data[b][j])
            if cmp != 0 {
              return if s.dir == Ascending { cmp } else { -cmp }
            }
          }
          a - b
        })
        order.set_if_changed(next) |> ignore
      })
      let wrap = ui.surface(sc, body, layout={
        ..@engine.LayoutStyle::default(),
        direction: Column,
        flex_shrink: 0.0,
      })
      let bounds = ui.driver.watch_layout(wrap)
      let grid = ui.data_grid(
        sc,
        wrap,
        1403UL,
        columns,
        () => if open.get() { 7 } else { 1 },
        viewport_h=196.0,
        i => if i == 0 { 0UL } else { order.get()[i - 1].to_uint64() + 1UL },
        k => {
          if k == 0UL {
            Some(0)
          } else {
            order.get().search(k.to_int() - 1).map(i => i + 1)
          }
        },
        (s, cell, i, j, state) => {
          ui.data_grid_text(s, cell, () => value(i, columns[j].id), state)
          |> ignore
        },
        () => None,
        width=() => bounds().w.max(1.0),
        column_width=id => {
          let w = bounds().w
          if w < 474.0 {
            Some(
              match id {
                1UL => (w * 0.31).max(80.0)
                2UL => (w * 0.21).max(55.0)
                _ => (w * 0.24).max(63.0)
              },
            )
          } else if id == 2UL || id == 3UL {
            Some((w - 234.0) * 0.5)
          } else {
            None
          }
        },
        features~,
      )
      ui.scrollbar(
        sc,
        wrap,
        ui.driver.watch_scroll(grid.root),
        horizontal=true,
        reserve_height=true,
        auto_hide=() => false,
      )
      |> ignore
      let hidden = sc.signal(false)
      let line = d.line(sc, body)
      ui.button(
        sc,
        line,
        1404UL,
        () => if hidden.get() { "Show owner" } else { "Hide owner" },
        () => {
          hidden.set(!hidden.peek())
          features.hide(2UL, hidden.peek())
        },
      )
      |> ignore
      ui.copy_button(
        sc,
        line,
        1405UL,
        () => features.tsv(grid.body.total_rows()),
        label="Copy range",
      )
      |> ignore
    },
  )
  if d.open != "sheets" {
    sheet_demo(d, sc, page)
  }
  board_demo(d, sc, page)
  wide_sheet_demo(d, sc, page)
}

///|
fn sheet_demo(d : Demo, sc : @signal.Scope, page : @signal.NodeHandle) -> Unit {
  let ui = d.ui
  d.section(
    sc,
    page,
    "Invoice",
    "Double-click a cell or press F2 to edit its formula. Enter saves it.",
    body => {
      let b = @sheets.Book::new()
      ignore(b.add_sheet("Items"))
      for
        r, row in [
          ["3", "48", "=A1*B1"],
          ["2", "65", "=A2*B2"],
          ["8", "12", "=A3*B3"],
          ["Total", "", "=SUM(C1:C3)"],
        ] {
        for c, s in row {
          ignore(b.set("Items", r, c, s))
        }
      }
      let rev = sc.signal(0)
      let columns = ["A · Units", "B · Rate", "C · Total"].mapi((i, t) => {
        @widgets.DataGridColumn::new(i.to_uint64() + 1UL, t)
      })
      let features = @widgets.GridFeatures::new(
        sc,
        columns,
        (i, col) => b.input("Items", i, col.to_int() - 1),
        commit=(row, col, s, done) => {
          ignore(b.set("Items", row.to_int() - 1, col.to_int() - 1, s))
          rev.set(rev.peek() + 1)
          done(None)
        },
      )
      let wrap = ui.surface(sc, body, layout={
        ..@engine.LayoutStyle::default(),
        flex_shrink: 0,
      })
      let bounds = ui.driver.watch_layout(wrap)
      ui.data_grid(
        sc,
        wrap,
        1440UL,
        columns,
        () => 4,
        viewport_h=112,
        i => i.to_uint64() + 1UL,
        k => if k >= 1UL && k <= 4UL { Some(k.to_int() - 1) } else { None },
        (s, cell, i, j, state) => {
          ui.data_grid_text(
            s,
            cell,
            () => {
              ignore(rev.get())
              b.value("Items", i, j).display()
            },
            state,
          )
          |> ignore
        },
        () => None,
        width=() => bounds().w.max(1),
        features~,
      )
      |> ignore
    },
  )
}

///|
fn board_demo(d : Demo, sc : @signal.Scope, page : @signal.NodeHandle) -> Unit {
  let data = sc.signal([
    ("To do", [0UL, 1UL, 2UL]),
    ("In progress", [3UL, 4UL]),
    ("Done", [5UL]),
  ])
  let names = [
    "Fix links", "Add tests", "Check tabs", "Edit copy", "Test touch", "Pick a font",
  ]
  let label = (id : UInt64) => names[id.to_int()]
  let tip = "Drag a card, or use Space and the arrow keys."
  d.section(sc, page, "Board", tip, body => {
    d.ui.board(
      sc,
      body,
      92001UL,
      () => data.get().map(col => col.0),
      i => data.get()[i].1,
      label,
      (s, row, id, held, _) => {
        let title = label(id)
        let description = if held { "Moving" } else { "NB–\{101UL+id}" }
        d.ui.card(s, row, _ => (), title~, description~, layout=l => {
          ..l.with_w(Pt(146)),
          margin_l: 4,
          margin_t: 4,
          pad_t: 7,
          pad_b: 7,
          pad_l: 9,
          pad_r: 9,
        })
        |> ignore
      },
      m => {
        let next = data.peek().map(col => (col.0, col.1.copy()))
        ignore(next[m.from_column].1.remove(m.from_index))
        next[m.to_column].1.insert(m.to_index, m.card)
        data.set(next)
      },
      on_column_move=(a, b) => {
        let next = data.peek().copy()
        let col = next.remove(a)
        next.insert(b, col)
        data.set(next)
      },
      label="Release board",
      column_w_pt=154,
      card_pt=64,
      viewport_h=234,
    )
    |> ignore
  })
}

///|
fn wide_sheet_demo(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = d.ui
  let wsub = "10,000 columns and 100,000 rows. Drag a quarter or double-click a divider."
  d.section(sc, page, "Wide sheet", wsub, body => {
    let mos = ["Jan", "Feb", "Mar", "Apr", "May", "Jun"]
    let svcs = ["Gateway", "Billing", "Search", "Storage"]
    let cols = Array::makei(10000, i => {
      let t = if i == 0 { "Service" } else { "\{mos[(i - 1) % 6]} \{i}" }
      @widgets.DataGridColumn::new(
        (i + 1).to_uint64(),
        t,
        sortable=true,
        width_pt=96.0,
      )
    })
    let filters = sc.signal((Map([]) : Map[UInt64, String]))
    let step = sc.memo(() => if filters.get().is_empty() { 1 } else { 4 })
    let val = (i : Int32, id : UInt64) => {
      let r = i * step.get()
      guard id != 1UL else { return "\{svcs[r % 4]} \{r / 4 + 1}" }
      "\{(r * 13 + id.to_int() * 7) % 900 + 100}"
    }
    let groups = (id : UInt64) => {
      guard id > 1UL && id < 10000UL else { return [] }
      let m = id.to_int() - 2
      ["\{2026 + m / 6}", "Q\{m % 6 / 3 + 1}"]
    }
    let gf = @widgets.GridFeatures::new(
      sc,
      cols,
      val,
      filters~,
      header_groups=groups,
    )
    gf.pin(1UL, Left)
    let sync_r = () => {
      gf.pin(10000UL, if ui.is_compact(520.0) { Free } else { Right })
    }
    sc.effect(sync_r)
    let (wrap, sizes) = (ui.column(sc, body), sc.signal(Map([])))
    let bounds = ui.driver.watch_layout(wrap)
    let idx_of = (k : UInt64) => {
      let (r, s) = (k.to_int() - 1, step.get())
      Some(r / s).filter(_ => r >= 0 && r < 100000 && r % s == 0)
    }
    let grid = ui.data_grid(
      sc,
      wrap,
      1460UL,
      cols,
      () => 100000 / step.get(),
      viewport_h=224.0,
      i => (i * step.get() + 1).to_uint64(),
      idx_of,
      (s, c, i, j, st) => {
        ignore(ui.data_grid_text(s, c, () => val(i, cols[j].id), st))
      },
      () => None,
      width=() => bounds().w.max(1.0),
      column_sizes=sizes,
      features=gf,
    )
    let sb = ui.driver.watch_scroll(grid.root)
    let _ = ui.scrollbar(sc, wrap, sb, horizontal=true, auto_hide=() => false)
    if d.open == "wide-scrolled" {
      ui.driver.scene().set_scroll_offset_d(grid.root.id(), 220, 0) |> ignore
    }
  })
  if d.open == "wide" || d.open == "wide-scrolled" {
    ui.driver.scene().set_scroll_offset_d(page.id(), 0, 99999) |> ignore
  }
}

///|
fn sort_demo(d : Demo, sc : @signal.Scope, page : @signal.NodeHandle) -> Unit {
  let ui = d.ui
  let items = sc.signal([
    "Review changes", "Run tests", "Build release", "Publish notes", "Archive build",
    "Notify team",
  ])
  d.section(
    sc,
    page,
    "Sortable · " + items.peek().length().to_string() + " steps",
    "The two marked steps move together. Drag or use Space and arrows.",
    body => {
      let area = ui.scroll_area(
        sc,
        body,
        1401UL,
        height=158.0,
        label="Release steps",
        auto_hide=() => false,
      )
      let marked = (name : String) => {
        name == "Review changes" || name == "Build release"
      }
      let group = @widgets.SortGroup::multi(
        sc,
        p => marked(items.peek()[p.index]),
        (sources, b) => {
          let before = items.peek()
          let moving = sources.map(p => before[p.index])
          let order = before.filter(name => !moving.contains(name))
          let at = b.index -
            sources.filter(p => p.index < b.index).length() +
            (if sources[0].index < b.index { 1 } else { 0 })
          for i, item in moving {
            order.insert(at + i, item)
          }
          items.set(order)
        },
      )
      for i in 0..<items.peek().length() {
        let slot = ui.surface(sc, area.viewport, layout={
          ..@engine.LayoutStyle::default().with_h(Pt(37.0)),
          direction: Row,
          align_items: Center,
          flex_shrink: 0.0,
          pad_l: 10.0,
          margin_b: 3.0,
          gap: 12.0,
        })
        let name = () => items.get()[i]
        ui.text(
          sc,
          slot,
          () => "≡   " + (i + 1).to_string(),
          size=14.0,
          layout=@engine.LayoutStyle::default().with_w(Pt(32.0)),
          color=p => p.text_muted,
        )
        |> ignore
        ui.text(
          sc,
          slot,
          () => if marked(name()) { "• " + name() } else { name() },
          size=14.0,
          color=p => p.text_primary,
        )
        |> ignore
        ui.sortable(
          slot,
          group,
          () => { list: 1UL, index: i, },
          name,
          scroll=area.scroll,
        )
      }
    },
  )
}
