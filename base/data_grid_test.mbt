///|
test "DataGrid: update clamps, activates, and toggles sort; model round-trips" {
  let row_key = fn(row) { [90UL, 70UL, 50UL][row] }
  let initial = @base.DataGridModel::new(bucket=3)
  let (first, _) = @base.data_grid_update(initial, SetActive(-1), 3, row_key)
  assert_eq(first.active_key, Some(90UL))
  let (last, _) = @base.data_grid_update(first, SetActive(3), 3, row_key)
  assert_eq(last.active_key, Some(50UL))
  let (empty, _) = @base.data_grid_update(last, SetActive(0), 0, row_key)
  assert_eq(empty.active_key, None)

  let (selected, activation) = @base.data_grid_update(
    empty,
    Activate(1),
    3,
    row_key,
  )
  assert_eq(activation, Activated(70UL, 1))
  assert_eq(selected.active_key, Some(70UL))
  assert_eq(selected.selected_key, Some(70UL))
  for row in [-1, 3] {
    assert_eq(
      @base.data_grid_update(selected, Activate(row), 3, row_key),
      (selected, Idle),
    )
  }
  let (clicked, click_outcome) = @base.data_grid_update(
    empty,
    Click(50UL, 2),
    3,
    row_key,
  )
  assert_eq(click_outcome, Activated(50UL, 2))
  assert_eq(clicked.selected_key, Some(50UL))
  for stale in [(90UL, 1), (70UL, 3), (70UL, -1)] {
    let (k, row) = stale
    assert_eq(
      @base.data_grid_update(selected, Click(k, row), 3, row_key),
      (selected, Idle),
    )
  }

  let asc : @base.DataGridSort = { column: 10UL, dir: Ascending, }
  let (sorted, sort_outcome) = @base.data_grid_update(
    selected,
    ToggleSort(10UL),
    3,
    row_key,
  )
  assert_eq(sort_outcome, SortChanged(asc))
  assert_eq(sorted.sort, Some(asc))
  let desc : @base.DataGridSort = { column: 10UL, dir: Descending, }
  let (flipped, flip_outcome) = @base.data_grid_update(
    sorted,
    ToggleSort(10UL),
    3,
    row_key,
  )
  assert_eq(flip_outcome, SortChanged(desc))
  assert_eq(flipped.sort, Some(desc))
  assert_eq(
    @base.data_grid_update(flipped, ToggleSort(10UL), 3, row_key),
    (sorted, SortChanged(asc)),
  )
  let other_asc : @base.DataGridSort = { column: 20UL, dir: Ascending, }
  let (switched, switch_outcome) = @base.data_grid_update(
    flipped,
    ToggleSort(20UL),
    3,
    row_key,
  )
  assert_eq(switch_outcome, SortChanged(other_asc))
  assert_eq(switched, { ..selected, sort: Some(other_asc), })
  let decoded : @base.DataGridModel = @json.from_json(
    @json.ToJson::to_json(switched),
  )
  assert_eq(decoded, switched)
}

///|
test "DataGrid: two flex columns split the nonnegative width remaining after fixed columns" {
  let columns = [
    @base.DataGridColumn::new(1UL, "Fixed A", width_pt=40.0),
    @base.DataGridColumn::new(2UL, "Flex A"),
    @base.DataGridColumn::new(3UL, "Fixed B", width_pt=20.0),
    @base.DataGridColumn::new(4UL, "Flex B", width_pt=-1.0),
  ]
  assert_eq(@base.data_grid_column_widths(columns, 160.0), [
    40.0, 50.0, 20.0, 50.0,
  ])
  assert_eq(@base.data_grid_column_widths(columns, 50.0), [40.0, 0.0, 20.0, 0.0])
}

///|
let dg_key : UInt64 = @element.hash_key_str("data-grid-test")

///|
fn dg_key_event(
  keycode : UInt32,
  time : UInt64,
  interps : Array[@engine.KeyInterp],
) -> @engine.HostEvent {
  Key(1U, time, keycode, 0U, Down, false, false, 0U, 0UL, "", interps)
}

///|
fn dg_click(x : Float, y : Float, time : UInt64) -> Array[@engine.HostEvent] {
  [
    Pointer(1U, time, 1U, Down, Primary, 0U, x, y),
    Pointer(1U, time + 10UL, 1U, Up, Primary, 0U, x, y),
  ]
}

