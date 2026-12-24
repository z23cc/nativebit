///|
fn make_wb_plan(
  sc : @signal.Scope,
  cols : Array[DataGridColumn],
  states : @signal.Signal[Array[GridColumnState]],
  avail : @signal.Signal[Float],
  groups? : (UInt64) -> Array[String],
  resize? : GridResize,
  order_runs~ : Ref[Int32] = Ref(0),
  geom_runs~ : Ref[Int32] = Ref(0),
) -> ColumnPlan {
  let src : Map[UInt64, Int32] = Map([], capacity=cols.length())
  for i, c in cols {
    src[c.id] = i
  }
  let av = sc.memo(() => {
    let w = avail.get()
    if w.is_finite() {
      w.max(0.0)
    } else {
      0.0
    }
  })
  let order = sc.memo(() => {
    order_runs.val += 1
    build_column_order(src, states.get(), groups)
  })
  let geom = sc.memo(() => {
    geom_runs.val += 1
    build_column_geom(cols, order.get(), av.get(), None, resize)
  })
  { source_by_id: src, order, geom, }
}

///|
test "column plan window, hit_x and reveal_delta mirror cleanly between LTR and RTL" {
  let graph = @signal.Graph::new()
  let sc = @signal.Scope::root(graph)
  let cols = Array::makei(12, i => {
    let w : Float = if i == 0 {
      90.0
    } else if i == 11 {
      80.0
    } else {
      100.0 + Float::from_int(i % 3 * 20)
    }
    DataGridColumn::new((i + 1).to_uint64(), "C\{i}", width_pt=w)
  })
  let states = sc.signal(
    cols.mapi((i, c) => {
      let pin : GridPin = if i == 0 {
        Left
      } else if i == 11 {
        Right
      } else {
        Free
      }
      { id: c.id, pin, hidden: i == 5, }
    }),
  )
  let avail = sc.signal(450.0F)
  let plan = make_wb_plan(sc, cols, states, avail)
  let g = plan.geom.get()
  let vw = 450.0
  let max_x = g.sheet_w - vw
  assert_true(max_x > 400.0)

  let ltr : @engine.WritingDirection = Ltr
  let rtl : @engine.WritingDirection = Rtl
  for isx in [0.0, 75.0, 240.0, 510.0, max_x] {
    let phys_ltr = isx
    let phys_rtl = max_x - isx
    let w_ltr = plan.window(
      ltr.offset(phys_ltr, max_x),
      vw,
      overscan=1,
      stride=2,
    )
    let w_rtl = plan.window(
      rtl.offset(phys_rtl, max_x),
      vw,
      overscan=1,
      stride=2,
    )
    assert_eq(w_ltr, w_rtl)

    for px in [0.5, 45.0, 89.5, 90.5, 180.0, 369.5, 370.5, 449.5] {
      let h_ltr = plan.hit_x(px, ltr.offset(phys_ltr, max_x), vw, ltr)
      let h_rtl = plan.hit_x(vw - px, rtl.offset(phys_rtl, max_x), vw, rtl)
      assert_eq(h_ltr, h_rtl)
      assert_true(h_ltr is Some(_))
    }
    assert_eq(plan.hit_x(-0.1, isx, vw, ltr), None)
    assert_eq(plan.hit_x(vw, isx, vw, ltr), None)
    assert_eq(plan.hit_x(-0.1, isx, vw, rtl), None)
    assert_eq(plan.hit_x(vw, isx, vw, rtl), None)

    for col in 0..<plan.order.get().cols.length() {
      let d_ltr = plan.reveal_delta(col, ltr.offset(phys_ltr, max_x), vw)
      let d_rtl = plan.reveal_delta(col, rtl.offset(phys_rtl, max_x), vw)
      assert_eq(d_ltr, d_rtl)
      if col == 0 || col == plan.order.get().cols.length() - 1 {
        assert_eq(d_ltr, 0.0)
      } else {
        let next_ltr = plan.reveal_delta(col, isx + d_ltr, vw)
        let next_rtl = plan.reveal_delta(
          col,
          rtl.offset(phys_rtl - d_rtl, max_x),
          vw,
        )
        assert_true(next_ltr.abs() < 1.0e-9)
        assert_true(next_rtl.abs() < 1.0e-9)
      }
    }
  }

  let nan = 0.0 / 0.0
  let inf = 1.0 / 0.0
  let w_nan = plan.window(nan, nan)
  assert_true(w_nan.0 >= 1 && w_nan.1 <= 10)
  for dir in ([Ltr, Rtl] : Array[@engine.WritingDirection]) {
    assert_eq(plan.hit_x(nan, 0.0, vw, dir), None)
    assert_eq(plan.hit_x(inf, 0.0, vw, dir), None)
    assert_eq(plan.hit_x(10.0, 0.0, -5.0, dir), None)
  }
  assert_true(plan.reveal_delta(3, nan, inf).is_finite())
}

