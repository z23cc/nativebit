///|
priv struct ElmBenchState {
  workload : @common.Workload
  bucket : Int32
  cells : Array[String]
  field : @engine.TextEditState
  logs : Array[String]
  diagnostic : String
}

///|
priv enum ElmBenchMsg {
  Bucket(Int32)
  CellEdit(Int32, String)
  Edit(@engine.TextEditState)
  Append(@element.AppendBatch)
  Replace(String)
}

///|
fn elm_update(state : ElmBenchState, msg : ElmBenchMsg) -> ElmBenchState {
  match msg {
    Bucket(bucket) => { ..state, bucket, }
    CellEdit(index, value) => {
      state.cells[index] = value
      state
    }
    Edit(field) => { ..state, field, }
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
fn elm_list_view(bucket : Int32) -> @element.Element[ElmBenchMsg] {
  @element.div()
  .key(@common.root_key)
  .w_pt(@common.viewport_w)
  .h_pt(@common.viewport_h)
  .col()
  .overflow(Clip)
  .children([
    @element.virtual_list(
      @common.list_key,
      @common.list_rows,
      @common.list_row_h,
      @common.viewport_h.to_double(),
      bucket,
      b => Bucket(b),
      row => {
        @element.div()
        .col()
        .children([
          @element.div()
          .row()
          .align_items(Center)
          .flex_grow(1.0)
          .gap(@common.list_row_gap)
          .children([
            @element.text(@common.list_label(row), size_pt=12.0, wrap=false).key(
              @common.list_label_key(row),
            ),
          ]),
        ])
      },
    ),
  ])
}

///|
fn elm_grid_view(cells : Array[String]) -> @element.Element[ElmBenchMsg] {
  @element.div()
  .key(@common.root_key)
  .w_pt(@common.viewport_w)
  .h_pt(@common.viewport_h)
  .col()
  .overflow(Clip)
  .children(
    Array::makei(@common.grid_rows, row => {
      @element.div()
      .key(@common.grid_row_key(row))
      .row()
      .h_pt(@common.cell_height)
      .children(
        Array::makei(@common.grid_columns, column => {
          @element.text(
            cells[row * @common.grid_columns + column],
            size_pt=8.0,
            wrap=false,
          )
          .key(@common.cell_key(row, column))
          .w_pt(@common.cell_width)
          .h_pt(@common.cell_height)
        }),
      )
    }),
  )
}

///|
fn elm_log_label(
  index : Int32,
  label : String,
) -> @element.Element[ElmBenchMsg] {
  @element.text(label, size_pt=@workloads.LogSize, wrap=false)
  .key(@common.workload_log_label_key(index))
  .h_pt(@workloads.LogRowHeight)
}

///|
fn elm_ime_list_row(row : Int32) -> @element.Element[ElmBenchMsg] {
  @element.div()
  .col()
  .children([
    @element.div()
    .key(@common.workload_row_inner_key(row))
    .row()
    .align_items(Center)
    .flex_grow(1.0)
    .gap(8.0)
    .children([
      @element.text(@common.list_label(row), size_pt=12.0, wrap=false).key(
        @common.list_label_key(row),
      ),
    ]),
  ])
}

///|
fn elm_editor_view(state : ElmBenchState) -> @element.Element[ElmBenchMsg] {
  let workload = state.workload
  let (width, height) = workload.viewport()
  let field = @element.text_input(
      state.field,
      next => Edit(next),
      size_pt=@workloads.InputSize,
      color=@common.field_color,
      multiline=!(workload is W5),
    )
    .key(@common.field_key)
    .w_pt(width)
    .h_pt(workload.field_height())
  let children = match workload {
    W3 => {
      let labels = Array::makei(@workloads.W3AppendCount, index => {
        elm_log_label(index, state.logs.get(index).unwrap_or(""))
      })
      labels.push(elm_log_label(@workloads.W3AppendCount, state.diagnostic))
      [
        field,
        @element.div().key(@common.log_key).col().w_pt(width).children(labels),
      ]
    }
    W6 =>
      [
        field,
        @element.virtual_list(
          @common.list_key,
          @common.list_rows,
          @common.list_row_h,
          @workloads.W6ListHeight.to_double(),
          state.bucket,
          bucket => Bucket(bucket),
          elm_ime_list_row,
        ),
      ]
    _ => [field]
  }
  @element.div()
  .key(@common.root_key)
  .w_pt(width)
  .h_pt(height)
  .col()
  .overflow(Clip)
  .children(children)
}

///|
fn elm_view(state : ElmBenchState) -> @element.Element[ElmBenchMsg] {
  match state.workload {
    W2 => elm_list_view(state.bucket)
    W8 => elm_grid_view(state.cells)
    W3 | W5 | W6 => elm_editor_view(state)
  }
}

///|
let driver : @web.WebDriver[ElmBenchState, ElmBenchMsg] = @web.WebDriver::new()

///|
let current_workload : Ref[@common.Workload?] = Ref(None)

///|
let pending_input : Ref[@common.BenchInput?] = Ref(None)

///|
#export_name("nb_wb_protocol_version")
pub fn nb_wb_protocol_version(index : Int32) -> Int32 {
  driver.protocol_version(index)
}

///|
#export_name("nb_wb_sync_input")
pub fn nb_wb_sync_input(now_ms : Double) -> Int32 {
  driver.sync_input(now_ms)
}

///|
#export_name("nb_wb_step")
pub fn nb_wb_step(
  now_ms : Double,
  vw : Float,
  vh : Float,
  dpr : Float,
) -> Int32 {
  driver.step(now_ms, vw, vh, dpr)
}

///|
#export_name("nb_wb_needs_frame")
pub fn nb_wb_needs_frame() -> Int32 {
  driver.needs_frame()
}

///|
#export_name("nb_wb_debug_stat")
pub fn nb_wb_debug_stat(kind : Int32) -> Int32 {
  driver.stat(kind)
}

///|
#export_name("nb_wb_dispose")
pub fn nb_wb_dispose() -> Int32 {
  current_workload.val = None
  pending_input.val = None
  driver.dispose()
}

///|
#export_name("nb_wb_push_pointer")
pub fn nb_wb_push_pointer(
  x : Float,
  y : Float,
  phase : Int32,
  button : Int32,
  mods : Int32,
  seq : Int32,
) -> Unit {
  driver.push_pointer(x, y, phase, button, mods, seq)
}

///|
#export_name("nb_wb_push_scroll")
pub fn nb_wb_push_scroll(
  x : Float,
  y : Float,
  dx : Float,
  dy : Float,
  precise : Int32,
  phase : Int32,
  momentum : Int32,
  mods : Int32,
) -> Unit {
  driver.push_scroll(x, y, dx, dy, precise, phase, momentum, mods)
}

///|
#export_name("nb_wb_push_key")
pub fn nb_wb_push_key(
  vk : Int32,
  mods : Int32,
  phase : Int32,
  composing : Int32,
  unmod_text : String,
  insert_text : String,
) -> Unit {
  driver.push_key(vk, mods, phase, composing, unmod_text, insert_text)
}

///|
#export_name("nb_wb_push_ime_marked")
pub fn nb_wb_push_ime_marked(
  text : String,
  sel_start : Int32,
  sel_len : Int32,
  clause_start : Int32,
  clause_len : Int32,
  clause_style : Int32,
) -> Unit {
  driver.push_ime_marked(
    text, sel_start, sel_len, clause_start, clause_len, clause_style,
  )
}

///|
#export_name("nb_wb_push_ime_commit")
pub fn nb_wb_push_ime_commit(text : String) -> Unit {
  driver.push_ime_commit(text)
}

///|
#export_name("nb_wb_push_ime_unmark")
pub fn nb_wb_push_ime_unmark() -> Unit {
  driver.push_ime_unmark()
}

///|
#export_name("nb_wb_push_paste")
pub fn nb_wb_push_paste(text : String) -> Unit {
  driver.push_paste(text)
}

///|
#export_name("nb_wb_push_ax_action")
pub fn nb_wb_push_ax_action(
  action_kind : Int32,
  rev : Int32,
  id_lo : Int32,
  id_hi : Int32,
  value : String,
) -> Unit {
  driver.push_ax_action(action_kind, rev, id_lo, id_hi, value)
}

///|
#export_name("nb_wb_font_ready")
pub fn nb_wb_font_ready() -> Unit {
  driver.font_ready()
}

///|
#export_name("nb_wb_surface_dirty")
pub fn nb_wb_surface_dirty() -> Unit {
  driver.surface_dirty()
}

///|
#export_name("bench_init")
pub fn bench_init(
  workload_name : String,
  dpr : Float,
  primary_mod : Int32,
  caps : Int32,
) -> Int32 {
  guard @common.Workload::from_name(workload_name) is Some(workload) else {
    return -10
  }
  current_workload.val = Some(workload)
  let (width, height) = workload.viewport()
  let initial : ElmBenchState = {
    workload,
    bucket: 0,
    cells: if workload is W8 {
      Array::makei(@common.grid_rows * @common.grid_columns, i => i.to_string())
    } else {
      []
    },
    field: if workload.is_editor() {
      @engine.TextEditState::new(text=workload.field_seed())
    } else {
      @engine.TextEditState::new()
    },
    logs: [],
    diagnostic: "",
  }
  driver.init(dpr, primary_mod, caps, scale => {
    let rt = @element.Runtime::new(
      { update: elm_update, view: elm_view, on_host: _ => None, },
      initial,
      width,
      height,
      scale,
      clear_color=@common.clear_color,
    )
    if workload is W3 {
      rt.open_append_stream(1U, batch => Append(batch))
      rt.open_replace_stream(2U)
    }
    rt
  })
}

///|
#export_name("bench_meta_json")
pub fn bench_meta_json() -> String {
  match current_workload.val {
    Some(workload) => workload.meta_json()
    None => "null"
  }
}

///|
#export_name("bench_prepare_step")
pub fn bench_prepare_step(step_index : Int32) -> Int32 {
  guard current_workload.val is Some(workload) else { return -10 }
  pending_input.val = Some(workload.input(step_index))
  0
}

///|
fn type_char(ch : String) -> Unit {
  driver.push_key(0x100, 0, 0, 0, ch, "")
  driver.push_ime_commit(ch)
  driver.push_key(0x100, 0, 1, 0, ch, "")
}

///|
#export_name("bench_step")
pub fn bench_step(step_index : Int32, now_ms : Double) -> Int32 {
  guard current_workload.val is Some(workload) else { return -10 }
  guard driver.runtime() is Some(rt) else { return -11 }
  let input = match pending_input.val {
    Some(prepared) => {
      pending_input.val = None
      prepared
    }
    None => workload.input(step_index)
  }
  let before = driver.stat(0)
  let (width, height) = workload.viewport()
  match input {
    Scroll(y) => rt.request_scroll(@common.list_key, 0.0, y)
    ChangeCell(index, value) =>
      ignore(driver.post_message(CellEdit(index, value)))
    Prepare => ()
    FocusField => driver.push_key(48, 0, 0, 0, "", "")
    Burst(frame) => {
      let ch = @workloads.w3_input(
        frame,
        (seq, chunk) => ignore(rt.post_stream_append(1U, 0UL, seq, chunk)),
        (seq, text) => {
          ignore(rt.post_stream_replace(2U, 0UL, seq, Replace(text)))
        },
      )
      type_char(ch)
    }
    TypeChar(_, ch) => type_char(ch)
    Compose =>
      driver.push_ime_marked(
        @workloads.W6Marked,
        @workloads.W6MarkedSelection,
        0,
        -1,
        0,
        0,
      )
  }
  let rc = driver.step(now_ms, width, height, @common.scale)
  if rc < 0 {
    return rc
  }
  if driver.stat(0) > before {
    1
  } else {
    0
  }
}

///|
#export_name("bench_frame_parity_json")
pub fn bench_frame_parity_json(packed : String, len : Int32) -> String {
  guard current_workload.val is Some(workload) else { return "null" }
  guard driver.runtime() is Some(rt) else { return "null" }
  @common.frame_parity_json(rt.scene(), workload, packed, len) catch {
    _ => "{\"error\":\"packet_decode_error\"}"
  }
}

///|
#export_name("bench_ime_json")
pub fn bench_ime_json() -> String {
  guard current_workload.val is Some(W6) else { return "null" }
  guard driver.runtime() is Some(rt) else { return "null" }
  let field = rt.state().field
  let preserved = field.has_marked() &&
    field.text[field.marked_start:field.marked_start + field.marked_len] ==
    @workloads.W6Marked
  let obj : Map[String, @json.Json] = {
    "discard_ime": @json.Json::number(driver.stat(2).to_double()),
    "marked_preserved": @json.Json::boolean(preserved),
  }
  @json.Json::object(obj).stringify()
}