///|
priv struct DgState {
  model : @base.DataGridModel
  rows : Array[UInt64]
  indices : Map[UInt64, Int32]
  outcomes : Array[@base.DataGridOutcome]
}

///|
fn dg_indices(rows : Array[UInt64]) -> Map[UInt64, Int32] {
  let indices : Map[UInt64, Int32] = Map([], capacity=rows.length())
  for i, key in rows {
    indices[key] = i
  }
  indices
}

///|
fn dg_app() -> @element.App[DgState, @base.DataGridEvent] {
  let theme = @base.Theme::dark()
  let columns = [
    @base.DataGridColumn::new(10UL, "ID", sortable=true),
    @base.DataGridColumn::new(20UL, "Rank", sortable=true),
    @base.DataGridColumn::new(30UL, "Status"),
  ]
  {
    update: fn(st, ev) {
      let (model, outcome) = @base.data_grid_update(
        st.model,
        ev,
        st.rows.length(),
        row => st.rows[row],
      )
      match outcome {
        Idle => { ..st, model, }
        Activated(_, _) => { ..st, model, outcomes: st.outcomes + [outcome], }
        SortChanged(sort) => {
          let rows = st.rows.copy()
          rows.sort_by((a, b) => {
            if sort.dir is Ascending {
              a.compare(b)
            } else {
              b.compare(a)
            }
          })
          {
            model,
            rows,
            indices: dg_indices(rows),
            outcomes: st.outcomes + [outcome],
          }
        }
      }
    },
    view: fn(st) {
      @base.data_grid_view(
        st.model,
        ev => ev,
        theme,
        dg_key,
        columns,
        st.rows.length(),
        168.0,
        row => st.rows[row],
        key => st.indices.get(key),
        (row, col, selected) => {
          @base.data_grid_text_cell(
            if col == 2 {
              "Ready"
            } else {
              "\{st.rows[row]}"
            },
            theme,
            selected~,
          )
        },
        row_label=row => "Record \{st.rows[row]}",
        width_pt=320.0,
      )
    },
    on_host: fn(_) { None },
  }
}

///|
priv struct DgHarness {
  rt : @element.Runtime[DgState, @base.DataGridEvent]
  shaper : @engine.DeterministicMetricsShaper
  host : @element.RecordingHostOutbound
  clip : @element.MemoryClipboard
  mut time : UInt64
}

///|
fn DgHarness::new(
  rows~ : Array[UInt64] = [90UL, 70UL, 50UL, 30UL, 10UL],
) -> DgHarness raise {
  let rt = @element.Runtime::new(
    dg_app(),
    {
      model: @base.DataGridModel::new(),
      rows,
      indices: dg_indices(rows),
      outcomes: [],
    },
    320.0,
    220.0,
    1.0,
  )
  let h = {
    rt,
    shaper: @engine.DeterministicMetricsShaper::new(),
    host: @element.RecordingHostOutbound::new(),
    clip: @element.MemoryClipboard::new(),
    time: 1000UL,
  }
  h.frame([])
  h
}

///|
fn DgHarness::frame(
  self : DgHarness,
  events : Array[@engine.HostEvent],
) -> Unit raise {
  let result = self.rt.frame_with_host(
    events,
    self.time,
    self.shaper,
    self.host,
    self.clip,
    fn(_) { Accepted },
  )
  assert_true(result is None || result is Some(Accepted))
  self.time += 1000UL
}

///|
fn DgHarness::press(
  self : DgHarness,
  code : UInt32,
  interps~ : Array[@engine.KeyInterp] = [],
) -> Unit raise {
  self.frame([dg_key_event(code, self.time, interps)])
}

///|
fn DgHarness::tab_into_body(self : DgHarness) -> Unit raise {
  for _ in 0..<3 {
    self.press(48U)
  }
}

///|
fn DgHarness::id(self : DgHarness, key : UInt64) -> @engine.StableId {
  self.rt.scene().find_unique_by_key(key)
}

///|
fn DgHarness::click_id_header(self : DgHarness) -> Unit raise {
  let id = self.id(@base.data_grid_header_key(dg_key, 10UL))
  let r = self.rt.scene().abs_rect(id).unwrap()
  self.frame(dg_click(r.x + r.w / 2.0, r.y + r.h / 2.0, self.time))
}

