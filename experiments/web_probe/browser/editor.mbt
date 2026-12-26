///|
let editor_key : UInt64 = 0x5745_4250_5245_4454UL

///|
priv struct EditorProbe {
  driver : @signal.SceneDriver
  buffer : @signal.TextBuffer
  port : CanvasPort
  mut pending_epoch : Bool
  mut stepping : Bool
  mut now : UInt64
  mut edit_seq : UInt64
  mut generation : Int32
  mut discards : Int32
  /// The AX frame of the last accepted frame, for reads while the next one is in flight.
  mut ax_frame : Int32
}

///|
/// One autofocused 24 pt text field labelled for AX, mounted on a 640 x 160 window.
fn editor_probe() -> EditorProbe {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=640.0,
    viewport_h=160.0,
  )
  guard driver.mount_root(
      0x5745_4250_524F_4F54UL,
      layout={
        ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pct(100.0)),
        direction: Column,
        align_items: Start,
        pad_l: 12.0,
        pad_r: 12.0,
        pad_t: 12.0,
        pad_b: 12.0,
      },
      focus_scope_flags=@engine.scope_autofocus,
    )
    is Some(root) else {
    abort("probe root refused")
  }
  let buffer = @signal.TextBuffer::new(root.scope(), initial="WWWWi")
  guard driver.mount_text_field(
      root.scope(),
      root,
      editor_key,
      buffer,
      style={ ..@engine.TextStyle::default(), font_size_pt: 24.0, },
      layout={
        ..@engine.LayoutStyle::default(),
        pad_l: 4.0,
        pad_r: 4.0,
        pad_t: 4.0,
        pad_b: 4.0,
      },
    )
    is Some(field) else {
    abort("probe editor refused")
  }
  driver.set_ax_role(field, Some(TextField)) |> ignore
  driver.set_ax_label(field, "Probe editor") |> ignore
  {
    driver,
    buffer,
    port: { epoch: 0U, },
    pending_epoch: false,
    stepping: false,
    now: 0UL,
    edit_seq: 0UL,
    generation: -1,
    discards: 0,
    ax_frame: -1,
  }
}

///|
let probe : EditorProbe = editor_probe()

///|
fn visit_candidate(
  frame : UInt32,
  shape : UInt32,
  font_epoch : UInt32,
  width : Float,
) -> Unit = "host" "candidate"

///|
fn publish_snapshot(
  generation : Int32,
  frame : UInt32,
  shape : UInt32,
  epoch : UInt32,
  x : Float,
  y : Float,
  w : Float,
  h : Float,
  label : String,
  value : String,
  caret : Int32,
  ime_x : Float,
  ime_y : Float,
  ime_w : Float,
  ime_h : Float,
  marked : Bool,
  session : UInt32,
  discard_ime : Int32,
) -> Unit = "host" "publish"

///|
#export_name("font_init")
pub fn font_init() -> Unit {
  probe.discards = 0
}

///|
#export_name("font_ready")
pub fn font_ready() -> Unit {
  probe.pending_epoch = true
}

///|
#export_name("accepted_hit")
pub fn accepted_hit(x : Float, y : Float) -> Bool {
  let scene = probe.driver.scene()
  // A Signal field takes the press itself, without a click action.
  let hit = scene.hit_test_accepted(x, y)
  hit.is_present() && hit == scene.find_unique_by_key(editor_key)
}

///|
/// The accessibility tree of the last accepted frame.
fn accepted_ax() -> @host.DecodedNbax? {
  guard probe.driver.encode_ax_packet_v7(0U) is Some(packet) else {
    return None
  }
  match @host.decode_nbax_v7(packet) {
    Ok(ax) => Some(ax)
    Err(_) => None
  }
}

///|
#export_name("accepted_ax_frame")
pub fn accepted_ax_frame() -> Int32 {
  match accepted_ax() {
    Some(ax) => ax.frame_id.reinterpret_as_int()
    None => probe.ax_frame
  }
}

