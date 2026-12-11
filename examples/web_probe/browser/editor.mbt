///|
let editor_key : UInt64 = @element.hash_key_str("web-probe-editor")

///|
fn editor_view(
  value : @engine.TextEditState,
) -> @element.Element[@engine.TextEditState] {
  @element.div()
  .col()
  .align_items(Start)
  .padding(12.0)
  .focus_scope(autofocus=true)
  .child(
    @element.text_input(value, edit => edit, size_pt=24.0)
    .padding(4.0)
    .key(editor_key)
    .ax(role=TextField, label="Probe editor"),
  )
}

///|
priv struct EditorProbe {
  rt : @element.Runtime[@engine.TextEditState, @engine.TextEditState]
  host : @element.RecordingHostOutbound
  icons : @engine.DeterministicIconPort
  port : CanvasPort
  mut pending_epoch : Bool
  mut stepping : Bool
  mut now : UInt64
  mut edit_seq : UInt64
  mut generation : Int32
}

///|
let probe : EditorProbe = {
  rt: @element.Runtime::new(
    { update: (_, next) => next, view: editor_view, on_host: _ => None, },
    @engine.TextEditState::new(text="WWWWi"),
    640.0,
    160.0,
    1.0,
  ),
  host: @element.RecordingHostOutbound::new(),
  icons: @engine.DeterministicIconPort::new(),
  port: { epoch: 0U, },
  pending_epoch: false,
  stepping: false,
  now: 0UL,
  edit_seq: 0UL,
  generation: -1,
}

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
  probe.rt.set_ax_capture(true)
}

///|
#export_name("font_ready")
pub fn font_ready() -> Unit {
  probe.pending_epoch = true
}

///|
#export_name("accepted_hit")
pub fn accepted_hit(x : Float, y : Float) -> Bool {
  let scene = probe.rt.scene()
  let hit = scene.hit_test_accepted(x, y, require_action=true)
  hit.is_present() && hit == scene.find_unique_by_key(editor_key)
}

///|
#export_name("accepted_ax_frame")
pub fn accepted_ax_frame() -> Int32 {
  match probe.rt.capture_ax_snapshot() {
    Some(ax) => ax.frame_id.reinterpret_as_int()
    None => -1
  }
}

///|
fn editor_shape() -> @engine.ShapedParagraph {
  let scene = probe.rt.scene()
  let editor = scene.find_unique_by_key(editor_key)
  guard scene.shaped_of(scene.text_slot_of(editor)) is Some(shape) else {
    abort("missing editable TextLayoutPort shape")
  }
  shape
}

///|
fn publish_accepted() -> Unit {
  let scene = probe.rt.scene()
  let shape = editor_shape()
  guard probe.rt.capture_ax_snapshot() is Some(ax) &&
    ax.frame_id == scene.accepted_frame_id() &&
    ax.nodes.get(ax.focused_idx) is Some(editor) &&
    editor.role is TextField &&
    editor.focused &&
    probe.host.last_geom is Some((session, caret, ime, true)) &&
    session == probe.rt.ime_session_id() else {
    abort("Accepted editor must publish focused AX and visible IME geometry")
  }
  let rect = editor.rect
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
    editor.value,
    caret,
    ime.x,
    ime.y,
    ime.w,
    ime.h,
    probe.rt.state().has_marked(),
    session,
    probe.host.discard_ime_count,
  )
}

///|
fn synthetic_ime(event : @engine.KeyInterp) -> @engine.HostEvent {
  probe.edit_seq = probe.edit_seq + 1UL
  Key(
    1U,
    probe.now,
    @engine.key_code_synthetic_ime,
    0U,
    Down,
    false,
    true,
    probe.rt.ime_session_id(),
    probe.edit_seq,
    "",
    [event],
  )
}

///|
fn run_step(kind : Int32, text : String, retry : Bool) -> Int32 {
  // UnmarkText is applied with the currently published font. The following step may bump.
  if probe.pending_epoch && !probe.rt.state().has_marked() && kind != 1 {
    probe.pending_epoch = false
    probe.port.epoch = probe.port.epoch + 1U
    // step_window needs a render wake before Runtime reads the port epoch.
    probe.rt.scene().mark_dirty(@engine.dirty_layout)
  }
  probe.now = probe.now + 16_666_667UL
  let events = match kind {
    1 => [synthetic_ime(SetMarkedText(-1, 0, text.length(), 0, text, []))]
    2 => [synthetic_ime(UnmarkText)]
    _ => []
  }
  let demand = @element.step_window(
    probe.rt,
    1U,
    { items: [Events(1U, events)], max_barrier_serial: probe.edit_seq, },
    probe.now,
    probe.port,
    probe.icons,
    probe.host,
    @element.NoopClipboard::new(),
    _ => (),
    (packet, _) => {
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
  ) catch {
    _ => abort("editor frame encoding failed")
  }
  match demand.submitted {
    Some(Accepted) => {
      publish_accepted()
      1
    }
    Some(Retry) => 2
    None => 0
    _ => abort("unexpected editor submit result")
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
