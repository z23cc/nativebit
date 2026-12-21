///|
pub(all) enum Workload {
  W2
  W8
  W3
  W5
  W6
}

///|
pub(all) enum BenchInput {
  Scroll(Double)
  ChangeCell(Int32, String)
  Prepare
  FocusField
  Burst(Int32)
  TypeChar(UInt64, String)
  Compose
}

///|
pub let viewport_w : Float = 1080.0

///|
pub let viewport_h : Float = 700.0

///|
pub let scale : Float = 2.0

///|
pub let clear_color : @nb.Color = @nb.Color::rgb(15, 23, 42)

///|
/// FNV-1a 64-bit over UTF-16 code units; never 0, which marks an unkeyed node.
fn hash_key_str(s : String) -> UInt64 {
  let mut h : UInt64 = 0xcbf29ce484222325UL
  let prime : UInt64 = 0x100000001b3UL
  for i = 0; i < s.length(); i = i + 1 {
    let cu = s.code_unit_at(i).to_int().to_uint64()
    h = (h ^ (cu & 0xFFUL)) * prime
    h = (h ^ ((cu >> 8) & 0xFFUL)) * prime
  }
  if h == 0UL {
    1UL
  } else {
    h
  }
}

///|
pub let list_key : UInt64 = hash_key_str("bench/list")

///|
pub let root_key : UInt64 = hash_key_str("bench/root")

///|
pub let field_key : UInt64 = hash_key_str("bench/editor")

///|
pub let editor_text_key : UInt64 = hash_key_str("bench/editor-text")

///|
pub let log_key : UInt64 = hash_key_str("bench/log")

///|
pub let field_color : @nb.Color = @nb.Color::rgb(241, 245, 249)

///|
pub let list_rows : Int32 = 100_000

///|
pub let list_row_h : Double = 20.0

///|
/// The gap of a W2 row's inner box. Every W2 row is a row box, an inner box
/// and the label: the shape `runtime_abi` renders a TSX row template in, so
/// Signal and TSX mount the same nodes.
pub let list_row_gap : Float = 8.0

///|
pub let grid_rows : Int32 = 20

///|
pub let grid_columns : Int32 = 50

///|
pub let cell_width : Float = 21.0

///|
pub let cell_height : Float = 34.0

///|
pub fn Workload::from_name(name : String) -> Workload? {
  match name {
    "W2" => Some(W2)
    "W8" => Some(W8)
    "W3" => Some(W3)
    "W5" => Some(W5)
    "W6" => Some(W6)
    _ => None
  }
}

///|
pub fn Workload::name(self : Workload) -> String {
  match self {
    W2 => "W2"
    W8 => "W8"
    W3 => "W3"
    W5 => "W5"
    W6 => "W6"
  }
}

///|
pub fn Workload::is_editor(self : Workload) -> Bool {
  self is (W3 | W5 | W6)
}

///|
pub fn Workload::warmup(self : Workload) -> Int32 {
  match self {
    W2 => 20
    W8 => 60
    W3 => 2
    W5 => 2 + @workloads.W5Warmup
    W6 => 3
  }
}

///|
pub fn Workload::frames(self : Workload) -> Int32 {
  match self {
    W2 => 240
    W8 => 600
    W3 => @workloads.W3Frames
    W5 => @workloads.W5Frames
    W6 => @workloads.W6Frames
  }
}

///|
pub fn Workload::viewport(self : Workload) -> (Float, Float) {
  if self is W5 {
    (@workloads.W5Width, @workloads.W5Height)
  } else {
    (viewport_w, viewport_h)
  }
}

///|
pub fn Workload::interval(self : Workload) -> UInt64 {
  if self is (W2 | W8) {
    8_333_333UL
  } else {
    @workloads.FrameIntervalNs
  }
}

///|
pub fn Workload::field_height(self : Workload) -> Float {
  match self {
    W3 => @workloads.W3FieldHeight
    W5 => @workloads.W5FieldHeight
    W6 => @workloads.W6FieldHeight
    _ => abort("expected an editor workload")
  }
}

///|
pub fn Workload::field_seed(self : Workload) -> String {
  if self is W5 {
    @workloads.W5Seed
  } else {
    @workloads.EditorSeed
  }
}

