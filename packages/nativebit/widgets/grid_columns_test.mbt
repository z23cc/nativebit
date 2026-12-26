///|
fn ax_col_spans(bytes : FixedArray[Byte]) -> Map[UInt64, (Int32, Int32, Int32)] {
  let n = ax_i32(bytes, 16)
  let mut ext = 32 + n * 72
  let out : Map[UInt64, (Int32, Int32, Int32)] = Map([])
  for i in 0..<n {
    let r = 32 + i * 72
    let pk = ax_u32(bytes, r).to_uint64() |
      (ax_u32(bytes, r + 4).to_uint64() << 32)
    let role = ax_u32(bytes, r + 12)
    let flags = ax_u32(bytes, r + 56)
    let row_idx = ax_i32(bytes, r + 60)
    let col_idx = ax_i32(bytes, r + 64)
    if role == 40U || role == 41U || role == 42U {
      let cspan = ax_i32(bytes, ext + 4)
      out[pk] = (row_idx, col_idx, cspan)
    }
    ext += match role {
      36U | 41U | 42U => 8
      40U => 12
      45U => 32
      _ => 0
    }
    if (flags & 0x4000U) != 0U {
      ext += 8
    }
  }
  out
}

///|
fn ax_span_of(
  f : Fx,
  spans : Map[UInt64, (Int32, Int32, Int32)],
  key : UInt64,
) -> (Int32, Int32, Int32) raise {
  let id = f.scene().find_unique_by_key(key)
  let pk = (id.gen.to_uint64() << 32) | id.idx.to_uint64()
  guard spans.get(pk) is Some(s) else {
    fail("missing AX cell span for \{key}")
  }
  s
}

