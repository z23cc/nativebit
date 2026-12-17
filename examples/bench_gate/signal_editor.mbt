///|
fn[T : @engine.TextLayoutPort] signal_editor_fixture(
  workload : Workload,
  shaper : T,
  submit : (FixedArray[Byte], FixedArray[Byte]) -> @engine.SubmitResult,
) -> BenchFixture {
  let (width, height) = workload.viewport()
  let graph = @signal.Graph::new()
  let driver = @signal.SceneDriver::new(
    graph,
    viewport_w=width,
    viewport_h=height,
  )
  let scene = driver.scene()
  let root = driver
    .mount_root(
      root_key,
      layout=@engine.LayoutStyle::default().with_w(Pt(width)).with_h(Pt(height)),
    )
    .unwrap()
  let scope = root.scope()
  let multiline = !(workload is W5)
  let field_box = @signal.NodeHandle::box(scope, scene, field_key, layout={
    ..@engine.LayoutStyle::default()
    .with_w(Pt(width))
    .with_h(Pt(workload.field_height())),
    direction: if multiline {
      Column
    } else {
      Row
    },
    align_items: if multiline {
      Stretch
    } else {
      Center
    },
    overflow: Clip,
  })
  ignore(root.append(field_box))
  let buffer = @signal.TextBuffer::new(
    scope,
    initial=workload.field_seed(),
    multiline~,
  )
  let field = driver
    .mount_text_field(
      scope,
      field_box,
      @element.hash_key_str("bench/editor-text"),
      buffer,
      style={
        font_size_pt: @workloads.InputSize,
        color: field_color,
        wrap: multiline,
      },
      layout={ ..@engine.LayoutStyle::default(), flex_shrink: 0.0, },
    )
    .unwrap()
  ignore(scene.set_text_target(field_box.id(), field.id()))
  let write_burst = if workload is W3 {
    mount_signal_log(root)
  } else {
    _ => ""
  }
  let list = if workload is W6 {
    Some(mount_signal_ime_list(driver, root))
  } else {
    None
  }
  let mut discard = 0
  {
    scene,
    step: (input, _) => {
      match input {
        FocusField =>
          ignore(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)))
        Burst(frame) =>
          ignore(driver.push_key(@signal.KeyInput::text(write_burst(frame))))
        TypeChar(_, ch) => ignore(driver.push_key(@signal.KeyInput::text(ch)))
        Compose => {
          ignore(
            driver.push_ime_marked(
              @workloads.W6Marked,
              session=driver.ime_session(),
              sel_start=@workloads.W6MarkedSelection,
            ),
          )
          driver.dispatch_log().reset()
        }
        Scroll(offset) =>
          if list is Some(list) {
            ignore(scene.apply_scroll_request(list.id(), 0.0, offset))
          }
        _ => ()
      }
      if scene.focused_id() == field.id() {
        // Signal's driver owns field edits. Materialize the common text overlay
        // on the matching wrapper before the driver encodes the frame.
        ignore(graph.flush())
        if scene.needs_layout() {
          scene.layout(width, height, shaper)
          scene.clear_dirty(@engine.dirty_layout)
        }
        scene.clear_all_text_overlays()
        ignore(
          scene.apply_text_edit_overlay(
            field_box.id(),
            buffer.state(),
            @engine.TextOverlayStyle::default(),
            true,
            false,
            width,
            height,
            shaper,
          ),
        )
      }
      let result = match
        driver.begin_frame(width, height, scale, clear_color, shaper) {
        Staged(_) => {
          let result = submit(driver.staged_packet().unwrap(), [])
          driver.on_submit_result(result)
          Some(result)
        }
        _ => None
      }
      for action in driver.take_actions() {
        if action is DiscardIme(_) {
          discard += 1
        }
      }
      result
    },
    dispose: () => {
      scene.release_all_shapes(shaper)
      scope.dispose()
    },
    ime: () => {
      if workload is W6 {
        Some({
          discard,
          preserved: buffer.is_composing() &&
          buffer.marked() == @workloads.W6Marked,
          dispatches: Some(bench_ime_dispatches(driver)),
        })
      } else {
        None
      }
    },
  }
}

///|
fn mount_signal_log(root : @signal.NodeHandle) -> (Int32) -> String {
  let scope = root.scope()
  let scene = root.scene()
  let layout = @engine.LayoutStyle::default().with_w(Pt(@workloads.FieldWidth))
  let list = @signal.NodeHandle::box(scope, scene, log_key, layout~)
  ignore(root.append(list))
  let labels = Array::makei(@workloads.W3AppendCount + 1, index => {
    let value = scope.signal("")
    let label = @signal.NodeHandle::text(
      scope,
      scene,
      workload_log_label_key(index),
      "",
      layout=@engine.LayoutStyle::default().with_h(Pt(@workloads.LogRowHeight)),
      style={
        ..@engine.TextStyle::default(),
        font_size_pt: @workloads.LogSize,
        wrap: false,
      },
    )
    label.bind_text(() => value.get())
    ignore(list.append(label))
    value
  })
  frame => {
    @workloads.w3_input(
      frame,
      (seq, chunk) => {
        let index = (seq - 1UL).to_int() % @workloads.W3AppendCount
        labels[index].set(chunk.strip_suffix("\n").unwrap().to_owned())
      },
      (_, diagnostic) => labels[@workloads.W3AppendCount].set(diagnostic),
    )
  }
}

///|
fn mount_signal_ime_list(
  driver : @signal.SceneDriver,
  root : @signal.NodeHandle,
) -> @signal.VirtualListHandle {
  let list = @signal.mount_virtual_list(
    root.scope(),
    root,
    list_key,
    row_h=list_row_h,
    viewport_h=@workloads.W6ListHeight.to_double(),
    () => list_rows,
    (scope, row, index) => {
      let scene = row.scene()
      let inner = @signal.NodeHandle::box(
        scope,
        scene,
        workload_row_inner_key(index),
        layout={
          ..@engine.LayoutStyle::default(),
          direction: Row,
          align_items: Center,
          flex_grow: 1.0,
          gap: 8.0,
        },
      )
      let label = @signal.NodeHandle::text(
        scope,
        scene,
        list_label_key(index),
        list_label(index),
        style={
          ..@engine.TextStyle::default(),
          font_size_pt: 12.0,
          wrap: false,
        },
      )
      ignore(row.append(inner))
      ignore(inner.append(label))
    },
  )
  driver.track_virtual_list(list)
  list
}
