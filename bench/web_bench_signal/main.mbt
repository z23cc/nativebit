///|
priv struct BenchForms {
  mut text : String
}

///|
impl @runtime_abi.FormPort for BenchForms with fn pointer_kind(_, _, pointer) {
  if pointer == "/text" {
    Readable
  } else {
    Unknown
  }
}

///|
impl @runtime_abi.FormPort for BenchForms with fn open_form(_, _, _, _) {
  1
}

///|
impl @runtime_abi.FormPort for BenchForms with fn close_form(_, _) {
  0
}

///|
impl @runtime_abi.FormPort for BenchForms with fn read_field(self, _, _) {
  self.text
}

///|
impl @runtime_abi.FormPort for BenchForms with fn write_field(self, _, _, value) {
  self.text = value
}

///|
impl @runtime_abi.FormPort for BenchForms with fn write_secret(_, _, _, _) {
  ()
}

///|
impl @runtime_abi.FormPort for BenchForms with fn submit_form(_, _) {
  0
}

///|
impl @runtime_abi.FormPort for BenchForms with fn resolve_conflict(_, _, _) {
  0
}

///|
impl @runtime_abi.FormPort for BenchForms with fn resolve_frozen(_, _, _) {
  0
}

///|
impl @runtime_abi.FormPort for BenchForms with fn status(_, _) {
  @runtime_abi.FormStatus::idle()
}

///|
priv struct NoopBundle {}

