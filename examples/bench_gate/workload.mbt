///|
priv enum Workload {
  W2
  W8
  W3
  W5
  W6
}

///|
priv enum BenchInput {
  Scroll(Double)
  ChangeCell(Int32, String)
  Prepare
  FocusField
  Burst(Int32)
  TypeChar(UInt64, String)
  Compose
}

///|
priv struct BenchFixture {
  scene : @engine.Scene
  step : (BenchInput, UInt64) -> @engine.SubmitResult? raise @engine.PacketError
  dispose : () -> Unit
  ime : () -> BenchIme?
}

///|
let viewport_w : Float = 1080.0

///|
let viewport_h : Float = 700.0

///|
let scale : Float = 2.0

///|
let clear_color : @nb.Color = @base.Theme::dark().bg_surface

///|
let list_key : UInt64 = @element.hash_key_str("bench/list")

///|
let root_key : UInt64 = @element.hash_key_str("bench/root")

///|
let list_rows : Int32 = 100_000

///|
let list_row_h : Double = 20.0

///|
/// The gap of a W2 row's inner box. Every W2 row is a row box, an inner box
/// and the label: the shape `runtime_abi` renders a TSX row template in, so
/// all three implementations mount the same nodes.
let list_row_gap : Float = 8.0

///|
fn list_row_inner_layout() -> @engine.LayoutStyle {
  {
    ..@engine.LayoutStyle::default(),
    direction: Row,
    align_items: Center,
    flex_grow: 1.0,
    gap: list_row_gap,
  }
}

///|
let grid_rows : Int32 = 20

///|
let grid_columns : Int32 = 50

///|
let cell_width : Float = 21.0

///|
let cell_height : Float = 34.0

///|
fn Workload::warmup(self : Workload) -> Int32 {
  match self {
    W2 => 20
    W8 => 60
    W3 => 2
    W5 => 2 + @workloads.W5Warmup
    W6 => 3
  }
}

///|
fn Workload::frames(self : Workload) -> Int32 {
  match self {
    W2 => 240
    W8 => 600
    W3 => @workloads.W3Frames
    W5 => @workloads.W5Frames
    W6 => @workloads.W6Frames
  }
}

///|
fn Workload::input(self : Workload, index : Int32) -> BenchInput {
  match self {
    W2 => {
      let warmup = self.warmup()
      Scroll(
        if index < warmup {
          index.to_double() * 180.0
        } else {
          4000.0 + (index - warmup).to_double() * 420.0
        },
      )
    }
    W8 =>
      ChangeCell(index % (grid_rows * grid_columns), (1000 + index).to_string())
    W3 | W5 | W6 =>
      match index {
        0 => Prepare
        1 => FocusField
        _ =>
          match self {
            W3 => Burst(index - self.warmup())
            W5 =>
              TypeChar(
                @workloads.w5_sequence(index - 2),
                @workloads.w5_input(index - 2),
              )
            W6 if index == 2 => Compose
            W6 => Scroll(@workloads.w6_scroll(index - self.warmup()))
            _ => abort("expected an editor workload")
          }
      }
  }
}

///|
fn list_label(row : Int32) -> String {
  "Row \{row}"
}

///|
fn grid_row_key(row : Int32) -> UInt64 {
  @element.virtual_list_row_key(root_key, row)
}

///|
fn cell_key(row : Int32, column : Int32) -> UInt64 {
  @element.virtual_list_row_key(grid_row_key(row), column)
}

///|
fn list_label_key(row : Int32) -> UInt64 {
  @element.virtual_list_row_key(@element.hash_key_str("bench/list-label"), row)
}