///|
fn editor_shape() -> @engine.ShapedParagraph {
  let scene = probe.driver.scene()
  let editor = scene.find_unique_by_key(editor_key)
  // A Signal field is its own text slot.
  let named = scene.text_slot_of(editor)
  let slot = if named.is_present() { named } else { editor }
  guard scene.shaped_of(slot) is Some(shape) else {
    abort("missing editable TextLayoutPort shape")
  }
  shape
}

///|
fn count_discards() -> Unit {
  for a in probe.driver.take_actions() {
    if a is DiscardIme(_) {
      probe.discards = probe.discards + 1
    }
  }
}

///|
fn publish_accepted() -> Unit {
  let d = probe.driver
  let scene = d.scene()
  let shape = editor_shape()
  count_discards()
  guard accepted_ax() is Some(ax) &&
    ax.frame_id == scene.accepted_frame_id() &&
    ax.nodes.get(ax.focused_idx) is Some(editor) &&
    editor.role is TextField &&
    d.ime_caret_rect() is Some((caret, ime)) &&
    d.ime_session() != 0U else {
    abort("Accepted editor must publish focused AX and visible IME geometry")
  }
  let rect = editor.rect
  probe.ax_frame = ax.frame_id.reinterpret_as_int()
  probe.generation = probe.generation + 1
  publish_snapshot(
    probe.generation,
    ax.frame_id,
    shape.shape_id,
    shape.font_epoch,
    rect.x,
    rect.y,
    rect.w,
    rect.h,
    editor.label,
    editor.inline_value,
    caret,
    ime.x,
    ime.y,
    ime.w,
    ime.h,
    probe.buffer.is_composing(),
    d.ime_session(),
    probe.discards,
  )
}

///|
fn push_synthetic_ime(event : @engine.KeyInterp) -> Unit {
  probe.edit_seq = probe.edit_seq + 1UL
  probe.driver.push_host_key(
    Window,
    @engine.key_code_synthetic_ime,
    0U,
    ime=true,
    session=probe.driver.ime_session(),
    seq=probe.edit_seq,
    interps=[event],
  )
}

///|
fn run_step(kind : Int32, text : String, retry : Bool) -> Int32 {
  let d = probe.driver
  // UnmarkText is applied with the currently published font. The following step may bump.
  if probe.pending_epoch && !probe.buffer.is_composing() && kind != 1 {
    probe.pending_epoch = false
    probe.port.epoch = probe.port.epoch + 1U
    // A font change reshapes on the next layout.
    d.scene().mark_dirty(@engine.dirty_layout)
  }
  probe.now = probe.now + 16_666_667UL
  match kind {
    1 => push_synthetic_ime(SetMarkedText(-1, 0, text.length(), 0, text, []))
    2 => push_synthetic_ime(UnmarkText)
    _ => ()
  }
  d.set_frame_time_ns(probe.now)
  match
    d.frame(
      probe.port,
      viewport_w=640.0,
      viewport_h=160.0,
      clear_color=@nb.Color::rgb(255, 255, 255),
      submit=packet => {
        let decoded = @engine.decode_packet(packet) catch {
          _ => abort("invalid editor NBFP")
        }
        let shape = editor_shape()
        guard decoded.cmds.any(cmd => {
          cmd is DrawShape(id, _, _, _, _, _, _, _) && id == shape.shape_id
        }) else {
          abort("editor shape missing from NBFP")
        }
        visit_candidate(
          decoded.header.frame_id,
          shape.shape_id,
          shape.font_epoch,
          shape.width_pt,
        )
        if retry {
          Retry
        } else {
          Accepted
        }
      },
    ) {
    Staged(Accepted) => {
      publish_accepted()
      1
    }
    Staged(_) => {
      count_discards()
      2
    }
    _ => {
      count_discards()
      0
    }
  }
}

///|
#export_name("font_step")
pub fn font_step(kind : Int32, text : String, retry : Bool) -> Int32 {
  if probe.stepping {
    return -1
  }
  probe.stepping = true
  let result = run_step(kind, text, retry)
  probe.stepping = false
  result
}