///|
test "10,000 x 100,000 grid virtualizes columns, freezes ends, navigates unmounted cells and reports true AX indices in LTR and RTL" {
  let cols = Array::makei(10000, i => {
    @widgets.DataGridColumn::new(
      (i + 1).to_uint64(),
      "C\{i + 1}",
      width_pt=120.0,
      sortable=true,
    )
  })
  for rtl in [false, true] {
    let f = fx(w=640.0, h=360.0)
    let baseline = f.scene().live_node_count()
    if rtl {
      f.driver.bind_direction(f.scope, () => Rtl)
    }
    let edits : Array[(UInt64, UInt64, String)] = []
    let features = @widgets.GridFeatures::new(
      f.scope,
      cols,
      (r, id) => "\{r}:\{id}",
      commit=(rk, cid, txt, done) => {
        edits.push((rk, cid, txt))
        done(None)
      },
    )
    features.pin(1UL, Left)
    features.pin(10000UL, Right)
    let grid = f.ui.data_grid(
      f.scope,
      f.root,
      dg_key,
      cols,
      () => 100000,
      viewport_h=140.0,
      r => (r + 1).to_uint64(),
      k => {
        let idx = k.to_int() - 1
        if idx >= 0 && idx < 100000 {
          Some(idx)
        } else {
          None
        }
      },
      (s, cell, r, c, st) => {
        f.ui.data_grid_text(s, cell, () => "\{r}:\{c + 1}", st) |> ignore
      },
      () => None,
      width_pt=640.0,
      overscan=2,
      features~,
    )
    f.frame()
    assert_true(f.scene().live_node_count() - baseline < 499)
    assert_false(
      f
      .scene()
      .find_by_key(@widgets.data_grid_header_key(dg_key, 5000UL))
      .is_present(),
    )

    let root_r = f.scene().abs_rect(grid.root.id()).unwrap()
    let check_pins = () => {
      let r1 = f.key_rect(@widgets.data_grid_header_key(dg_key, 1UL))
      let rn = f.key_rect(@widgets.data_grid_header_key(dg_key, 10000UL))
      if rtl {
        assert_true((r1.x + r1.w - (root_r.x + root_r.w)).abs() <= 0.5)
        assert_true((rn.x - root_r.x).abs() <= 0.5)
      } else {
        assert_true((r1.x - root_r.x).abs() <= 0.5)
        assert_true((rn.x + rn.w - (root_r.x + root_r.w)).abs() <= 0.5)
      }
    }
    check_pins()

    let ax_bytes = f.driver.encode_ax_packet_v7(1U).unwrap()
    let ax_nodes = ax_view(ax_bytes)
    let g_rec = ax_nodes.filter(n => n.role == 37U)[0]
    assert_eq((g_rec.row_index, g_rec.row_count), (100001, 10000))
    let spans = ax_col_spans(ax_bytes)
    assert_eq(
      ax_span_of(f, spans, @widgets.data_grid_header_key(dg_key, 1UL)),
      (1, 1, 1),
    )
    assert_eq(
      ax_span_of(f, spans, @widgets.data_grid_header_key(dg_key, 10000UL)),
      (1, 10000, 1),
    )

    assert_true(f.driver.focus_id(grid.body.id()))
    f.step_key(@engine.vk_home)
    let ahead = if rtl { @engine.vk_left } else { @engine.vk_right }
    let back = if rtl { @engine.vk_right } else { @engine.vk_left }
    f.step_key(ahead)
    assert_eq(features.range.get().unwrap().end_col, 1)

    f.press(ahead, mods=@engine.mod_ctrl | @engine.mod_shift) |> ignore
    f.frame()
    assert_eq(
      features.range.get(),
      Some({ row: 0, col: 1, end_row: 0, end_col: 9999, }),
    )
    let tsv = features.tsv(100000)
    assert_true(
      tsv.has_prefix("0:2\t0:3\t") && tsv.has_suffix("\t0:9999\t0:10000"),
    )

    f.step_key(@engine.vk_end)
    f.step_key(back)
    assert_eq(features.range.get().unwrap().end_col, 9998)
    assert_true(
      f
      .scene()
      .find_by_key(@widgets.data_grid_header_key(dg_key, 9999UL))
      .is_present(),
    )
    check_pins()
    let spans2 = ax_col_spans(f.driver.encode_ax_packet_v7(2U).unwrap())
    assert_eq(
      ax_span_of(f, spans2, @widgets.data_grid_header_key(dg_key, 9999UL)),
      (1, 9999, 1),
    )

    f.press(@engine.vk_end, mods=@engine.mod_ctrl) |> ignore
    f.frame()
    assert_eq(
      features.range.get(),
      Some({ row: 99999, col: 9999, end_row: 99999, end_col: 9999, }),
    )
    f.press(@engine.vk_home, mods=@engine.mod_ctrl) |> ignore
    f.frame()
    assert_eq(
      features.range.get(),
      Some({ row: 0, col: 0, end_row: 0, end_col: 0, }),
    )

    let hscroll = f.driver.watch_scroll(grid.root)
    hscroll.set_offset(600000.0, 0.0)
    f.frame()
    f.step_key(@engine.vk_f2)
    assert_true(f.driver.push_paste("edited"))
    f.step_key(@engine.vk_tab)
    assert_eq(edits, [(1UL, 1UL, "edited")])
    assert_eq(features.range.get().unwrap().end_col, 1)
    assert_true(
      f
      .scene()
      .find_by_key(@widgets.data_grid_header_key(dg_key, 2UL))
      .is_present(),
    )
    assert_true(f.driver.push_paste("next-col"))
    f.step_key(@engine.vk_return)
    assert_eq(edits, [(1UL, 1UL, "edited"), (1UL, 2UL, "next-col")])
  }
}