///|
impl @runtime_abi.BundlePort for NoopBundle with fn load(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for NoopBundle with fn mount(_, _, _) {
  0
}

///|
impl @runtime_abi.BundlePort for NoopBundle with fn dispatch(_, _, _, _) {
  0
}

///|
impl @runtime_abi.BundlePort for NoopBundle with fn flush(_) {
  0
}

///|
impl @runtime_abi.BundlePort for NoopBundle with fn drain(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for NoopBundle with fn dispose(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for NoopBundle with fn close(_) {
  0
}

///|
let tsx_contract_version : String = "bench@0.1.0"

///|
let tsx_log_label_style : Int32 = 12

///|
fn tsx_field_box_style(
  workload : @common.Workload,
  id : Int32,
) -> (Int32, @runtime_abi.StyleSpec) {
  let multiline = !(workload is W5)
  let width = if workload is W5 {
    @workloads.W5Width
  } else {
    @workloads.FieldWidth
  }
  (
    id,
    {
      layout: {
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
      },
      paint: None,
      text: @engine.TextStyle::default(),
    },
  )
}

///|
fn tsx_field_text_style(
  multiline : Bool,
  id : Int32,
) -> (Int32, @runtime_abi.StyleSpec) {
  (
    id,
    {
      layout: { ..@engine.LayoutStyle::default(), flex_shrink: 0.0, },
      paint: None,
      text: {
        ..@engine.TextStyle::default(),
        font_size_pt: @workloads.InputSize,
        color: @common.field_color,
        wrap: multiline,
      },
    },
  )
}

///|
fn tsx_styles() -> Array[(Int32, @runtime_abi.StyleSpec)] {
  let text = @engine.TextStyle::default()
  let styles : Array[(Int32, @runtime_abi.StyleSpec)] = [
    (
      2,
      {
        layout: {
          ..@engine.LayoutStyle::default().with_h(Pt(@common.cell_height)),
          direction: Row,
        },
        paint: None,
        text,
      },
    ),
    (
      3,
      {
        layout: @engine.LayoutStyle::default()
        .with_w(Pt(@common.cell_width))
        .with_h(Pt(@common.cell_height)),
        paint: None,
        text: { ..text, font_size_pt: 8.0, wrap: false, },
      },
    ),
    (
      4,
      {
        layout: @engine.LayoutStyle::default(),
        paint: None,
        text: { ..text, font_size_pt: 12.0, wrap: false, },
      },
    ),
    tsx_field_box_style(W3, 6),
    tsx_field_box_style(W5, 7),
    tsx_field_box_style(W6, 8),
    tsx_field_text_style(true, 9),
    tsx_field_text_style(false, 10),
    (
      11,
      {
        layout: {
          ..@engine.LayoutStyle::default().with_w(Pt(@workloads.FieldWidth)),
          direction: Column,
        },
        paint: None,
        text,
      },
    ),
  ]
  for index in 0..<=@workloads.W3AppendCount {
    styles.push(
      (
        tsx_log_label_style + index,
        {
          layout: @engine.LayoutStyle::default().with_h(
            Pt(@workloads.LogRowHeight),
          ),
          paint: None,
          text: { ..text, font_size_pt: @workloads.LogSize, wrap: false, },
        },
      ),
    )
  }
  styles
}

///|
fn tsx_key(text : String) -> UInt64 {
  let mut lo = 0x811C9DC5U
  let mut hi = 5381U
  for i in 0..<text.length() {
    let c = text.code_unit_at(i).to_int().reinterpret_as_uint()
    lo = (lo ^ c) * 16777619U
    hi = (hi * 33U) ^ c
  }
  if hi == 0U {
    hi = 1U
  }
  (hi.to_uint64() << 32) | lo.to_uint64()
}

///|
fn mount_signal_list(
  driver : @signal.SceneDriver,
  root : @signal.NodeHandle,
) -> (@common.BenchInput) -> Unit {
  let list = @signal.mount_virtual_list(
    root.scope(),
    root,
    @common.list_key,
    row_h=@common.list_row_h,
    viewport_h=@common.viewport_h.to_double(),
    () => @common.list_rows,
    (scope, row, index) => {
      let inner = @signal.NodeHandle::box(
        scope,
        row.scene(),
        @signal.virtual_list_row_key(row.key(), 0),
        layout=@common.list_row_inner_layout(),
      )
      ignore(row.append(inner))
      let text = @signal.NodeHandle::text(
        scope,
        row.scene(),
        @common.list_label_key(index),
        @common.list_label(index),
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
fn mount_signal_grid(root : @signal.NodeHandle) -> (@common.BenchInput) -> Unit {
  let scene = root.scene()
  let scope = root.scope()
  let cells = Array(capacity=@common.grid_rows * @common.grid_columns)
  for row in 0..<@common.grid_rows {
    let row_node = @signal.NodeHandle::box(
      scope,
      scene,
      @common.grid_row_key(row),
      layout={
        ..@engine.LayoutStyle::default().with_h(Pt(@common.cell_height)),
        direction: Row,
      },
    )
    ignore(root.append(row_node))
    for column in 0..<@common.grid_columns {
      let value = (row * @common.grid_columns + column).to_string()
      let cell = scope.signal(value)
      cells.push(cell)
      let text = @signal.NodeHandle::text(
        scope,
        scene,
        @common.cell_key(row, column),
        value,
        layout=@engine.LayoutStyle::default()
          .with_w(Pt(@common.cell_width))
          .with_h(Pt(@common.cell_height)),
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

///|
fn mount_signal_log(root : @signal.NodeHandle) -> (Int32) -> String {
  let scope = root.scope()
  let scene = root.scene()
  let layout = @engine.LayoutStyle::default().with_w(Pt(@workloads.FieldWidth))
  let list = @signal.NodeHandle::box(scope, scene, @common.log_key, layout~)
  ignore(root.append(list))
  let labels = Array::makei(@workloads.W3AppendCount + 1, index => {
    let value = scope.signal("")
    let label = @signal.NodeHandle::text(
      scope,
      scene,
      @common.workload_log_label_key(index),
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
    @common.list_key,
    row_h=@common.list_row_h,
    viewport_h=@workloads.W6ListHeight.to_double(),
    () => @common.list_rows,
    (scope, row, index) => {
      let scene = row.scene()
      let inner = @signal.NodeHandle::box(
        scope,
        scene,
        @common.workload_row_inner_key(index),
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
        @common.list_label_key(index),
        @common.list_label(index),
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

///|
fn mount_signal_editor(
  driver : @signal.SceneDriver,
  root : @signal.NodeHandle,
  workload : @common.Workload,
) -> (@common.BenchInput) -> Unit {
  let (width, _) = workload.viewport()
  let scene = driver.scene()
  let scope = root.scope()
  let multiline = !(workload is W5)
  let field_box = @signal.NodeHandle::box(scope, scene, @common.field_key, layout={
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
  ignore(
    driver
    .mount_text_field(
      scope,
      field_box,
      @common.editor_text_key,
      buffer,
      style={
        ..@engine.TextStyle::default(),
        font_size_pt: @workloads.InputSize,
        color: @common.field_color,
        wrap: multiline,
      },
      layout={ ..@engine.LayoutStyle::default(), flex_shrink: 0.0, },
    )
    .unwrap(),
  )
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
  input => {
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
  }
}

///|
priv struct ActiveSession {
  driver : @web_signal.SignalWebDriver
  workload : @common.Workload
  mut write : (@common.BenchInput) -> Unit
  mut pending_input : @common.BenchInput?
}

///|
fn make_ax_encoder() -> (@signal.SceneDriver) -> @host.AxEncodedPacket? {
  let ax_rev : Ref[UInt32] = Ref(0U)
  scene_driver => {
    let next = ax_rev.val + 1U
    let packet = scene_driver.encode_ax_publish_packet_v7(next)
    if packet is Some(_) {
      ax_rev.val = next
      // The web session keeps every packet it is handed.
      scene_driver.ax_published()
    }
    packet
  }
}

///|
let active : Ref[ActiveSession?] = Ref(None)

///|
fn current_driver() -> @web_signal.SignalWebDriver {
  active.val.unwrap().driver
}

///|
#export_name("nb_tsx_mount")
pub fn nb_tsx_mount(templates : String, primary_mod : Int32) -> Int32 {
  let driver = current_driver()
  driver.set_primary_mod(primary_mod.reinterpret_as_uint())
  driver.mount_bundle(templates)
}

///|
#export_name("nb_tsx_sync_input")
pub fn nb_tsx_sync_input() -> Int32 {
  current_driver().sync_input()
}

///|
#export_name("nb_tsx_step")
pub fn nb_tsx_step(w : Float, h : Float, dpr : Float) -> Int32 {
  current_driver().step(w, h, dpr)
}

///|
#export_name("nb_tsx_stat")
pub fn nb_tsx_stat(kind : Int32) -> Int32 {
  current_driver().stat(kind)
}

///|
#export_name("nb_tsx_dispose")
pub fn nb_tsx_dispose() -> Int32 {
  match active.val {
    Some(session) => {
      let rc = session.driver.dispose()
      active.val = None
      rc
    }
    None => 0
  }
}

///|
#export_name("nb_tsx_request_work")
pub fn nb_tsx_request_work() -> Unit {
  current_driver().request_bundle_work()
}

///|
#export_name("nb_tsx_push_pointer")
pub fn nb_tsx_push_pointer(
  x : Float,
  y : Float,
  phase : Int32,
  button : Int32,
  _mods : Int32,
  _seq : Int32,
) -> Unit {
  current_driver().push_pointer(x, y, phase, button)
}

///|
#export_name("nb_tsx_push_scroll")
pub fn nb_tsx_push_scroll(
  x : Float,
  y : Float,
  dx : Float,
  dy : Float,
  precise : Int32,
  phase : Int32,
  momentum : Int32,
  now : Double,
) -> Unit {
  current_driver().push_scroll(x, y, dx, dy, precise, phase, momentum, now)
}

///|
#export_name("nb_tsx_push_key")
pub fn nb_tsx_push_key(
  vk : Int32,
  mods : Int32,
  phase : Int32,
  composing : Int32,
  unmod_text : String,
  insert_text : String,
  id_lo : Int32,
  id_hi : Int32,
) -> Int32 {
  current_driver().push_key(
    vk, mods, phase, composing, unmod_text, insert_text, id_lo, id_hi,
  )
}

///|
#export_name("nb_tsx_push_ime_marked")
pub fn nb_tsx_push_ime_marked(
  text : String,
  sel_start : Int32,
  sel_len : Int32,
  clause_start : Int32,
  clause_len : Int32,
  clause_style : Int32,
) -> Unit {
  current_driver().push_ime_marked(
    text, sel_start, sel_len, clause_start, clause_len, clause_style,
  )
}

///|
#export_name("nb_tsx_push_ime_commit")
pub fn nb_tsx_push_ime_commit(text : String) -> Unit {
  current_driver().push_ime_commit(text)
}

///|
#export_name("nb_tsx_push_ime_unmark")
pub fn nb_tsx_push_ime_unmark() -> Unit {
  current_driver().push_ime_unmark()
}

///|
#export_name("nb_tsx_push_paste")
pub fn nb_tsx_push_paste(text : String) -> Unit {
  current_driver().push_paste(text)
}

///|
#export_name("nb_tsx_push_ax_action")
pub fn nb_tsx_push_ax_action(
  kind : Int32,
  lo : Int32,
  hi : Int32,
  value : String,
) -> Unit {
  current_driver().push_ax_action(kind, lo, hi, value)
}

///|
#export_name("nb_tsx_font_ready")
pub fn nb_tsx_font_ready() -> Unit {
  current_driver().font_ready()
}

///|
#export_name("nb_rt_bind_field")
pub fn nb_rt_bind_field(
  scope : Int32,
  parent : Int32,
  form : Int32,
  pointer : String,
  widget : Int32,
) -> Int32 {
  current_driver().nb_rt_bind_field(scope, parent, form, pointer, widget)
}

///|
#export_name("nb_rt_bind_secret_field")
pub fn nb_rt_bind_secret_field(
  scope : Int32,
  parent : Int32,
  form : Int32,
  pointer : String,
) -> Int32 {
  current_driver().nb_rt_bind_secret_field(scope, parent, form, pointer)
}

///|
#export_name("nb_rt_close_form")
pub fn nb_rt_close_form(form : Int32) -> Int32 {
  current_driver().nb_rt_close_form(form)
}

///|
#export_name("nb_rt_create_box")
pub fn nb_rt_create_box(
  scope : Int32,
  parent : Int32,
  key_lo : Int32,
  key_hi : Int32,
  style_id : Int32,
) -> Int32 {
  current_driver().nb_rt_create_box(scope, parent, key_lo, key_hi, style_id)
}

///|
#export_name("nb_rt_create_text")
pub fn nb_rt_create_text(
  scope : Int32,
  parent : Int32,
  key_lo : Int32,
  key_hi : Int32,
  text : String,
  style_id : Int32,
) -> Int32 {
  current_driver().nb_rt_create_text(
    scope, parent, key_lo, key_hi, text, style_id,
  )
}

///|
#export_name("nb_rt_form_status_json")
pub fn nb_rt_form_status_json(form : Int32) -> String {
  current_driver().nb_rt_form_status_json(form)
}

///|
#export_name("nb_rt_mount_vlist")
pub fn nb_rt_mount_vlist(
  scope : Int32,
  parent : Int32,
  key_lo : Int32,
  key_hi : Int32,
  template_id : String,
  viewport_h : Double,
) -> Int32 {
  current_driver().nb_rt_mount_vlist(
    scope, parent, key_lo, key_hi, template_id, viewport_h,
  )
}

///|
#export_name("nb_rt_open_form")
pub fn nb_rt_open_form(
  op_name : String,
  base_revision : String,
  seed_json : String,
) -> Int32 {
  current_driver().nb_rt_open_form(op_name, base_revision, seed_json)
}

///|
#export_name("nb_rt_bind_focus_scope")
pub fn nb_rt_bind_focus_scope(
  scope : Int32,
  node : Int32,
  flags : Int32,
) -> Int32 {
  current_driver().nb_rt_bind_focus_scope(scope, node, flags)
}

///|
#export_name("nb_rt_bind_keymap")
pub fn nb_rt_bind_keymap(scope : Int32, node : Int32, table : Int32) -> Int32 {
  current_driver().nb_rt_bind_keymap(scope, node, table)
}

///|
#export_name("nb_rt_register_action")
pub fn nb_rt_register_action(
  scope : Int32,
  node : Int32,
  name : String,
) -> Int32 {
  current_driver().nb_rt_register_action(scope, node, name)
}

///|
#export_name("nb_rt_resolve_conflict")
pub fn nb_rt_resolve_conflict(form : Int32, action : Int32) -> Int32 {
  current_driver().nb_rt_resolve_conflict(form, action)
}

///|
#export_name("nb_rt_resolve_frozen")
pub fn nb_rt_resolve_frozen(intent : Int32, action : Int32) -> Int32 {
  current_driver().nb_rt_resolve_frozen(intent, action)
}

///|
#export_name("nb_rt_scope_child")
pub fn nb_rt_scope_child(parent_scope : Int32) -> Int32 {
  current_driver().nb_rt_scope_child(parent_scope)
}

///|
#export_name("nb_rt_scope_dispose")
pub fn nb_rt_scope_dispose(scope : Int32) -> Int32 {
  current_driver().nb_rt_scope_dispose(scope)
}

///|
#export_name("nb_rt_set_style")
pub fn nb_rt_set_style(node : Int32, style_id : Int32) -> Int32 {
  current_driver().nb_rt_set_style(node, style_id)
}

///|
#export_name("nb_rt_set_text")
pub fn nb_rt_set_text(node : Int32, text : String) -> Int32 {
  current_driver().nb_rt_set_text(node, text)
}

///|
#export_name("nb_rt_set_visible")
pub fn nb_rt_set_visible(node : Int32, visible : Int32) -> Int32 {
  current_driver().nb_rt_set_visible(node, visible)
}

///|
#export_name("nb_rt_submit_form")
pub fn nb_rt_submit_form(form : Int32) -> Int32 {
  current_driver().nb_rt_submit_form(form)
}

///|
#export_name("nb_rt_vlist_set_rows_json")
pub fn nb_rt_vlist_set_rows_json(list : Int32, rows_json : String) -> Int32 {
  current_driver().nb_rt_vlist_set_rows_json(list, rows_json)
}

///|
#export_name("nb_rt_vlist_set_selected")
pub fn nb_rt_vlist_set_selected(list : Int32, row_key : String) -> Int32 {
  current_driver().nb_rt_vlist_set_selected(list, row_key)
}

///|
#export_name("nb_rt_vlist_set_synthetic_count")
pub fn nb_rt_vlist_set_synthetic_count(list : Int32, count : Int32) -> Int32 {
  current_driver().nb_rt_vlist_set_synthetic_count(list, count)
}

///|
#export_name("bench_init_signal")
pub fn bench_init_signal(workload_name : String) -> Int32 {
  guard @common.Workload::from_name(workload_name) is Some(workload) else {
    return -10
  }
  let (width, height) = workload.viewport()
  let scene_driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=width,
    viewport_h=height,
  )
  let host = @runtime_abi.RuntimeHost::new(
    scene_driver,
    @runtime_abi.HostConfig::new(
      contract_version=tsx_contract_version,
      platform="web",
      root_key=@common.root_key,
    ),
  )
  let web_driver = @web_signal.SignalWebDriver::new(
    host,
    ax_encoder=make_ax_encoder(),
    clear_color=@common.clear_color,
  )
  let rc_load = host.load(
    NoopBundle::{ },
    "{\"version\":1,\"contract_version\":\"bench@0.1.0\",\"templates\":[],\"keymaps\":[]}",
  )
  if rc_load != @runtime_abi.OK {
    return rc_load
  }
  let rc_mount = host.mount()
  if rc_mount != @runtime_abi.OK {
    return rc_mount
  }
  guard scene_driver.root() is Some(root) else { return -12 }
  let write = match workload {
    W2 => mount_signal_list(scene_driver, root)
    W8 => mount_signal_grid(root)
    W3 | W5 | W6 => mount_signal_editor(scene_driver, root, workload)
  }
  active.val = Some({
    driver: web_driver,
    workload,
    write,
    pending_input: None,
  })
  0
}

///|
#export_name("bench_prepare_tsx")
pub fn bench_prepare_tsx(workload_name : String) -> Int32 {
  guard @common.Workload::from_name(workload_name) is Some(workload) else {
    return -10
  }
  let (width, height) = workload.viewport()
  let scene_driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=width,
    viewport_h=height,
  )
  let forms = BenchForms::{
    text: if workload.is_editor() {
      workload.field_seed()
    } else {
      ""
    },
  }
  let host = @runtime_abi.RuntimeHost::new(
    scene_driver,
    @runtime_abi.HostConfig::new(
      contract_version=tsx_contract_version,
      platform="web",
    ),
    forms~,
  )
  for style in tsx_styles() {
    ignore(host.register_style(style.0, style.1))
  }
  let web_driver = @web_signal.SignalWebDriver::new(
    host,
    ax_encoder=make_ax_encoder(),
    clear_color=@common.clear_color,
  )
  active.val = Some({
    driver: web_driver,
    workload,
    write: _ => (),
    pending_input: None,
  })
  0
}

///|
#export_name("bench_finish_tsx_setup")
pub fn bench_finish_tsx_setup() -> Int32 {
  guard active.val is Some(session) else { return -10 }
  let workload = session.workload
  let (width, height) = workload.viewport()
  let before = session.driver.stat(0)
  let rc = session.driver.step(width, height, @common.scale)
  if rc < 0 || session.driver.stat(0) <= before {
    return -13
  }
  let host = session.driver.host()
  let scene_driver = host.driver()
  let scene = scene_driver.scene()
  match workload {
    W2 => {
      guard host.vlist_handle_by_template("bench_rows") is Some(list) &&
        host.nb_rt_vlist_set_synthetic_count(list, @common.list_rows) ==
        @runtime_abi.OK else {
        return -14
      }
      let list_id = scene.find_by_key(tsx_key("bench/list"))
      guard list_id.is_present() else { return -15 }
      session.write = input => {
        if input is Scroll(y) {
          ignore(scene.apply_scroll_request(list_id, 0.0, y))
        }
      }
    }
    W8 =>
      session.write = input => {
        if input is ChangeCell(_) {
          ignore(scene_driver.push_key(@signal.KeyInput::key(@engine.vk_f1)))
        }
      }
    W3 | W5 | W6 => {
      let wrapper = scene.find_by_key(tsx_key("bench/editor"))
      guard wrapper.is_present() && scene.children_ids(wrapper) is [_, ..] else {
        return -16
      }
      let labels = if workload is W3 {
        Array::makei(@workloads.W3AppendCount + 1, index => {
          host.text_handle_by_style(tsx_log_label_style + index).unwrap_or(0)
        })
      } else {
        []
      }
      if labels.contains(0) {
        return -17
      }
      let list_id = if workload is W6 {
        guard host.vlist_handle_by_template("bench_rows") is Some(list) &&
          host.nb_rt_vlist_set_synthetic_count(list, @common.list_rows) ==
          @runtime_abi.OK else {
          return -18
        }
        let id = scene.find_by_key(tsx_key("bench/list"))
        guard id.is_present() else { return -19 }
        Some(id)
      } else {
        None
      }
      session.write = input => {
        match input {
          FocusField =>
            ignore(scene_driver.push_key(@signal.KeyInput::key(@engine.vk_tab)))
          Burst(frame) => {
            let ch = @workloads.w3_input(
              frame,
              (seq, chunk) => {
                let index = (seq - 1UL).to_int() % @workloads.W3AppendCount
                ignore(
                  host.nb_rt_set_text(
                    labels[index],
                    chunk.strip_suffix("\n").unwrap().to_owned(),
                  ),
                )
              },
              (_, diagnostic) => {
                ignore(
                  host.nb_rt_set_text(
                    labels[@workloads.W3AppendCount],
                    diagnostic,
                  ),
                )
              },
            )
            ignore(scene_driver.push_key(@signal.KeyInput::text(ch)))
          }
          TypeChar(_, ch) =>
            ignore(scene_driver.push_key(@signal.KeyInput::text(ch)))
          Compose => {
            ignore(
              scene_driver.push_ime_marked(
                @workloads.W6Marked,
                session=scene_driver.ime_session(),
                sel_start=@workloads.W6MarkedSelection,
              ),
            )
            scene_driver.dispatch_log().reset()
          }
          Scroll(offset) =>
            if list_id is Some(id) {
              ignore(scene.apply_scroll_request(id, 0.0, offset))
            }
          _ => ()
        }
      }
    }
  }
  0
}

///|
#export_name("bench_meta_json")
pub fn bench_meta_json() -> String {
  match active.val {
    Some(session) => session.workload.meta_json()
    None => "null"
  }
}

///|
#export_name("bench_prepare_step")
pub fn bench_prepare_step(step_index : Int32) -> Int32 {
  guard active.val is Some(session) else { return -10 }
  session.pending_input = Some(session.workload.input(step_index))
  0
}

///|
#export_name("bench_step")
pub fn bench_step(step_index : Int32) -> Int32 {
  guard active.val is Some(session) else { return -10 }
  let workload = session.workload
  let input = match session.pending_input {
    Some(prepared) => {
      session.pending_input = None
      prepared
    }
    None => workload.input(step_index)
  }
  let (width, height) = workload.viewport()
  let before = session.driver.stat(0)
  (session.write)(input)
  let rc = session.driver.step(width, height, @common.scale)
  if rc < 0 {
    return rc
  }
  if session.driver.stat(0) > before {
    1
  } else {
    0
  }
}

///|
#export_name("bench_frame_parity_json")
pub fn bench_frame_parity_json(packed : String, len : Int32) -> String {
  guard active.val is Some(session) else { return "null" }
  @common.frame_parity_json(
    session.driver.host().driver().scene(),
    session.workload,
    packed,
    len,
  ) catch {
    _ => "{\"error\":\"packet_decode_error\"}"
  }
}

///|
#export_name("bench_ime_json")
pub fn bench_ime_json() -> String {
  guard active.val is Some(session) && session.workload is W6 else {
    return "null"
  }
  let host = session.driver.host()
  // Collect any trailing DiscardIme emitted on the final frame, matching native tsx.mbt.
  ignore(host.dispatch_pending())
  let mut trailing_discard = 0
  for action in host.take_platform_actions() {
    if action is DiscardIme(_) {
      trailing_discard += 1
    }
  }
  let scene_driver = host.driver()
  let preserved = match scene_driver.ime_model() {
    Some(m) =>
      m.marked_len > 0 &&
      m.text[m.marked_start:m.marked_start + m.marked_len] ==
      @workloads.W6Marked
    None => false
  }
  let log = scene_driver.dispatch_log()
  let dispatches = log.non_ime_dispatches() + log.l2()
  let obj : Map[String, @json.Json] = {
    "discard_ime": @json.Json::number(
      (session.driver.stat(2) + trailing_discard).to_double(),
    ),
    "marked_preserved": @json.Json::boolean(preserved),
    "ime_l1a_l4_dispatches": @json.Json::number(dispatches.to_double()),
  }
  @json.Json::object(obj).stringify()
}