///|
test "column plan resize recomputes geometry without rebuilding 10,000-column order" {
  let graph = @signal.Graph::new()
  let sc = @signal.Scope::root(graph)
  let cols = Array::makei(10000, i => {
    DataGridColumn::new((i + 1).to_uint64(), "C\{i}", width_pt=120.0)
  })
  let states = sc.signal(
    cols.mapi((i, c) => {
      let pin : GridPin = if i == 0 {
        Left
      } else if i == 9999 {
        Right
      } else {
        Free
      }
      { id: c.id, pin, hidden: false, }
    }),
  )
  let sizes : @signal.Signal[Map[UInt64, Float]] = sc.signal(Map([]))
  let preview : @signal.Signal[(UInt64, Float)?] = sc.signal(None)
  let resize : GridResize = {
    sizes,
    preview,
    min_limit: _ => 48.0,
    limit: _ => 4096.0,
    fit: Ref(_ => None),
  }
  let (order_runs, geom_runs) = (Ref(0), Ref(0))
  let plan = make_wb_plan(
    sc,
    cols,
    states,
    sc.signal(640.0F),
    groups=id => ["Y\{id.to_int() / 12}", "Q\{id.to_int() % 12 / 3}"],
    resize~,
    order_runs~,
    geom_runs~,
  )
  assert_eq(plan.geom.get().total_w, 1200000.0)
  assert_eq((order_runs.val, geom_runs.val), (1, 1))

  for step in 1..<=8 {
    preview.set(Some((2UL, 120.0 + Float::from_int(step * 10))))
    assert_eq(plan.geom.get().total_w, 1200000.0 + (step * 10).to_double())
  }
  preview.set(None)
  sizes.set({ 2UL: 200.0 })
  assert_eq(plan.geom.get().total_w, 1200080.0)
  assert_eq(order_runs.val, 1)
  assert_true(geom_runs.val > 8)
}

///|
test "column plan header group runs split cleanly across pin zones" {
  let graph = @signal.Graph::new()
  let sc = @signal.Scope::root(graph)
  let mos = ["Jan", "Feb", "Mar", "Apr", "May", "Jun"]
  let cols = mos.mapi((i, m) => {
    DataGridColumn::new((i + 1).to_uint64(), m, width_pt=80.0)
  })
  let states = sc.signal(
    cols.map(c => {
      let pin : GridPin = if c.id == 3UL { Left } else { Free }
      { id: c.id, pin, hidden: false, }
    }),
  )
  let plan = make_wb_plan(sc, cols, states, sc.signal(400.0F), groups=id => {
    ["2026", if id <= 3UL { "Q1" } else { "Q2" }]
  })
  let ord = plan.order.get()
  assert_eq(ord.cols.map(c => c.id), [3UL, 1UL, 2UL, 4UL, 5UL, 6UL])
  assert_eq(ord.runs[0].map(r => (r.title, r.start, r.end, r.zone)), [
    ("2026", 0, 1, Left),
    ("2026", 1, 6, Free),
  ])
  assert_eq(ord.runs[1].map(r => (r.title, r.start, r.end, r.zone)), [
    ("Q1", 0, 1, Left),
    ("Q1", 1, 3, Free),
    ("Q2", 3, 6, Free),
  ])
}