///|
test "neighbours at column 9,990 touch bit-for-bit at scales 1, 1.25 and 2" {
  let cols = Array::makei(10000, i => {
    @widgets.DataGridColumn::new((i + 1).to_uint64(), "C\{i}", width_pt=120.3)
  })
  for rtl in [false, true] {
    let f = fx(w=640.0, h=240.0)
    if rtl {
      f.driver.bind_direction(f.scope, () => Rtl)
    }
    let features = @widgets.GridFeatures::new(f.scope, cols, (r, id) => {
      "\{r}:\{id}"
    })
    let grid = f.ui.data_grid(
      f.scope,
      f.root,
      dg_key,
      cols,
      () => 1000,
      viewport_h=120.0,
      r => (r + 1).to_uint64(),
      k => Some(k.to_int() - 1),
      (s, cell, r, c, st) => {
        f.ui.data_grid_text(s, cell, () => "\{r}:\{c}", st) |> ignore
      },
      () => None,
      width_pt=640.0,
      features~,
    )
    f.frame()
    assert_true(f.driver.focus_id(grid.body.id()))
    f.step_key(@engine.vk_end)
    for _ in 0..<11 {
      f.step_key(if rtl { @engine.vk_right } else { @engine.vk_left })
    }
    features.range.set(Some({ row: 0, col: 9990, end_row: 0, end_col: 9991, }))
    let scroll = f.driver.watch_scroll(grid.root)
    let sel_bg = f.ui.palette.peek().bg_selected
    let k_a = @widgets.data_grid_header_key(dg_key, 9991UL)
    let k_b = @widgets.data_grid_header_key(dg_key, 9992UL)
    for delta in [0.0, 17.3, 63.7] {
      scroll.scroll_by(delta, 0.0, smooth=false)
      for scale in ([1.0, 1.25, 2.0] : Array[Float]) {
        let out = f.driver.frame(
          @engine.DeterministicMetricsShaper::new(),
          scale~,
        )
        assert_true(out is (Staged(Accepted) | Unchanged))
        let ra = f.key_rect(k_a)
        let rb = f.key_rect(k_b)
        let gap = if rtl {
          (rb.x + rb.w - ra.x).abs()
        } else {
          (ra.x + ra.w - rb.x).abs()
        }
        assert_true(gap < 1.0e-4, msg="logical gap \{gap}")
        let quads = @engine.decode_packet(f.driver.staged_packet().unwrap()).quads.filter(q => {
            q.fill == sel_bg && q.w < 400.0 * scale
          },
        )
        assert_eq(quads.length(), 2)
        if rtl {
          assert_eq(quads[1].x + quads[1].w, quads[0].x)
        } else {
          assert_eq(quads[0].x + quads[0].w, quads[1].x)
        }
      }
    }
  }
}

