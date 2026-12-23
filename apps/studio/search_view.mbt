///|
fn search_info(search : Search) -> String {
  let n = search.results.length()
  if search.notice != "" {
    search.notice
  } else if search.edit.is_composing() {
    "Finish composition to search"
  } else if search.query == "" {
    search.status
  } else {
    (if n == 0 {
      "No results"
    } else if n == 1 {
      "1 result"
    } else {
      "\{n} results"
    }) +
    "   ·   " +
    search.status
  }
}

///|
/// One result row: where the hit is, whether it came from an open buffer, and the matching line
/// with the hit highlighted.
fn search_row(
  ui : @widgets.Ui,
  s : Studio,
  sc : @signal.Scope,
  row_node : @signal.NodeHandle,
  generation : UInt64,
  row : Int32,
) -> Unit {
  let search = s.search
  let result = () => {
    s.watch()
    search.results.get(row)
  }
  let selected = () => {
    s.watch()
    search.row == row
  }
  let label = () => {
    match result() {
      Some(r) => "\{r.path}  ·  \{r.hit.line}:\{r.hit.column}"
      None => ""
    }
  }
  let item = ui.surface(
    sc,
    row_node,
    paint=p => {
      ..@engine.PaintStyle::default(),
      bg: if selected() {
        p.bg_selected
      } else {
        p.bg_elevated
      },
      radius: @nb.Corners::all(10),
    },
    deltas=p => {
      if selected() {
        []
      } else {
        [
          {
            mask: @engine.StateMask::hover(),
            patch: @engine.patch().bg(p.bg_hover),
          },
        ]
      }
    },
  )
  item.write_layout({
    ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pt(52)),
    direction: Column,
    gap: 3,
    pad_l: 10,
    pad_r: 10,
    pad_t: 5,
    pad_b: 5,
  })
  |> ignore
  ui.driver.on_action(item, () => s.send(SearchPick(generation, row))) |> ignore
  ui.driver.set_ax_role(item, Some(Button)) |> ignore
  sc.effect(() => {
    let text = match result() {
      Some(r) => label() + "  " + r.hit.preview
      None => ""
    }
    ui.driver.set_ax_label(item, text) |> ignore
  })
  let top = ui.row(sc, item, gap=8)
  let name = caption(ui, sc, top, label, p => p.text_primary, layout={
    ..@engine.LayoutStyle::default(),
    flex_grow: 1,
    flex_shrink: 1,
  })
  let source = caption(
    ui,
    sc,
    top,
    () => {
      if result() is Some({ source: Buffer(_, _), .. }) {
        "Open buffer"
      } else {
        "Disk"
      }
    },
    p => if selected() { p.text_primary } else { p.text_muted },
    layout={ ..@engine.LayoutStyle::default(), flex_shrink: 0, },
  )
  let preview = @signal.NodeHandle::text(
    sc,
    ui.driver.scene(),
    ui.next_key(),
    "",
    style={
      ..@engine.TextStyle::default(),
      font_size_pt: 13.0,
      color: ui.palette.peek().text_primary,
      wrap: false,
    }.with_format(family=Mono),
    layout={ ..@engine.LayoutStyle::default(), overflow: Clip, },
  )
  item.append(preview) |> ignore
  preview.bind_text(() => {
    match result() {
      Some(r) => r.hit.preview
      None => ""
    }
  })
  preview.bind_text_runs(() => {
    guard result() is Some(r) else { return [] }
    let hit = r.hit
    [
      @engine.TextRun::new(
        hit.preview_offset,
        (hit.preview_offset + search.query.length()).min(hit.preview.length()),
        color=@nb.Color::rgb(255, 213, 111),
      ),
    ]
  })
  for node in [name, source, preview] {
    ui.driver.set_ax_hidden(node, true) |> ignore
  }
}