///|
pub fn Workload::expected_visible(self : Workload) -> Int32 {
  match self {
    W2 => (viewport_h.to_double() / list_row_h).to_int()
    W8 => grid_rows * grid_columns
    W3 => @workloads.W3AppendCount + 2
    W5 => 1
    W6 => (@workloads.W6ListHeight.to_double() / list_row_h).to_int() + 1
  }
}

///|
pub fn Workload::input(self : Workload, index : Int32) -> BenchInput {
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
pub fn Workload::meta_json(self : Workload) -> String {
  let (width, height) = self.viewport()
  let obj : Map[String, @json.Json] = {
    "workload": @json.Json::string(self.name()),
    "warmup": @json.Json::number(self.warmup().to_double()),
    "frames": @json.Json::number(self.frames().to_double()),
    "width": @json.Json::number(width.to_double()),
    "height": @json.Json::number(height.to_double()),
    "scale": @json.Json::number(scale.to_double()),
    "interval_ms": @json.Json::number(self.interval().to_double() / 1_000_000.0),
    "expected_visible": @json.Json::number(self.expected_visible().to_double()),
    "is_editor": @json.Json::boolean(self.is_editor()),
  }
  @json.Json::object(obj).stringify()
}

///|
pub fn list_row_inner_layout() -> @engine.LayoutStyle {
  {
    ..@engine.LayoutStyle::default(),
    direction: Row,
    align_items: Center,
    flex_grow: 1.0,
    gap: list_row_gap,
  }
}

///|
pub fn list_label(row : Int32) -> String {
  "Row \{row}"
}

///|
pub fn grid_row_key(row : Int32) -> UInt64 {
  @signal.virtual_list_row_key(root_key, row)
}

///|
pub fn cell_key(row : Int32, column : Int32) -> UInt64 {
  @signal.virtual_list_row_key(grid_row_key(row), column)
}

///|
pub fn list_label_key(row : Int32) -> UInt64 {
  @signal.virtual_list_row_key(hash_key_str("bench/list-label"), row)
}

///|
pub fn workload_row_inner_key(row : Int32) -> UInt64 {
  @signal.virtual_list_row_key(hash_key_str("bench/list-row-inner"), row)
}

///|
pub fn workload_log_label_key(index : Int32) -> UInt64 {
  @signal.virtual_list_row_key(log_key, index)
}

///|
pub(all) struct FrameSummary {
  nodes : Int32
  text_digest : String
  visible_texts : Int32
}

///|
pub fn summarize_frame(
  scene : @engine.Scene,
  width~ : Float = viewport_w,
  height~ : Float = viewport_h,
) -> FrameSummary {
  let text = StringBuilder()
  let visible_texts = append_visible_text(
    scene,
    scene.root_id(),
    @nb.Rect::new(0.0, 0.0, width, height),
    text,
  )
  {
    nodes: scene.live_node_count(),
    visible_texts,
    text_digest: hash_key_str(text.to_string()).to_string(radix=16),
  }
}

///|
fn append_visible_text(
  scene : @engine.Scene,
  id : @engine.StableId,
  clip : @nb.Rect,
  text : StringBuilder,
) -> Int32 {
  guard scene.abs_rect(id) is Some(rect) else { return 0 }
  let intersection = rect.intersect(clip)
  let mut count = 0
  if intersection is Some(visible_rect) &&
    scene.text_of(id) is Some((value, style)) {
    let paint = scene
      .resolved_paint(id)
      .unwrap_or(@engine.PaintProps::default())
    let color = if paint.has_text_color {
      paint.text_color
    } else {
      style.color
    }
    text.write_string(
      "\{style.font_size_pt},\{style.color.to_uint()},\{style.wrap},\{color.to_uint()},\{paint.opacity},\{scene.is_code_text(id)};",
    )
    append_pixel_bounds(text, rect)
    append_pixel_bounds(text, visible_rect)
    // Length framing distinguishes ["ab", "c"] from ["a", "bc"].
    text.write_string("\{value.length()}:\{value}")
    count = 1
  }
  let child_clip = if scene.overflow_of(id) is Some(Clip) {
    guard intersection is Some(bounds) else { return count }
    bounds
  } else {
    clip
  }
  for child in scene.children_ids(id) {
    count += append_visible_text(scene, child, child_clip, text)
  }
  count
}

///|
fn append_pixel_bounds(text : StringBuilder, rect : @nb.Rect) -> Unit {
  let left = @engine.snap_edge_px_i64(rect.x, scale)
  let top = @engine.snap_edge_px_i64(rect.y, scale)
  let right = @engine.snap_edge_px_i64(rect.x + rect.w, scale)
  let bottom = @engine.snap_edge_px_i64(rect.y + rect.h, scale)
  text.write_string("\{left},\{top},\{right},\{bottom};")
}

///|
pub fn unpack_u16_bytes(packed : String, len : Int32) -> FixedArray[Byte] {
  FixedArray::makei(len, i => {
    let unit = packed.code_unit_at(i / 2).to_int()
    (if i % 2 == 0 { unit & 0xff } else { (unit >> 8) & 0xff }).to_byte()
  })
}

///|
pub fn packet_digest(packet : FixedArray[Byte]) -> String {
  let mut hash = 0xcbf29ce484222325UL
  for byte in packet {
    hash = (hash ^ byte.to_uint64()) * 0x100000001b3UL
  }
  hash.to_string(radix=16)
}

///|
fn normalized_packet_digest(decoded : @engine.DecodedPacket) -> String {
  let cmds : Array[@engine.DecodedCmd] = []
  for cmd in decoded.cmds {
    match cmd {
      PushClip(_, _, _, _, _) | PopClip => ()
      DrawShape(_, start, count, ox, oy, color, op, flags) =>
        cmds.push(DrawShape(0U, start, count, ox, oy, color, op, flags))
      DrawQuadRange(first, count) =>
        // A clip can split a range without changing the draw order.
        for index in first..<(first + count) {
          cmds.push(DrawQuadRange(index, 1U))
        }
    }
  }
  let packet = { ..decoded, header: { ..decoded.header, frame_id: 0U, }, cmds, }
  packet_digest(@engine.encode_decoded(packet))
}

///|
/// Decode the submitted packet once, outside the timed interval.
pub fn packet_parity_digests(
  packet : FixedArray[Byte],
  editor~ : Bool,
) -> (String, String?) raise @engine.PacketDecodeError {
  let decoded = @engine.decode_packet(packet)
  (
    normalized_packet_digest(decoded),
    if editor {
      Some(overlay_quad_digest(decoded.quads))
    } else {
      None
    },
  )
}

///|
/// The minimal editor workloads have no painted boxes. Their NBFP quads
/// carry the caret, selection, and marked underlines, in paint order.
pub fn editor_overlay_digest(
  packet : FixedArray[Byte],
) -> String raise @engine.PacketDecodeError {
  overlay_quad_digest(@engine.decode_packet(packet).quads)
}

///|
fn overlay_quad_digest(decoded_quads : Array[@engine.NbQuad]) -> String {
  let quads = StringBuilder()
  for quad in decoded_quads {
    quads.write_string(
      "\{quad.x},\{quad.y},\{quad.w},\{quad.h},\{quad.fill.to_uint()};",
    )
  }
  hash_key_str(quads.to_string()).to_string(radix=16)
}

///|
pub fn frame_parity_json(
  scene : @engine.Scene,
  workload : Workload,
  packed : String,
  len : Int32,
) -> String raise @engine.PacketDecodeError {
  let (width, height) = workload.viewport()
  let summary = summarize_frame(scene, width~, height~)
  let packet = unpack_u16_bytes(packed, len)
  let (normalized, overlay) = packet_parity_digests(
    packet,
    editor=workload.is_editor(),
  )
  let obj : Map[String, @json.Json] = {
    "nodes": @json.Json::number(summary.nodes.to_double()),
    "visible_texts": @json.Json::number(summary.visible_texts.to_double()),
    "text_digest": @json.Json::string(summary.text_digest),
    "nbfp_digest": @json.Json::string(packet_digest(packet)),
    "normalized_nbfp_digest": @json.Json::string(normalized),
  }
  if overlay is Some(digest) {
    obj["overlay_digest"] = @json.Json::string(digest)
  }
  @json.Json::object(obj).stringify()
}