///|
test "an active cell editor preserves its draft when scrolled out vertically or sideways" {
  let cols = Array::makei(40, i => {
    @widgets.DataGridColumn::new(
      (i + 1).to_uint64(),
      "C\{i + 1}",
      width_pt=100.0,
    )
  })
  for sideways in [false, true] {
    let f = fx(w=360.0, h=300.0)
    let other = f.ui.button(f.scope, f.root, 77UL, () => "Other", () => ())
    let saves : Array[(UInt64, UInt64, String)] = []
    let dropped : Array[(UInt64, UInt64, String)] = []
    let features = @widgets.GridFeatures::new(
      f.scope,
      cols,
      (r, id) => "\{r}:\{id}",
      commit=(rk, cid, txt, done) => {
        saves.push((rk, cid, txt))
        done(None)
      },
      on_edit_dropped=(rk, cid, txt) => dropped.push((rk, cid, txt)),
    )
    let grid = f.ui.data_grid(
      f.scope,
      f.root,
      dg_key,
      cols,
      () => 100,
      viewport_h=120.0,
      r => (r + 1).to_uint64(),
      k => {
        let i = k.to_int() - 1
        if i >= 0 && i < 100 {
          Some(i)
        } else {
          None
        }
      },
      (s, cell, r, c, st) => {
        f.ui.data_grid_text(s, cell, () => "\{r}:\{c + 1}", st) |> ignore
      },
      () => None,
      width_pt=320.0,
      overscan=2,
      features~,
    )
    f.frame()
    assert_true(f.driver.focus_id(grid.body.id()))
    f.step_key(@engine.vk_home)
    f.step_key(@engine.vk_right)
    f.step_key(@engine.vk_f2)
    let first_input = f.focused()
    assert_true(f.driver.push_paste("draft-kept"))
    f.frame()

    assert_true(f.driver.focus_id(other.id()))
    if sideways {
      f.scene().set_scroll_offset_d(grid.root.id(), 3200.0, 0.0)
    } else {
      f.scene().set_scroll_offset_d(grid.body.id(), 0.0, 2200.0)
    }
    f.frame()
    assert_false(f.scene().is_valid(first_input))
    assert_eq(dropped, [])

    if sideways {
      f.driver.watch_scroll(grid.root).set_offset(0.0, 0.0)
    } else {
      f.scene().set_scroll_offset_d(grid.body.id(), 0.0, 0.0)
    }
    f.frame()
    assert_eq(f.focused(), other.id())
    let remounted = f
      .ax()
      .filter(n => n.label == "Edit C2" && n.value == "draft-kept")
    assert_eq(remounted.length(), 1)
    assert_true(f.driver.push_ax_action_packed(2, remounted[0].packed))
    f.frame()
    f.step_key(@engine.vk_return)
    assert_eq(saves, [(1UL, 2UL, "draft-kept")])
    assert_eq(dropped, [])
  }
}

///|
test "multi-level header groups render sticky spans, split cleanly on leaf pin, and move as runs" {
  let mos = [
    "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov",
    "Dec",
  ]
  let cols = mos.mapi((i, m) => {
    @widgets.DataGridColumn::new((i + 1).to_uint64(), m, width_pt=90.0)
  })
  let f = fx(w=420.0, h=320.0)
  let features = @widgets.GridFeatures::new(
    f.scope,
    cols,
    (r, id) => "\{r}:\{id}",
    header_groups=id => {
      let m = id.to_int() - 1
      ["2026", "Q\{m / 3 + 1}"]
    },
  )
  let grid = f.ui.data_grid(
    f.scope,
    f.root,
    dg_key,
    cols,
    () => 10,
    viewport_h=120.0,
    r => (r + 1).to_uint64(),
    k => Some(k.to_int() - 1),
    (s, cell, r, c, st) => {
      f.ui.data_grid_text(s, cell, () => "\{r}:\{c}", st) |> ignore
    },
    () => None,
    width_pt=360.0,
    features~,
  )
  f.frame()

  let bytes0 = f.driver.encode_ax_packet_v7(1U).unwrap()
  let spans0 = ax_col_spans(bytes0)
  let y_key = @widgets.data_grid_group_key(dg_key, 0, 1UL)
  let q1_key = @widgets.data_grid_group_key(dg_key, 1, 1UL)
  assert_eq(f.ax_by_key(y_key).label, "2026")
  assert_eq(ax_span_of(f, spans0, y_key), (1, 1, 12))
  assert_eq(ax_span_of(f, spans0, q1_key), (2, 1, 3))
  assert_eq(
    ax_span_of(f, spans0, @widgets.data_grid_header_key(dg_key, 1UL)),
    (3, 1, 1),
  )

  let root_x = f.scene().abs_rect(grid.root.id()).unwrap().x
  let y_id = f.scene().find_unique_by_key(y_key)
  let cap_id = f.scene().children_ids(y_id)[0]
  f.scene().set_scroll_offset_d(grid.root.id(), 220.0, 0.0)
  f.frame()
  let cap_r = f.scene().abs_rect(cap_id).unwrap()
  assert_true(cap_r.x >= root_x + 5.0 && cap_r.x <= root_x + 12.0)
  f.driver.watch_scroll(grid.root).set_offset(0.0, 0.0)
  f.frame()

  features.pin(3UL, Left)
  f.frame()
  let spans_pin = ax_col_spans(f.driver.encode_ax_packet_v7(2U).unwrap())
  let y_left = @widgets.data_grid_group_key(dg_key, 0, 3UL)
  let y_free = @widgets.data_grid_group_key(dg_key, 0, 1UL)
  assert_eq(ax_span_of(f, spans_pin, y_left), (1, 1, 1))
  assert_eq(ax_span_of(f, spans_pin, y_free), (1, 2, 11))

  features.pin(3UL, Free)
  features.reorder(3UL, 2UL)
  features.reorder(2UL, 3UL)
  f.frame()

  let q1_now = @widgets.data_grid_group_key(dg_key, 1, 1UL)
  assert_true(f.driver.focus_id(f.scene().find_unique_by_key(q1_now)))
  f.press(@engine.vk_right, mods=@engine.mod_alt) |> ignore
  f.frame()
  let vis_ids = () => {
    features.columns.get().filter(c => !c.hidden).map(c => c.id)
  }
  assert_eq(vis_ids()[0:6].to_owned(), [4UL, 5UL, 6UL, 1UL, 2UL, 3UL])

  let apr_r = f.key_rect(@widgets.data_grid_header_key(dg_key, 4UL))
  let jun_r = f.key_rect(@widgets.data_grid_header_key(dg_key, 6UL))
  f.driver.push_pointer(apr_r.x + 10.0, apr_r.y + 10.0, Down)
  f.driver.push_pointer(jun_r.x + 20.0, jun_r.y + 10.0, Move)
  f.driver.push_pointer(jun_r.x + 20.0, jun_r.y + 10.0, Up)
  f.frame()
  assert_eq(vis_ids()[0:6].to_owned(), [5UL, 6UL, 4UL, 1UL, 2UL, 3UL])

  features.pin_group(5UL, 1, Left)
  f.frame()
  let pinned_left = features.columns
    .get()
    .filter(c => c.pin is Left)
    .map(c => c.id)
  assert_eq(pinned_left, [5UL, 6UL, 4UL])
}