///|
test "DataGrid: Tab visits headers then the body, Down and Return activate, and header click sorts" {
  let h = DgHarness::new()
  for col in [10UL, 20UL] {
    h.press(48U)
    let id = h.id(@base.data_grid_header_key(dg_key, col))
    assert_true(id.is_present())
    assert_eq(h.rt.scene().focused_id(), id)
  }
  h.press(48U)
  let body = h.id(@base.data_grid_list_key(dg_key))
  assert_true(body.is_present())
  assert_eq(h.rt.scene().focused_id(), body)

  h.press(125U, interps=[Selector(4U)])
  assert_eq(h.rt.state().model.active_key, Some(90UL))
  assert_eq(h.rt.state().model.selected_key, None)
  h.press(36U, interps=[Selector(7U)])
  assert_eq(h.rt.state().model.selected_key, Some(90UL))
  assert_eq(h.rt.state().outcomes, [Activated(90UL, 0)])

  h.click_id_header()
  assert_eq(h.rt.state().outcomes, [
    Activated(90UL, 0),
    SortChanged({ column: 10UL, dir: Ascending, }),
  ])
  let audit = h.rt.audit_last_accepted()
  assert_eq(audit.hard_count(), 0)
  assert_eq(audit.warn_count(), 0)
}

///|
test "DataGrid: Down follows the active key's new row after sorting" {
  let h = DgHarness::new()
  h.tab_into_body()
  h.press(125U, interps=[Selector(4U)])
  h.press(125U, interps=[Selector(4U)])
  h.press(36U, interps=[Selector(7U)])
  assert_eq(h.rt.state().outcomes, [Activated(70UL, 1)])

  h.click_id_header()
  assert_eq(h.rt.state().indices.get(70UL), Some(3))
  assert_eq(h.rt.state().model.active_key, Some(70UL))
  assert_eq(h.rt.state().model.selected_key, Some(70UL))

  h.press(48U)
  h.press(48U)
  assert_eq(h.rt.scene().focused_id(), h.id(@base.data_grid_list_key(dg_key)))
  h.press(125U, interps=[Selector(4U)])
  assert_eq(h.rt.state().model.active_key, Some(90UL))
  assert_eq(h.rt.state().model.selected_key, Some(70UL))
}

///|
test "DataGrid: 100k rows stay virtualized while Down reveals the active row" {
  let h = DgHarness::new(rows=Array::makei(100_000, i => i.to_uint64()))
  let body_key = @base.data_grid_list_key(dg_key)
  let scene = h.rt.scene()
  let (_, total, _, _, _, mounted) = scene
    .virtual_list_state(h.id(body_key))
    .unwrap()
  assert_eq(total, 100_000)
  assert_true(mounted > 0 && mounted < 60)

  h.tab_into_body()
  for _ in 0..<20 {
    h.press(125U, interps=[Selector(4U)])
  }
  assert_eq(h.rt.state().model.active_key, Some(19UL))
  let body = h.id(body_key)
  let (_, scroll_y) = scene.scroll_offset_d(body).unwrap()
  assert_true(scroll_y > 0.0)
  let (_, _, _, _, _, mounted_after_scroll) = scene
    .virtual_list_state(body)
    .unwrap()
  assert_true(mounted_after_scroll > 0 && mounted_after_scroll < 60)
}

///|
test "DataGrid: AX reports List, Row, sortable Button and static header text" {
  let h = DgHarness::new()
  h.rt.set_ax_capture(true)
  h.click_id_header()
  let snap = h.rt.capture_ax_snapshot().unwrap()
  let list = snap.nodes.search_by(n => n.role is List).unwrap()
  assert_eq(snap.nodes[list].row_count, 5)
  assert_true(
    snap.nodes.any(n => {
      n.parent_idx == list && n.role is Row && n.label == "Record 10"
    }),
  )
  assert_true(
    snap.nodes.any(n => n.role is Button && n.label == "ID, sorted ascending"),
  )
  assert_true(snap.nodes.any(n => n.role is StaticText && n.label == "Status"))
  assert_true(
    !snap.nodes.any(n => n.role is Button && n.label.contains("Status")),
  )
}

