///|
priv struct ElmEditorState {
  field : @engine.TextEditState
  bucket : Int32
  logs : Array[String]
  diagnostic : String
}

///|
priv enum ElmEditorMsg {
  Edit(@engine.TextEditState)
  Bucket(Int32)
  Append(@element.AppendBatch)
  Replace(String)
}

///|
fn elm_editor_update(
  state : ElmEditorState,
  msg : ElmEditorMsg,
) -> ElmEditorState {
  match msg {
    Edit(field) => { ..state, field, }
    Bucket(bucket) => { ..state, bucket, }
    Replace(diagnostic) => { ..state, diagnostic, }
    Append(batch) => {
      let logs = []
      for row in batch.text.split("\n") {
        if !row.is_empty() {
          logs.push(row.to_owned())
        }
      }
      { ..state, logs, }
    }
  }
}

///|
fn elm_editor_view(
  workload : Workload,
  state : ElmEditorState,
) -> @element.Element[ElmEditorMsg] {
  let (width, height) = workload.viewport()
  let field = @element.text_input(
      state.field,
      next => Edit(next),
      size_pt=@workloads.InputSize,
      color=field_color,
      multiline=!(workload is W5),
    )
    .key(field_key)
    .w_pt(width)
    .h_pt(workload.field_height())
  let children = match workload {
    W3 => {
      let labels = Array::makei(@workloads.W3AppendCount, index => {
        elm_log_label(index, state.logs.get(index).unwrap_or(""))
      })
      labels.push(elm_log_label(@workloads.W3AppendCount, state.diagnostic))
      [field, @element.div().key(log_key).col().w_pt(width).children(labels)]
    }
    W6 =>
      [
        field,
        @element.virtual_list(
          list_key,
          list_rows,
          list_row_h,
          @workloads.W6ListHeight.to_double(),
          state.bucket,
          bucket => Bucket(bucket),
          elm_ime_list_row,
        ),
      ]
    _ => [field]
  }
  @element.div()
  .key(root_key)
  .w_pt(width)
  .h_pt(height)
  .col()
  .overflow(Clip)
  .children(children)
}

///|
fn elm_log_label(
  index : Int32,
  label : String,
) -> @element.Element[ElmEditorMsg] {
  @element.text(label, size_pt=@workloads.LogSize, wrap=false)
  .key(workload_log_label_key(index))
  .h_pt(@workloads.LogRowHeight)
}

///|
fn elm_ime_list_row(row : Int32) -> @element.Element[ElmEditorMsg] {
  @element.div()
  .col()
  .children([
    @element.div()
    .key(workload_row_inner_key(row))
    .row()
    .align_items(Center)
    .flex_grow(1.0)
    .gap(8.0)
    .children([
      @element.text(list_label(row), size_pt=12.0, wrap=false).key(
        list_label_key(row),
      ),
    ]),
  ])
}

///|
fn elm_edit_event(
  now : UInt64,
  session : UInt32,
  seq : UInt64,
  key : UInt32,
  chars : String,
  edits : Array[@engine.KeyInterp],
) -> @engine.HostEvent {
  Key(1U, now, key, 0U, Down, false, false, session, seq, chars, edits)
}

///|
fn[T : @engine.TextLayoutPort, P : @engine.IconPort] elm_editor_fixture(
  workload : Workload,
  shaper : T,
  icons : P,
  caps : UInt32,
  submit : (FixedArray[Byte], FixedArray[Byte]) -> @engine.SubmitResult,
) -> BenchFixture {
  let (width, height) = workload.viewport()
  let rt = @element.Runtime::new(
    {
      update: elm_editor_update,
      view: state => elm_editor_view(workload, state),
      on_host: _ => None,
    },
    {
      field: @engine.TextEditState::new(text=workload.field_seed()),
      bucket: 0,
      logs: [],
      diagnostic: "",
    },
    width,
    height,
    scale,
    clear_color~,
  )
  rt.set_host_caps(caps)
  if workload is W3 {
    rt.open_append_stream(1U, batch => Append(batch))
    rt.open_replace_stream(2U)
  }
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  {
    scene: rt.scene(),
    step: (input, now) => {
      let session = rt.ime_session_id()
      let events = match input {
        FocusField => [elm_edit_event(now, 0U, 0UL, 48U, "", [])]
        Burst(frame) => {
          let ch = @workloads.w3_input(
            frame,
            (seq, chunk) => ignore(rt.post_stream_append(1U, 0UL, seq, chunk)),
            (seq, text) => {
              ignore(rt.post_stream_replace(2U, 0UL, seq, Replace(text)))
            },
          )
          [
            elm_edit_event(now, session, (frame + 1).to_uint64(), 0U, ch, [
              InsertText(-1, 0, ch),
            ]),
          ]
        }
        TypeChar(seq, ch) =>
          [elm_edit_event(now, session, seq, 0U, ch, [InsertText(-1, 0, ch)])]
        Compose =>
          [
            elm_edit_event(now, session, 1UL, 45U, "z", [
              SetMarkedText(
                -1,
                0,
                @workloads.W6MarkedSelection,
                0,
                @workloads.W6Marked,
                [],
              ),
            ]),
          ]
        Scroll(offset) => {
          rt.request_scroll(list_key, 0.0, offset)
          []
        }
        _ => []
      }
      rt.frame_with_host_ext(events, now, shaper, icons, host, clip, submit)
    },
    dispose: () => rt.dispose(shaper, icons),
    ime: () => {
      if workload is W6 {
        let field = rt.state().field
        let marked = field.has_marked() &&
          field.text[field.marked_start:field.marked_start + field.marked_len] ==
          @workloads.W6Marked
        Some({
          discard: host.discard_ime_count,
          preserved: marked,
          dispatches: None,
        })
      } else {
        None
      }
    },
  }
}