///|
test "filter row updates filters, clears on Escape, and Tab reveals unmounted columns" {
  let cols = Array::makei(30, i => {
    @widgets.DataGridColumn::new(
      (i + 1).to_uint64(),
      "F\{i + 1}",
      width_pt=100.0,
    )
  })
  let f = fx(w=340.0, h=300.0)
  let filters : @signal.Signal[Map[UInt64, String]] = f.scope.signal(Map([]))
  let rows = ["alpha", "beta", "alpine", "gamma"]
  let visible = f.scope.memo(() => {
    let q = filters.get().get(1UL).unwrap_or("")
    [0, 1, 2, 3].filter(i => q.is_empty() || rows[i].contains(q))
  })
  let features = @widgets.GridFeatures::new(
    f.scope,
    cols,
    (i, id) => {
      let r = visible.get()[i]
      if id == 1UL {
        rows[r]
      } else {
        "\{r}:\{id}"
      }
    },
    filters~,
  )
  let grid = f.ui.data_grid(
    f.scope,
    f.root,
    dg_key,
    cols,
    () => visible.get().length(),
    viewport_h=120.0,
    i => (visible.get()[i] + 1).to_uint64(),
    k => visible.get().search(k.to_int() - 1),
    (s, cell, i, c, st) => {
      let r = visible.get()[i]
      let txt = if c == 0 { rows[r] } else { "\{r}:\{c + 1}" }
      f.ui.data_grid_text(s, cell, () => txt, st) |> ignore
    },
    () => None,
    width_pt=300.0,
    overscan=1,
    features~,
  )
  f.frame()

  let f1 = f.ax().filter(n => n.label == "F1" && n.role != 40U)[0]
  let f1_id : @engine.StableId = {
    idx: f1.packed.to_uint().reinterpret_as_int(),
    gen: (f1.packed >> 32).to_uint(),
  }
  let hint_id = f.scene().children_ids(f1_id)[0]
  assert_eq(f.scene().text_of(hint_id).unwrap().0, "Search")
  assert_true(f.driver.push_ax_action_packed(2, f1.packed))
  f.frame()
  assert_true(f.driver.push_paste("alp"))
  f.frame()
  assert_eq(f.scene().text_of(hint_id).unwrap().0, "")
  assert_eq(filters.get().get(1UL), Some("alp"))
  assert_eq(grid.body.total_rows(), 2)

  for _ in 0..<8 {
    f.step_key(@engine.vk_tab)
  }
  assert_true(f.driver.watch_scroll(grid.root).offset().0 > 400.0)
  let focused_pk = (f.focused().gen.to_uint64() << 32) |
    f.focused().idx.to_uint64()
  let focused_ax = f.ax().filter(n => n.packed == focused_pk)[0]
  assert_eq(focused_ax.label, "F9")

  f.driver.watch_scroll(grid.root).set_offset(0.0, 0.0)
  f.frame()
  let f1_back = f.ax().filter(n => n.label == "F1" && n.role != 40U)[0]
  assert_eq(f1_back.value, "alp")
  assert_true(f.driver.push_ax_action_packed(2, f1_back.packed))
  f.frame()
  f.step_key(@engine.vk_escape)
  assert_eq(filters.get().get(1UL), None)
  assert_eq(grid.body.total_rows(), 4)
  f.step_key(@engine.vk_escape)
  assert_eq(f.focused(), grid.body.id())
}

