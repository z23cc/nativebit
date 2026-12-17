///|
priv struct BenchIme {
  discard : Int32
  preserved : Bool
  dispatches : Int32?
}

///|
let field_key : UInt64 = @element.hash_key_str("bench/editor")

///|
let editor_text_key : UInt64 = @element.hash_key_str("bench/editor-text")

///|
let log_key : UInt64 = @element.hash_key_str("bench/log")

///|
let field_color : @nb.Color = @nb.Color::rgb(241, 245, 249)

///|
fn Workload::viewport(self : Workload) -> (Float, Float) {
  if self is W5 {
    (@workloads.W5Width, @workloads.W5Height)
  } else {
    (viewport_w, viewport_h)
  }
}

///|
fn Workload::interval(self : Workload) -> UInt64 {
  if self is (W2 | W8) {
    8_333_333UL
  } else {
    @workloads.FrameIntervalNs
  }
}

///|
fn Workload::field_height(self : Workload) -> Float {
  match self {
    W3 => @workloads.W3FieldHeight
    W5 => @workloads.W5FieldHeight
    W6 => @workloads.W6FieldHeight
    _ => abort("expected an editor workload")
  }
}

///|
fn Workload::field_seed(self : Workload) -> String {
  if self is W5 {
    @workloads.W5Seed
  } else {
    @workloads.EditorSeed
  }
}

///|
fn workload_row_inner_key(row : Int32) -> UInt64 {
  @element.virtual_list_row_key(
    @element.hash_key_str("bench/list-row-inner"),
    row,
  )
}

///|
fn workload_log_label_key(index : Int32) -> UInt64 {
  @element.virtual_list_row_key(log_key, index)
}

///|
fn bench_ime_dispatches(driver : @signal.SceneDriver) -> Int32 {
  let log = driver.dispatch_log()
  log.non_ime_dispatches() + log.l2()
}