///|
/// The results of one search generation; a new query starts a fresh list.
fn search_results(
  ui : @widgets.Ui,
  s : Studio,
  sc : @signal.Scope,
  field : @signal.NodeHandle,
  generation : UInt64,
  list_h : () -> Double,
) -> @signal.NodeHandle {
  let search = s.search
  let total = () => {
    s.watch()
    search.results.length()
  }
  let holder = ui.new_box(sc, 0UL, layout={
    ..@engine.LayoutStyle::default(),
    direction: Column,
    flex_shrink: 0,
  })
  @signal.show_in(sc, holder, () => total() == 0, c => {
    let empty = ui.new_box(c, 0UL)
    empty.bind_layout(() => {
      ..@engine.LayoutStyle::default().with_h(Pt(Float::from_double(list_h()))),
      direction: Column,
      justify_content: Center,
      align_items: Center,
    })
    caption(
      ui,
      c,
      empty,
      () => {
        s.watch()
        if search.active() {
          "Searching…"
        } else if search.query == "" {
          "Enter a word or phrase"
        } else {
          "No matching lines"
        }
      },
      p => p.text_muted,
    )
    |> ignore
    empty
  })
  @signal.show_in(sc, holder, () => total() > 0, c => {
    let frame = ui.new_box(c, 0UL)
    frame.bind_layout(() => {
      ..@engine.LayoutStyle::default().with_h(Pt(Float::from_double(list_h()))),
      direction: Column,
    })
    let list = @signal.mount_virtual_list(
      c,
      frame,
      @widgets.part_key(0x5345415243480000UL, generation),
      row_h=56.0,
      viewport_h=c.graph().untrack(list_h),
      total,
      (rs, row_node, row) => search_row(ui, s, rs, row_node, generation, row),
      overscan=4,
    )
    ui.driver.set_ax_role(list.node(), Some(List)) |> ignore
    ui.driver.set_ax_label(list.node(), "Search results") |> ignore
    ui.driver.set_ax_owner(list.node(), Some(field)) |> ignore
    // The driver converges the rows each frame and scrolls only when the selected row changes, so
    // an unrelated update leaves the user's scroll position alone.
    let cursor = c.signal(c.graph().untrack(() => search.row))
    ui.driver.track_virtual_list(list, cursor~)
    // A new height keeps the selected row in view. The reveal is asked for from a frame task, so
    // the list scrolls against its new height after layout, not the old one.
    let height = Ref(c.graph().untrack(list_h))
    let resized = Ref(false)
    c.effect(() => {
      let h = list_h()
      if h != height.val && list.set_viewport_h(h) {
        height.val = h
        resized.val = true
      }
    })
    if s.work is Some(work) {
      work.on_frame(c, () => resized.val, () => {
        resized.val = false
        let row = search.row
        if row >= 0 && row < search.results.length() {
          ui.driver.set_list_cursor(list, row)
        }
      })
      |> ignore
    }
    c.effect(() => {
      s.watch()
      if search.row >= 0 && search.row < search.results.length() {
        cursor.set_if_changed(search.row) |> ignore
      }
    })
    frame
  })
  holder
}

///|
fn search_dialog(ui : @widgets.Ui, s : Studio, sc : @signal.Scope) -> Unit {
  let search = s.search
  let width = dialog_width(s, 648)
  ui.dialog(
    sc,
    940UL,
    () => {
      s.watch()
      search.open && !s.recovery.exit_warning && s.pending_close is None
    },
    "Search project",
    (c, panel) => {
      let list_h = () => {
        s.watch()
        (s.bounds().h - 210).clamp(min=52, max=364).to_double()
      }
      let bar = ui.row(c, panel, gap=8)
      bar.write_layout({
        ..@engine.LayoutStyle::default(),
        direction: Row,
        gap: 8,
        align_items: Center,
      })
      |> ignore
      let field = ui.text_input(
        c,
        bar,
        @widgets.part_key(940, 1),
        search.edit,
        label="Search project",
        show_label=false,
        input_h=36,
        layout=l => { ..l, flex_grow: 1, flex_shrink: 1, },
      )
      let step = (delta : Int32) => {
        let g = search.generation
        let n = search.results.length()
        if n > 0 {
          s.send(SearchMove(g, (search.row + delta).clamp(min=0, max=n - 1)))
        }
      }
      let up = @engine.chord_key(0U, @engine.vk_up)
      let down = @engine.chord_key(0U, @engine.vk_down)
      ui.driver.on_keys(
        field,
        () => {
          [
            (up, () => step(-1)),
            (down, () => step(1)),
            (
              @engine.chord_key(0U, @engine.vk_return),
              () => s.send(SearchPick(search.generation, search.row)),
            ),
          ]
        },
        repeat=chord => chord == up || chord == down,
      )
      |> ignore
      // Typing reaches the query field directly; a committed change searches again.
      c.effect(() => {
        search.edit.display() |> ignore
        c
        .graph()
        .untrack(() => {
          if search.open &&
            !search.edit.is_composing() &&
            search.edit.text() != search.query {
            s.send(SearchEdit(search.edit.state()))
          }
        })
      })
      ui.button(
        c,
        bar,
        @widgets.part_key(940, 2),
        () => "Refresh",
        () => s.send(SearchRefresh),
        enabled=() => {
          s.watch_input()
          search.query != "" && !search.edit.is_composing()
        },
      )
      |> ignore
      ui.button(c, bar, @widgets.part_key(940, 3), () => "Close", () => {
        s.send(SearchDismiss)
      })
      |> ignore
      caption(
        ui,
        c,
        panel,
        () => {
          s.watch_input()
          search_info(search)
        },
        p => {
          s.watch()
          if search.notice != "" {
            p.text_error
          } else {
            p.text_muted
          }
        },
      )
      |> ignore
      let results = ui.column(c, panel)
      @signal.for_each_in(
        c,
        results,
        () => {
          s.watch()
          [search.generation]
        },
        (gc, g) => search_results(ui, s, gc, field, g, list_h),
      )
      caption(
        ui,
        c,
        panel,
        () => {
          "Case sensitive    ·    ↑ ↓  Select    ·    Return  Open    ·    Esc  Close"
        },
        p => p.text_muted,
      )
      |> ignore
    },
    _ => s.send(SearchDismiss),
    width~,
  )
  |> ignore
}