///|
test "double-clicking or pressing Return on a resize divider fits column width within bounds and standalone header mounts all columns" {
  let cols = [
    @widgets.DataGridColumn::new(1UL, "ID", width_pt=60.0, sortable=true),
    @widgets.DataGridColumn::new(2UL, "Code", width_pt=240.0, sortable=true),
    @widgets.DataGridColumn::new(3UL, "Custom", width_pt=80.0, sortable=true),
  ]
  let f = fx(w=640.0, h=360.0)
  let sizes : @signal.Signal[Map[UInt64, Float]] = f.scope.signal(Map([]))
  let vals = (r : Int32, id : UInt64) => {
    match id {
      1UL => "wide-production-build-identifier-\{r}"
      2UL => "ok"
      _ => "x"
    }
  }
  let features = @widgets.GridFeatures::new(f.scope, cols, vals)
  let _ = f.ui.data_grid(
    f.scope,
    f.root,
    dg_key,
    cols,
    () => 500,
    viewport_h=120.0,
    r => (r + 1).to_uint64(),
    k => Some(k.to_int() - 1),
    (s, cell, r, c, st) => {
      f.ui.data_grid_text(s, cell, () => vals(r, cols[c].id), st) |> ignore
    },
    () => None,
    width_pt=600.0,
    column_sizes=sizes,
    min_column_width=id => if id == 2UL { 56.0 } else { 0.0 / 0.0 },
    resize_limit=id => if id == 1UL { 210.0 } else { 320.0 },
    fit_width=id => if id == 3UL { Some(188.0) } else { None },
    features~,
  )
  f.frame()

  let tap = (col_id : UInt64, ns : UInt64) => {
    let hr = f.key_rect(@widgets.data_grid_resize_key(dg_key, col_id))
    let (x, y) = (hr.x + hr.w * 0.5, hr.y + hr.h * 0.5)
    f.driver.push_pointer(x, y, Down, now_ns=ns)
    f.driver.push_pointer(x, y, Up, now_ns=ns + 10_000_000UL)
    f.frame()
  }

  tap(1UL, 100_000_000UL)
  assert_eq(sizes.get().get(1UL), None)
  tap(1UL, 800_000_000UL)
  assert_eq(sizes.get().get(1UL), None)

  tap(1UL, 1_000_000_000UL)
  tap(1UL, 1_180_000_000UL)
  let w1 = sizes.get().get(1UL).unwrap()
  assert_true(w1 > 120.0 && w1 <= 210.0)

  let h2 = @widgets.data_grid_resize_key(dg_key, 2UL)
  assert_true(f.driver.focus_id(f.scene().find_unique_by_key(h2)))
  f.step_key(@engine.vk_return)
  let w2 = sizes.get().get(2UL).unwrap()
  assert_true(w2 >= 56.0 && w2 < 120.0)

  tap(3UL, 2_000_000_000UL)
  tap(3UL, 2_120_000_000UL)
  assert_eq(sizes.get().get(3UL), Some(188.0))

  let many = Array::makei(90, i => {
    @widgets.DataGridColumn::new((i + 1).to_uint64(), "H\{i}", width_pt=50.0)
  })
  let lay = @widgets.DataGridLayout::new(f.scope, many, () => 300.0)
  let _ = f.ui.data_grid_header(f.scope, f.root, 0xBEEFUL, lay, () => None, _ => {
    ()
  })
  f.frame()
  assert_true(
    f
    .scene()
    .find_by_key(@widgets.data_grid_header_key(0xBEEFUL, 90UL))
    .is_present(),
  )
}

