///|
fn[T : @engine.TextLayoutPort] signal_fixture(
  workload : Workload,
  shaper : T,
  submit : (FixedArray[Byte], FixedArray[Byte]) -> @engine.SubmitResult,
) -> BenchFixture {
  if workload is (W3 | W5 | W6) {
    return signal_editor_fixture(workload, shaper, submit)
  }
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w~,
    viewport_h~,
  )
  let scene = driver.scene()
  let root = driver
    .mount_root(root_key, layout={
      ..@engine.LayoutStyle::default()
      .with_w(Pt(viewport_w))
      .with_h(Pt(viewport_h)),
      direction: Column,
    })
    .unwrap()
  let write = match workload {
    W2 => mount_signal_list(driver, root)
    W8 => mount_signal_grid(root)
    _ => abort("expected a list or grid workload")
  }
  {
    scene,
    step: (input, _) => {
      write(input)
      match
        driver.begin_frame(viewport_w, viewport_h, scale, clear_color, shaper) {
        Staged(_) => {
          let result = submit(driver.staged_packet().unwrap(), [])
          driver.on_submit_result(result)
          Some(result)
        }
        _ => None
      }
    },
    ime: () => None,
    dispose: () => {
      scene.release_all_shapes(shaper)
      driver.root_scope().dispose()
    },
  }
}

///|
fn mount_signal_list(
  driver : @signal.SceneDriver,
  root : @signal.NodeHandle,
) -> (BenchInput) -> Unit {
  let list = @signal.mount_virtual_list(
    root.scope(),
    root,
    list_key,
    row_h=list_row_h,
    viewport_h=viewport_h.to_double(),
    () => list_rows,
    (scope, row, index) => {
      let inner = @signal.NodeHandle::box(
        scope,
        row.scene(),
        @signal.virtual_list_row_key(row.key(), 0),
        layout=list_row_inner_layout(),
      )
      ignore(row.append(inner))
      let text = @signal.NodeHandle::text(
        scope,
        row.scene(),
        list_label_key(index),
        list_label(index),
        style={
          ..@engine.TextStyle::default(),
          font_size_pt: 12.0,
          wrap: false,
        },
      )
      ignore(inner.append(text))
    },
  )
  driver.track_virtual_list(list)
  input => {
    if input is Scroll(y) {
      ignore(driver.scene().apply_scroll_request(list.id(), 0.0, y))
    }
  }
}

///|
fn mount_signal_grid(root : @signal.NodeHandle) -> (BenchInput) -> Unit {
  let scene = root.scene()
  let scope = root.scope()
  let cells = Array(capacity=grid_rows * grid_columns)
  for row in 0..<grid_rows {
    let row_node = @signal.NodeHandle::box(scope, scene, grid_row_key(row), layout={
      ..@engine.LayoutStyle::default().with_h(Pt(cell_height)),
      direction: Row,
    })
    ignore(root.append(row_node))
    for column in 0..<grid_columns {
      let value = (row * grid_columns + column).to_string()
      let cell = scope.signal(value)
      cells.push(cell)
      let text = @signal.NodeHandle::text(
        scope,
        scene,
        cell_key(row, column),
        value,
        layout=@engine.LayoutStyle::default()
          .with_w(Pt(cell_width))
          .with_h(Pt(cell_height)),
        style={
          ..@engine.TextStyle::default(),
          font_size_pt: 8.0,
          wrap: false,
        },
      )
      text.bind_text(() => cell.get())
      ignore(row_node.append(text))
    }
  }
  input => if input is ChangeCell(index, value) { cells[index].set(value) }
}