///|
test "DataGrid: a click pressed before an external re-sort does not activate the row that moved under it" {
  let h = DgHarness::new()
  let row = h.id(
    @element.virtual_list_row_key(@base.data_grid_list_key(dg_key), 0),
  )
  let r = h.rt.scene().abs_rect(row).unwrap()
  let events = dg_click(r.x + r.w / 2.0, r.y + r.h / 2.0, h.time)
  h.frame([events[0]])
  assert_eq(h.rt.state().rows[0], 90UL)
  h.rt.dispatch_msg(ToggleSort(10UL))
  h.frame([])
  assert_eq(h.rt.state().rows[0], 10UL)
  h.frame([events[1]])
  assert_eq(h.rt.state().model.selected_key, None)
  assert_true(!h.rt.state().outcomes.any(o => o is Activated(_, _)))
}

///|
#derive(Eq, Debug)
priv enum DgRecMsg {
  Grid(@base.DataGridEvent)
  RowContext(Int32, Float, Float)
}

///|
fn dg_record_harness(
  columns : Array[@base.DataGridColumn],
  width_pt : Float,
) -> (@element.Runtime[Array[DgRecMsg], DgRecMsg], DgHarnessIo) raise {
  let theme = @base.Theme::dark()
  let app : @element.App[Array[DgRecMsg], DgRecMsg] = {
    update: (st, msg) => st + [msg],
    view: _ => {
      @element.div()
      .col()
      .child(
        @base.data_grid_view(
          @base.DataGridModel::new(),
          ev => Grid(ev),
          theme,
          dg_key,
          columns,
          2,
          80.0,
          row => row.to_uint64(),
          _ => None,
          (row, _, selected) => {
            @base.data_grid_text_cell("\{row}", theme, selected~)
          },
          on_row_context=(row, x, y) => RowContext(row, x, y),
          width_pt~,
        ),
      )
    },
    on_host: _ => None,
  }
  let rt = @element.Runtime::new(app, [], 400.0, 200.0, 1.0)
  let io = {
    shaper: @engine.DeterministicMetricsShaper::new(),
    host: @element.RecordingHostOutbound::new(),
    clip: @element.MemoryClipboard::new(),
    time: 1000UL,
  }
  io.frame(rt, [])
  (rt, io)
}

///|
priv struct DgHarnessIo {
  shaper : @engine.DeterministicMetricsShaper
  host : @element.RecordingHostOutbound
  clip : @element.MemoryClipboard
  mut time : UInt64
}

///|
fn[S, M] DgHarnessIo::frame(
  self : DgHarnessIo,
  rt : @element.Runtime[S, M],
  events : Array[@engine.HostEvent],
) -> Unit raise {
  let result = rt.frame_with_host(
    events,
    self.time,
    self.shaper,
    self.host,
    self.clip,
    fn(_) { Accepted },
  )
  assert_true(result is None || result is Some(Accepted))
  self.time += 1000UL
}

///|
test "DataGrid: fixed columns wider than the grid are clipped for hit-testing" {
  let (rt, io) = dg_record_harness(
    [
      @base.DataGridColumn::new(10UL, "ID", width_pt=120.0),
      @base.DataGridColumn::new(20UL, "Rank", width_pt=100.0, sortable=true),
    ],
    150.0,
  )
  let scene = rt.scene()
  let header = scene
    .abs_rect(
      scene.find_unique_by_key(@base.data_grid_header_key(dg_key, 20UL)),
    )
    .unwrap()
  let grid = scene.abs_rect(scene.find_unique_by_key(dg_key)).unwrap()
  assert_eq(grid.w, 150.0)
  io.frame(
    rt,
    dg_click(grid.x + grid.w + 20.0, header.y + header.h / 2.0, io.time),
  )
  assert_eq(rt.state(), [])
  io.frame(rt, dg_click(grid.x + 140.0, header.y + header.h / 2.0, io.time))
  assert_eq(rt.state(), [Grid(ToggleSort(20UL))])
}

///|
test "DataGrid: secondary click on a row reports the row and press position" {
  let (rt, io) = dg_record_harness(
    [@base.DataGridColumn::new(10UL, "ID", sortable=true)],
    200.0,
  )
  let scene = rt.scene()
  let r = scene
    .abs_rect(
      scene.find_unique_by_key(
        @element.virtual_list_row_key(@base.data_grid_list_key(dg_key), 1),
      ),
    )
    .unwrap()
  let x = r.x + 30.0
  let y = r.y + r.h / 2.0
  io.frame(rt, [Pointer(1U, io.time, 1U, Down, Secondary, 0U, x, y)])
  assert_eq(rt.state(), [RowContext(1, x, y)])
}
