///|
fn[T : @engine.TextLayoutPort, P : @engine.IconPort] elm_fixture(
  workload : Workload,
  shaper : T,
  icons : P,
  caps : UInt32,
  submit : (FixedArray[Byte], FixedArray[Byte]) -> @engine.SubmitResult,
) -> BenchFixture {
  match workload {
    W2 =>
      elm_runtime(
        {
          update: (_, bucket) => bucket,
          view: elm_list_view,
          on_host: _ => None,
        },
        0,
        (rt, input) => {
          if input is Scroll(y) {
            rt.request_scroll(list_key, 0.0, y)
          }
        },
        shaper,
        icons,
        caps,
        submit,
      )
    W8 =>
      elm_runtime(
        {
          update: (cells : Array[String], edit : (Int32, String)) => {
            let (index, value) = edit
            cells[index] = value
            cells
          },
          view: elm_grid_view,
          on_host: _ => None,
        },
        Array::makei(grid_rows * grid_columns, i => i.to_string()),
        (rt, input) => {
          if input is ChangeCell(index, value) {
            rt.dispatch_msg((index, value))
          }
        },
        shaper,
        icons,
        caps,
        submit,
      )
    W3 | W5 | W6 => elm_editor_fixture(workload, shaper, icons, caps, submit)
  }
}

///|
fn[S, M, T : @engine.TextLayoutPort, P : @engine.IconPort] elm_runtime(
  app : @element.App[S, M],
  initial : S,
  write : (@element.Runtime[S, M], BenchInput) -> Unit,
  shaper : T,
  icons : P,
  caps : UInt32,
  submit : (FixedArray[Byte], FixedArray[Byte]) -> @engine.SubmitResult,
) -> BenchFixture {
  let rt = @element.Runtime::new(
    app,
    initial,
    viewport_w,
    viewport_h,
    scale,
    clear_color~,
  )
  rt.set_host_caps(caps)
  let host = @element.NoopHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  {
    scene: rt.scene(),
    step: (input, now_ns) => {
      write(rt, input)
      rt.frame_with_host_ext([], now_ns, shaper, icons, host, clip, submit)
    },
    dispose: () => rt.dispose(shaper, icons),
    ime: () => None,
  }
}

///|
fn elm_list_view(bucket : Int32) -> @element.Element[Int32] {
  @element.div()
  .key(root_key)
  .w_pt(viewport_w)
  .h_pt(viewport_h)
  .col()
  .overflow(Clip)
  .children([
    @element.virtual_list(
      list_key,
      list_rows,
      list_row_h,
      viewport_h.to_double(),
      bucket,
      bucket => bucket,
      row => {
        @element.div()
        .col()
        .children([
          @element.div()
          .row()
          .align_items(Center)
          .flex_grow(1.0)
          .gap(list_row_gap)
          .children([
            @element.text(list_label(row), size_pt=12.0, wrap=false).key(
              list_label_key(row),
            ),
          ]),
        ])
      },
    ),
  ])
}

///|
fn elm_grid_view(cells : Array[String]) -> @element.Element[(Int32, String)] {
  @element.div()
  .key(root_key)
  .w_pt(viewport_w)
  .h_pt(viewport_h)
  .col()
  .overflow(Clip)
  .children(
    Array::makei(grid_rows, row => {
      @element.div()
      .key(grid_row_key(row))
      .row()
      .h_pt(cell_height)
      .children(
        Array::makei(grid_columns, column => {
          @element.text(
            cells[row * grid_columns + column],
            size_pt=8.0,
            wrap=false,
          )
          .key(cell_key(row, column))
          .w_pt(cell_width)
          .h_pt(cell_height)
        }),
      )
    }),
  )
}