///|
test "pinned inner-edge dividers track underflow and group runs leave a gap between adjacent span rules" {
  let cols = Array::makei(12, i => {
    @widgets.DataGridColumn::new(
      (i + 1).to_uint64(),
      "C\{i + 1}",
      width_pt=80.0,
    )
  })
  let f = fx(w=420.0, h=240.0)
  let groups = (id : UInt64) => {
    if id is (2UL..<=4UL) {
      ["Q1"]
    } else if id is (5UL..<=7UL) {
      ["Q2"]
    } else {
      []
    }
  }
  let features = @widgets.GridFeatures::new(
    f.scope,
    cols,
    (r, id) => "\{r}:\{id}",
    header_groups=groups,
  )
  features.pin(1UL, Left)
  features.pin(12UL, Right)
  let grid = f.ui.data_grid(
    f.scope,
    f.root,
    dg_key,
    cols,
    () => 10,
    viewport_h=120.0,
    r => (r + 1).to_uint64(),
    k => Some(k.to_int() - 1),
    (s, cell, r, c, st) => {
      f.ui.data_grid_text(s, cell, () => "\{r}:\{c}", st) |> ignore
    },
    () => None,
    width_pt=400.0,
    features~,
  )
  f.frame()

  let q1 = f
    .scene()
    .find_unique_by_key(@widgets.data_grid_group_key(dg_key, 0, 2UL))
  let q2 = f
    .scene()
    .find_unique_by_key(@widgets.data_grid_group_key(dg_key, 0, 5UL))
  let b1 = f.scene().abs_rect(f.scene().children_ids(q1)[1]).unwrap()
  let b2 = f.scene().abs_rect(f.scene().children_ids(q2)[1]).unwrap()
  assert_true(b1.w > 200.0 && b2.w > 200.0)
  assert_true(b2.x - (b1.x + b1.w) >= 8.0)

  let row0 = grid.body.row_id(0).unwrap()
  let edges = () => {
    let ch = f.scene().children_ids(row0)
    (f.scene().abs_rect(ch[3]).unwrap().w, f.scene().abs_rect(ch[4]).unwrap().w)
  }
  assert_eq(edges(), (0.0, 1.0))
  f.driver.watch_scroll(grid.root).set_offset(120.0, 0.0)
  f.frame()
  assert_eq(edges(), (1.0, 1.0))
  f.driver.watch_scroll(grid.root).set_offset(9999.0, 0.0)
  f.frame()
  assert_eq(edges(), (1.0, 0.0))
}
