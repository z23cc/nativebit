///|
/// The frame driver: one `engine::Scene`, one reactive `Graph`, and the two
/// rules that keep an untrusted subtree or a refused frame from tearing the
/// one on screen.
///
/// 1. *A frame is one step.* `frame` runs the effects, lays out, encodes, hands
///    the packet to the window and applies the answer before it returns.
///    Nothing of the application runs between the encode and the answer, so no
///    state is half shown. A packet the window did not take is gone: the next
///    frame is staged from the tree as it is then. What input is resolved
///    against (hits, actions, the keymap, the caret) moves only when a packet
///    is `Accepted`.
/// 2. *Structural refusal before the first node.* A proposal arrives as plain
///    data, including whatever privileges it would like. `admit_proposal` is
///    the only way in, and it answers from the spec alone: a refusal never
///    reaches `Scene::create_box`, so the layers, `inert_floor`, focus traps,
///    root `Clip` and node slots of the live scene are untouched.

///|
/// What a frame came to.
#derive(Eq, Debug)
pub(all) enum FrameOutcome {
  /// Effects ran, layout settled, the packet was encoded and handed over. Carries the window's
  /// answer: anything but `Accepted` leaves the window as it was and owes a new frame.
  Staged(@engine.SubmitResult)
  /// Nothing changed: no effect ran, no window moved and the scene owes no
  /// paint or scroll. Nothing was encoded, so the packet the host already has
  /// is still correct. Also the answer while the window is hidden: its
  /// commands and streams ran, and nothing was encoded.
  Unchanged
  /// Nothing is mounted yet.
  NoRoot
  /// The tree is too large for one NBFP packet. The scene is left staged.
  EncodeFailed
}

///|
/// Why an untrusted subtree was refused.
#derive(Eq, Debug)
pub(all) enum RejectReason {
  LayerRequested
  ModalInertFloorRequested
  FocusTrapRequested
  RootClipCancelled
  /// `(requested_nodes, budget)`, the container node included.
  NodeBudgetExceeded(Int32, Int32)
  /// The parent is dead, belongs to another `Scene`, or is a `VirtualList`
  /// container whose children the window commit owns.
  InvalidParent
}

///|
/// An untrusted subtree as it arrives from a panel script or a plugin: data,
/// plus the privileges it asks for.
#derive(Eq, Debug)
pub(all) struct ProposalSpec {
  key : UInt64
  want_layer : Bool
  want_modal_inert_floor : Bool
  want_focus_trap : Bool
  want_root_overflow : @engine.Overflow?
  rows : Array[String]
}

///|
/// A proposal that asks for no privileges at all.
pub fn ProposalSpec::benign(key : UInt64, rows : Array[String]) -> ProposalSpec {
  {
    key,
    want_layer: false,
    want_modal_inert_floor: false,
    want_focus_trap: false,
    want_root_overflow: None,
    rows,
  }
}

///|
/// Total nodes an admitted proposal may occupy, its own container included.
pub let proposal_node_budget : Int32 = 64

///|
struct SceneDriver {
  scene : @engine.Scene
  graph : Graph
  root_scope : Scope
  lists : Array[VirtualListHandle]
  rejections : Array[RejectReason]
  mut root : NodeHandle?
  mut vw : Float
  mut vh : Float
  mut titlebar : Signal[TitlebarInsets]?
  mut window_regions : Map[UInt64, WindowRegion]?
  mut draws_controls : Bool
  mut window_action : ((WindowControl) -> Bool)?
  mut maximized : Signal[Bool]?
  mut viewport_size : Signal[(Float, Float)]?
  mut screen_origin : (Float, Float)?
  mut staged : Int32
  mut unchanged : Int32
  mut accepted : Int32
  mut effect_runs_in_frame : Int32
  mut layout_runs : Int32
  mut staged_packet : FixedArray[Byte]?
  /// Memoised FNV-1a of `staged_packet`. Hashing a whole NBFP packet costs more
  /// than encoding it, so it is never done on the frame path — only when a
  /// caller actually asks for the digest.
  mut packet_digest : UInt64
  mut packet_digest_valid : Bool
  /// Encode inputs with no dirty bit of their own, so an unchanged-frame
  /// short circuit has to compare them itself.
  mut last_scale : Float
  /// The scale of the frame being prepared.
  mut scale : Float
  mut last_clear : @nb.Color
  mut proposal_parent : NodeHandle?
  mut proposal_scope : Scope?
  mut proposal_slot : Int32
  // Discrete input (`dispatch.mbt`). The action table is triple buffered:
  // `live_actions` is what the tree says now, `staged_actions` is what the
  // last packet was encoded with, and `accepted_actions` is what the host
  // last accepted — the only one a click or a key is ever resolved against.
  live_actions : Map[UInt64, ActionEntry]
  mut live_actions_rev : Int32
  mut staged_actions : Map[UInt64, ActionEntry]
  mut staged_actions_rev : Int32
  mut accepted_actions : Map[UInt64, ActionEntry]
  fields : Map[UInt64, FieldRef]
  mut text_fields : Int32
  mut project_text : ((&@engine.TextLayoutPort) -> &@engine.TextLayoutPort)?
  mut input_shaper : &@engine.TextLayoutPort?
  /// One cursor record per tracked list, by the list node's packed id (rule D).
  cursors : Map[UInt64, CursorRec]
  pending_input : Array[PendingInput]
  mut outbox : Array[HostAction]
  mut drag_hook : DragHook?
  mut wheel_hook : WheelHook?
  /// The frame in which a wheel last scrolled, by `accepted`.
  mut wheeled : Int32
  /// Code editing, installed by `mount_code_field` (`code_field.mbt`).
  mut code : CodeHook?
  /// What draws over laid out text besides the focused field: code decorations and the selection
  /// of read-only text. They run in every staged frame, over overlays that were just cleared.
  mut painters : Array[(&@engine.TextLayoutPort) -> Unit]?
  mut field_styles : Map[UInt64, @engine.TextOverlayStyle]?
  /// The regions of read-only text and the window's selection in them (`text_select.mbt`).
  mut selecting : SelectHook?
  /// Pointer presses of any button so far; a click run counts only adjacent ones.
  mut presses : UInt32
  mut double_click_ns : UInt64
  mut context_hook : ContextHook?
  /// The control whose click handler is running: a layer it opens restores focus to it.
  mut opener : @engine.StableId
  mut focus_hook : FocusHook?
  mut writing : Writing?
  mut layout_hook : LayoutHook?
  mut cursor_hook : CursorHook?
  /// The shaper of the last frame, for text queries between frames (`text_query.mbt`).
  mut text_shaper : &@engine.TextLayoutPort?
  mut native : NativeHook?
  log : DispatchLog
  mut primary_mod : UInt32
  /// The primary pointer's session (rule F1); `None` is Idle.
  mut pointer : PointerSession?
  /// The primary press as the scene has it.
  press : ScenePress
  /// The frozen targets of rule G, installed by `on_drag` and `bind_record_key`.
  mut publish : PublishHook?
  /// The record key of the activation running now (`input_record`).
  mut input_record : UInt64?
  mut scroll_converges : Int32
  /// The one IME session the host quotes back. It moves on every change of
  /// IME owner and whenever the owner's text is replaced under a composition,
  /// so no event of an earlier session can land in a field (`dispatch.mbt`).
  mut ime_session : UInt32
  /// Packed id of the field that owns the IME, `0` for none.
  mut ime_owner : UInt64
  mut overlay_revision : (UInt32, Int32, Int32)?
  mut staged_caret : (UInt32, @engine.CaretGeometry)?
  mut accepted_caret : (UInt32, @engine.CaretGeometry)?
  /// Roots of hidden subtrees: nothing under them takes focus or input.
  hidden : Map[UInt64, Bool]
  /// AX annotations by engine-packed id, and their revision (`ax.mbt`).
  ax_notes : Map[UInt64, AxNote]
  /// Test names by engine-packed id (`test_name.mbt`); created on first use.
  mut test_names : Map[UInt64, String]?
  mut ax_revision : Int32
  /// What the last AX packet encoded offered, and what the one the window took did: an AX request
  /// is held against the second (`ax_actions.mbt`).
  mut ax_staged : AxOffers
  mut ax_acked : AxOffers
  /// Synchronous clipboard read for primary-mod `V`, on hosts that have one.
  mut clipboard_reader : (() -> String)?
  mut clipboard_rich : (() -> Clip)?
  mut clipboard_data : (() -> ClipData?)?
  mut data_writer : ((Bytes, String, String, (CopyResult) -> Unit) -> Unit)?
  mut drag_writer : ((Int32, Bytes, String, String) -> Int32)?
  mut drag_poll : (() -> Unit)?
  mut drag_picker : ((Int32, Float, Float) -> (Int32, UInt32, Float, Float))?
  mut paste_handlers : Map[UInt64, (ClipData) -> Unit]?
  mut clipboard_writer : ((String, (ClipboardResult) -> Unit) -> Unit)?
  /// Edit sequences and clipboard batches of host keys (`host_keys.mbt`).
  keys : HostKeys
  mut frame_work : &FrameWorkPort?
  /// The single input consumer is delivering (`input_queue.mbt`).
  mut consuming : Bool
  /// A call of `frame` is on the stack, with the input it lands before and after.
  mut framing : Bool
  /// A frame is on the stack, from its first effect to the window's answer: input waits,
  /// callbacks do not settle.
  mut in_frame : Bool
  /// From handing the packet over until its answer is applied: application code waits too
  /// (`invoke_app`), and the extension slot stays with the hook that staged the packet.
  mut submitting : Bool
  mut settling : Bool
  /// The input that waited for the answer lands: no lifecycle work, whoever settles.
  mut submit_replay : Bool
  /// The layer stack's hooks, installed by `mount_layered_root` (`layer_stack.mbt`).
  mut layers : &LayerHooks?
  mut layer_ctl : LayerCtl?
  /// The current window's file events (`file_dialog.mbt`, rule K).
  mut files : FileSession
  /// The serial of the last window session.
  mut file_serial : UInt64
  /// The host frame clock in nanoseconds; frame tasks read it in milliseconds.
  mut frame_ns : UInt64
  mut occluded : Bool
  /// The window answered `UnsupportedFeature` (`host_events.mbt`).
  mut halted : Bool
  /// The last packet was refused without `Accepted`, so its `dirty_hit` is
  /// left over and asks for no frame on its own (`restage_mask`).
  mut refused_hits : Bool
  /// The window's appearance as the host last reported it.
  dark : Signal[Bool]
  /// Whether the window has key focus; without it no field owns the IME.
  mut tab_exit : Bool
  mut window_focused : Bool
  mut alt_release : (() -> Unit)?
  /// The first IME session after the window last lost focus: keys stamped
  /// with an earlier one were typed before the blur.
  mut focus_floor : UInt32
  /// The extension slot (`frame_ext.mbt`) and the packet its `encode` staged.
  mut ext : FrameExtHook?
  mut staged_ext : StagedExtPacket?
  /// Encodes a frame of a window without an extension, in the place of `Scene::encode`. Only
  /// `bind_strokes` sets it, so an app without strokes links none of it.
  mut plain_encode : ((@engine.Scene, Float, Float, Float, @nb.Color) -> StagedExtPacket? raise @engine.PacketError)?
  /// The attached input trace, if any (`trace.mbt`).
  mut trace : TraceHook?
  /// Timers and the hover, focus and layout readers (`watch.mbt`).
  mut watch : &WatchHooks?
  mut motion_reduced : Bool
  mut scroll_hook : ScrollHook?
  mut watch_ctl : WatchCtl?
  /// Where the pointer was last, `None` once it left. Kept without `watch` too, for a hover reader
  /// that comes later.
  mut pointer_at : (Float, Float)?
  /// The installed `WorkbenchExt`, whoever installed it, and the pictures it
  /// draws (`picture.mbt`).
  mut workbench : WorkbenchExt?
  mut pictures : PictureBoard?
  mut haptic_output : ((Haptic) -> Bool)?
  mut lock : PointerLock?
  mut lock_port : ((UInt32, Bool) -> Bool)?
  mut lock_gen : UInt32
  mut lookup_titles : ((Scope, UInt64, () -> String) -> Unit)?
  mut dictionary : ((Float, Float) -> ((Bool) -> Unit)?)?
  mut releasing : Bool
}

///|
/// A driver for one window. It owns `graph`: the graph's effects run in this
/// window's turns and frames, so a graph that already has a driver aborts.
pub fn SceneDriver::new(
  graph : Graph,
  viewport_w~ : Float = 900.0,
  viewport_h~ : Float = 600.0,
) -> SceneDriver {
  // A bare `panic`: a message would be a string import in every build.
  if graph.driven {
    panic()
  }
  graph.driven = true
  let root_scope = Scope::root(graph)
  {
    scene: @engine.Scene::new(),
    graph,
    root_scope,
    lists: [],
    rejections: [],
    root: None,
    vw: viewport_w,
    vh: viewport_h,
    titlebar: None,
    window_regions: None,
    draws_controls: false,
    window_action: None,
    maximized: None,
    viewport_size: None,
    screen_origin: None,
    staged: 0,
    unchanged: 0,
    accepted: 0,
    effect_runs_in_frame: 0,
    layout_runs: 0,
    staged_packet: None,
    packet_digest: 0UL,
    packet_digest_valid: false,
    last_scale: 0.0,
    scale: 0.0,
    last_clear: @nb.Color::rgb(0, 0, 0),
    proposal_parent: None,
    proposal_scope: None,
    proposal_slot: -1,
    live_actions: Map([]),
    live_actions_rev: 0,
    staged_actions: Map([]),
    staged_actions_rev: 0,
    accepted_actions: Map([]),
    fields: Map([]),
    text_fields: 0,
    project_text: None,
    input_shaper: None,
    cursors: Map([]),
    pending_input: [],
    outbox: [],
    drag_hook: None,
    wheel_hook: None,
    wheeled: -1,
    code: None,
    painters: None,
    field_styles: None,
    selecting: None,
    presses: 0U,
    double_click_ns: 500_000_000UL,
    context_hook: None,
    opener: @engine.StableId::invalid(),
    focus_hook: None,
    writing: None,
    layout_hook: None,
    cursor_hook: None,
    text_shaper: None,
    native: None,
    log: DispatchLog::new(),
    primary_mod: @engine.mod_meta,
    pointer: None,
    publish: None,
    input_record: None,
    scroll_converges: 0,
    ime_session: 1U,
    ime_owner: 0UL,
    overlay_revision: None,
    staged_caret: None,
    accepted_caret: None,
    hidden: Map([]),
    ax_notes: Map([]),
    test_names: None,
    ax_revision: 0,
    ax_staged: AxOffers::none(),
    ax_acked: AxOffers::none(),
    clipboard_reader: None,
    clipboard_rich: None,
    clipboard_data: None,
    data_writer: None,
    drag_writer: None,
    drag_poll: None,
    drag_picker: None,
    paste_handlers: None,
    clipboard_writer: None,
    keys: HostKeys::new(),
    press: ScenePress::new(),
    frame_work: None,
    consuming: false,
    framing: false,
    in_frame: false,
    submitting: false,
    settling: false,
    submit_replay: false,
    layers: None,
    layer_ctl: None,
    files: FileSession::new(0UL),
    file_serial: 0UL,
    frame_ns: 0UL,
    occluded: false,
    halted: false,
    refused_hits: false,
    dark: root_scope.signal(false),
    alt_release: None,
    tab_exit: false,
    window_focused: true,
    focus_floor: 0U,
    ext: None,
    staged_ext: None,
    plain_encode: None,
    trace: None,
    watch: None,
    motion_reduced: false,
    scroll_hook: None,
    watch_ctl: None,
    pointer_at: None,
    workbench: None,
    pictures: None,
    haptic_output: None,
    lock: None,
    lock_port: None,
    lock_gen: 0U,
    lookup_titles: None,
    dictionary: None,
    releasing: false,
  }
}

///|
pub fn SceneDriver::scene(self : SceneDriver) -> @engine.Scene {
  self.scene
}

///|
pub fn SceneDriver::graph(self : SceneDriver) -> Graph {
  self.graph
}

///|
/// The scope the mounted root and everything the driver owns hangs off.
pub fn SceneDriver::root_scope(self : SceneDriver) -> Scope {
  self.root_scope
}

///|
/// Whether a frame is on the stack: a window procedure that runs inside `submit` asks here before
/// it does what only makes sense between frames. Input needs no such question, it waits by itself.
pub fn SceneDriver::is_in_frame(self : SceneDriver) -> Bool {
  self.in_frame
}

///|
/// Packets encoded and handed over so far, whatever the window answered.
pub fn SceneDriver::staged_frames(self : SceneDriver) -> Int32 {
  self.staged
}

///|
pub fn SceneDriver::accepted_frames(self : SceneDriver) -> Int32 {
  self.accepted
}

///|
/// Frames that settled to no visible change and were never encoded.
pub fn SceneDriver::unchanged_frames(self : SceneDriver) -> Int32 {
  self.unchanged
}

///|
pub fn SceneDriver::effect_runs_in_frame(self : SceneDriver) -> Int32 {
  self.effect_runs_in_frame
}

///|
pub fn SceneDriver::layout_runs(self : SceneDriver) -> Int32 {
  self.layout_runs
}

///|
pub fn SceneDriver::viewport(self : SceneDriver) -> (Float, Float) {
  (self.vw, self.vh)
}

///|
/// The window's content origin in screen logical points, as last reported by the
/// host (`WindowMoved`), or `None` where the host reports none, as on the Web.
pub fn SceneDriver::screen_origin(self : SceneDriver) -> (Float, Float)? {
  self.screen_origin
}

///|
/// Adopts the host's screen origin for this window. Non-finite reports are dropped.
pub fn SceneDriver::set_screen_origin(
  self : SceneDriver,
  origin : (Float, Float)?,
) -> Unit {
  self.screen_origin = match origin {
    Some((x, y)) if x.is_finite() && y.is_finite() => Some((x, y))
    _ => None
  }
}

///|
/// A window point in screen logical points, given the window's screen `origin`.
pub fn screen_point(
  origin : (Float, Float),
  x : Float,
  y : Float,
) -> (Float, Float) {
  (origin.0 + x, origin.1 + y)
}

///|
/// A screen origin in logical points from a host's physical-pixel origin at
/// `scale` (the window display's points-per-pixel factor, 1 on an unscaled
/// display). A non-positive or non-finite scale behaves as 1.
pub fn screen_origin_from_px(
  px_x : Float,
  px_y : Float,
  scale : Float,
) -> (Float, Float) {
  let s = if scale.is_finite() && scale > 0.0 { scale } else { 1.0 }
  (px_x / s, px_y / s)
}

///|
/// Tracks viewport changes in a binding or effect. Plain viewport() reads
/// remain untracked so existing bindings keep their original dependencies.
pub fn SceneDriver::watch_viewport(self : SceneDriver) -> (Float, Float) {
  let size = match self.viewport_size {
    Some(size) => size
    None => {
      let size = self.root_scope.signal(self.viewport())
      self.viewport_size = Some(size)
      size
    }
  }
  size.get()
}

///|
/// Adopts a new window size; the next frame lays out against it. App code that
/// reads `viewport` while flushing sees the size this frame will draw at.
pub fn SceneDriver::set_viewport(
  self : SceneDriver,
  viewport_w : Float,
  viewport_h : Float,
) -> Unit {
  if viewport_w != self.vw || viewport_h != self.vh {
    self.vw = viewport_w
    self.vh = viewport_h
    if self.viewport_size is Some(size) {
      size.set((viewport_w, viewport_h))
    }
    self.scene.mark_dirty(@engine.dirty_layout)
  }
}

///|
/// Length of the staged NBFP packet, or `-1` when encoding failed.
pub fn SceneDriver::staged_packet_len(self : SceneDriver) -> Int32 {
  match self.staged_packet {
    Some(bytes) => bytes.length()
    None => -1
  }
}

///|
/// FNV-1a over the staged NBFP packet, computed on first ask and cached.
///
/// Deliberately not computed while staging: on a 1,021-node tree the hash cost
/// more than `Scene::encode` itself, which made every frame pay for a
/// diagnostic almost no frame reads.
pub fn SceneDriver::staged_packet_digest(self : SceneDriver) -> UInt64 {
  if self.packet_digest_valid {
    return self.packet_digest
  }
  let d = match self.staged_packet {
    Some(bytes) => fnv1a(bytes)
    None => 0UL
  }
  self.packet_digest = d
  self.packet_digest_valid = true
  d
}

///|
pub fn SceneDriver::rejections(self : SceneDriver) -> Array[RejectReason] {
  self.rejections
}

///|
/// Mounts the trusted root and takes ownership of its `Clip`.
///
/// Only this path may declare a focus trap, because only the application owns
/// the window's keyboard containment.
pub fn SceneDriver::mount_root(
  self : SceneDriver,
  key : UInt64,
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
  focus_scope_flags~ : UInt32 = 0U,
) -> NodeHandle? {
  self.end_exits()
  self.detach_layers()
  let node = NodeHandle::box(self.root_scope, self.scene, key, layout={
    ..layout,
    overflow: Clip,
  })
  node.lock_clip()
  self.scene.set_root_node(node.id()) |> ignore
  if focus_scope_flags != 0U {
    self.scene.set_focus_scope(node.id(), focus_scope_flags) |> ignore
  }
  self.root = Some(node)
  self.scene.mark_dirty(@engine.dirty_view)
  Some(node)
}

///|
/// `mount_root`, but the root belongs to `owner` instead of the driver's own
/// scope: disposing `owner` unmounts the root and leaves nothing behind on the
/// driver, which is what a host that mounts and disposes an application many
/// times needs. Until the next mount, `frame` reports `NoRoot`.
pub fn SceneDriver::mount_root_in(
  self : SceneDriver,
  owner : Scope,
  key : UInt64,
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
  focus_scope_flags~ : UInt32 = 0U,
) -> NodeHandle? {
  guard !owner.is_disposed() && physical_equal(owner.graph(), self.graph) else {
    return None
  }
  // The new root may not belong to the layer stack it replaces: detaching would take it
  // down with the stack. Refused before anything changes.
  guard !(self.layers is Some(l) && l.holds(owner)) else { return None }
  self.end_exits()
  self.detach_layers()
  let node = NodeHandle::box(owner, self.scene, key, layout={
    ..layout,
    overflow: Clip,
  })
  node.lock_clip()
  self.scene.set_root_node(node.id()) |> ignore
  if focus_scope_flags != 0U {
    self.scene.set_focus_scope(node.id(), focus_scope_flags) |> ignore
  }
  self.root = Some(node)
  self.scene.mark_dirty(@engine.dirty_view)
  owner.on_cleanup(() => {
    if self.root is Some(r) && physical_equal(r, node) {
      self.root = None
      self.end_exits()
    }
  })
  Some(node)
}

///|
pub fn SceneDriver::root(self : SceneDriver) -> NodeHandle? {
  self.root
}

///|
/// Registers a `VirtualList` for per-frame window convergence, with its cursor record. `cursor`,
/// when given, is the caller's signal the record keeps its cursor in: the caller reads it and may
/// write it, and a write of a row scrolls that row into view. Without one the record makes its
/// own.
///
/// Registering twice keeps the first record and only takes up a `cursor` given later. The list
/// unregisters itself, record and all, when its owning scope is disposed — otherwise
/// a frame would keep converging a list whose node is long gone.
pub fn SceneDriver::track_virtual_list(
  self : SceneDriver,
  list : VirtualListHandle,
  cursor? : Signal[Int32],
) -> Unit {
  let owner = list.owner()
  guard physical_equal(self.scene, list.scene) && !owner.is_disposed() else {
    return
  }
  let k = pack_id(list.id())
  let rec = match self.cursor_rec(list) {
    Some(rec) => rec
    None => {
      let raw = owner.signal(-1)
      let rec : CursorRec = { list, raw, reveal: false, seen: -1, watch: None, }
      self.cursors[k] = rec
      self.lists.push(list)
      owner.on_cleanup(() => {
        if self.cursor_rec(list) is Some(_) {
          self.cursors.remove(k)
        }
        if self.lists.search_by(l => physical_equal(l, list)) is Some(i) {
          self.lists.remove(i) |> ignore
          if self.lists.is_empty() {
            self.lists.shrink_to_fit()
          }
        }
      })
      rec
    }
  }
  if cursor is Some(sig) && !physical_equal(sig, rec.raw) {
    rec.raw = sig
    rec.seen = sig.peek()
    rec.reveal = rec.seen >= 0
    // One watch per record: the previous signal stops steering this list.
    if rec.watch is Some(old) {
      old.dispose()
    }
    let watch = owner.child()
    rec.watch = Some(watch)
    // A write the driver did not make asks for its row; reading `raw` only, it never writes it.
    watch.effect(() => {
      let v = sig.get()
      if v != rec.seen {
        rec.seen = v
        rec.reveal = v >= 0
      }
    })
  }
}

///|
/// `VirtualList`s this driver converges each frame.
pub fn SceneDriver::tracked_virtual_lists(self : SceneDriver) -> Int32 {
  self.lists.length()
}

///|
/// Lays out only when the engine still has layout work.
///
/// `needs_layout` — not the `dirty_layout` bit — is the condition, because a
/// change inside a Relayout Boundary deliberately leaves that bit clear and is
/// settled by the in-place re-placement queue instead.
fn SceneDriver::run_layout(
  self : SceneDriver,
  shaper : &@engine.TextLayoutPort,
) -> Unit {
  let prior_stage = turn_stage(Layout)
  defer turn_stage(prior_stage) |> ignore
  // A measured list may need to fill the window again after measuring new rows.
  for pass in 0..<8 {
    let due = self.scene.needs_layout()
    if due {
      let shaper = self.layout_port(shaper)
      match self.layers {
        Some(l) => l.layout(self.vw, self.vh, shaper)
        None => self.scene.layout(self.vw, self.vh, shaper)
      }
      self.scene.clear_dirty(@engine.dirty_layout)
      self.layout_runs = self.layout_runs + 1
    }
    guard self.layout_hook is Some(h) else { break }
    h.remeasure = false
    guard (h.run)(due) && (pass == 0 || h.remeasure) else { break }
  }
}

///|
/// Runs the effects a step of the frame queued, then the layout they owe.
fn SceneDriver::flush_and_layout(
  self : SceneDriver,
  shaper : &@engine.TextLayoutPort,
) -> Unit {
  self.effect_runs_in_frame = self.effect_runs_in_frame + self.graph.flush()
  self.run_layout(shaper)
}

///|
/// One frame, whole: waiting input, effects, layout, encode, and the window's answer to the packet.
///
/// `submit` hands the packet to the window and returns its answer; without it the packet is
/// accepted. Only `Accepted` makes the frame what input is resolved against. After any other answer
/// the packet is gone and the driver owes a frame (`needs_frame`), staged from the tree as it is
/// then, except after `UnsupportedFeature`: a window that cannot draw what is there is asked again
/// once something changes. Input and application code that arrive inside `submit` run when it has
/// returned.
///
/// The frame converges every tracked `VirtualList` after layout on purpose:
/// `virtual_list_needs_bucket` and `reveal_virtual_list_row` both read the list's measured height,
/// which is zero before the first pass.
///
/// A driver with a `FrameExtHook` is driven with `frame_ext`.
pub fn[T : @engine.TextLayoutPort] SceneDriver::frame(
  self : SceneDriver,
  shaper : T,
  viewport_w? : Float,
  viewport_h? : Float,
  scale~ : Float = 1.0,
  clear_color~ : @nb.Color = @nb.Color::rgb(0, 0, 0),
  submit~ : (FixedArray[Byte]) -> @engine.SubmitResult = _ => Accepted,
) -> FrameOutcome {
  // A frame never skips the hook it has. A bare `panic`: a message is a string import that every
  // plain build would carry.
  if self.ext is Some(_) {
    panic()
  }
  self.run_frame(
    viewport_w.unwrap_or(self.vw),
    viewport_h.unwrap_or(self.vh),
    scale,
    clear_color,
    shaper as &@engine.TextLayoutPort,
    NoExt,
    submit,
  )
}

///|
fn[X : FramePoints] SceneDriver::run_frame(
  self : SceneDriver,
  viewport_w : Float,
  viewport_h : Float,
  scale : Float,
  clear_color : @nb.Color,
  shaper : &@engine.TextLayoutPort,
  points : X,
  submit : (FixedArray[Byte]) -> @engine.SubmitResult,
) -> FrameOutcome {
  if self.framing {
    self.graph.report(Fault::new(FrameInsideFrame))
    return Unchanged
  }
  self.framing = true
  defer {
    self.framing = false
  }
  // Frame start is a consumer boundary: input still waiting lands before the frame.
  self.settle(true)
  self.drain_input()
  self.in_frame = true
  let staged = self.stage_frame(
    viewport_w, viewport_h, scale, clear_color, shaper, points,
  )
  match staged {
    Ended(outcome) => {
      self.in_frame = false
      self.drain_input()
      outcome
    }
    Packet(bytes) => {
      let res = self.hand_over(bytes, points, submit)
      self.in_frame = false
      self.graph.leave()
      self.after_answer(res)
      Staged(res)
    }
  }
}

///|
/// How the staging half of a frame ends: with bytes for the window, or before there are any.
priv enum Staging {
  Packet(FixedArray[Byte])
  Ended(FrameOutcome)
}

///|
/// Asks the window and applies its answer. What the window shows and what input is resolved against
/// change together here, or not at all.
///
/// The graph stays held until the caller has left the frame: a flush asked for meanwhile would
/// write a tree the window is just being told about.
fn[X : FramePoints] SceneDriver::hand_over(
  self : SceneDriver,
  bytes : FixedArray[Byte],
  points : X,
  submit : (FixedArray[Byte]) -> @engine.SubmitResult,
) -> @engine.SubmitResult {
  self.graph.enter()
  // What input is resolved against once the window shows this packet, made before the window can
  // change the tree. The scene answers for the accepted frame until then.
  let frame = match points.stage_accepted(self) {
    Some(f) => f
    None =>
      match self.layers {
        Some(l) => l.stage(self.vw, self.vh)
        None => self.scene.stage_frame(self.vw, self.vh)
      }
  }
  self.scene.stage_keymap(frame)
  self.keys.tab_target = @engine.StableId::invalid()
  let layer_ctl = self.layer_ctl
  // `Accepted` clears the dirt this packet draws. What a host writes from inside `submit` is not
  // in the packet, so it is told apart here and keeps asking for a frame.
  let drawn = self.scene.dirty_flags() & packet_dirt
  self.scene.clear_dirty(drawn)
  let hooked = self.ext is Some(_)
  let mut res = @engine.SubmitResult::Retry
  self.submitting = true
  let changed = self.scene.changes_in(() => res = submit(bytes))
  // A hook installed meanwhile did not stage this packet: it is put aside until the answer is
  // applied.
  let late_hook = if hooked { None } else { self.ext }
  if !hooked {
    self.ext = None
  }
  if changed {
    self.graph.report(Fault::new(ChangedInSubmit))
  }
  let late = self.scene.dirty_flags() & packet_dirt
  if res is Accepted {
    points.before_accept(self)
    self.scene.accept_frame(frame)
    // Springs that ended with this frame may have finished an exit. The layers of another root are
    // not in it.
    if (layer_ctl, self.layer_ctl) is (Some(staged), Some(live)) &&
      physical_equal(staged, live) &&
      self.layers is Some(l) {
      l.collect_exits()
    }
    self.accepted_actions = self.staged_actions
    self.accepted_caret = self.staged_caret
    self.accepted = self.accepted + 1
    if self.publish is Some(p) {
      (p.promote)()
    }
    if self.native is Some(h) {
      (h.promote)()
    }
  } else {
    self.scene.drop_frame(frame)
    self.scene.mark_dirty(
      if res is UnsupportedFeature {
        drawn & @engine.dirty_hit
      } else {
        drawn
      },
    )
    self.scene.on_submit_result(res, self.vw, self.vh)
  }
  self.scene.mark_dirty(late)
  // The window shows the tree as it was before `submit` changed it. What was changed waits for the
  // next frame.
  if changed {
    self.scene.mark_mutated()
    self.scene.mark_dirty(@engine.dirty_paint)
  }
  points.on_submit(self, res)
  // A refusal the extension answered by narrowing its packet halts nothing:
  // the narrower packet is owed now, with no input to wake the window.
  let halt = res is UnsupportedFeature && !points.recover_unsupported(self)
  self.halted = halt
  self.refused_hits = halt
  if !(res is Accepted) {
    self.drop_packet()
  }
  if late_hook is Some(_) {
    self.ext = late_hook
  }
  self.submitting = false
  res
}

///|
fn SceneDriver::drop_packet(self : SceneDriver) -> Unit {
  self.staged_ext = None
  self.staged_packet = None
  self.packet_digest_valid = false
}

///|
/// The dirt that an `Accepted` answer takes away.
let packet_dirt : UInt32 = @engine.dirty_paint |
  @engine.dirty_scroll |
  @engine.dirty_hit

///|
/// The writes and the teardown of `submit` take effect first; then the input that arrived meanwhile
/// lands in arrival order against the settled state. Exit completions this answer registered wait
/// for the next external input or frame start, even when that input runs application code that
/// settles.
fn SceneDriver::after_answer(
  self : SceneDriver,
  res : @engine.SubmitResult,
) -> Unit {
  if res is Accepted && self.watch is Some(w) {
    w.refresh()
  }
  self.submit_replay = true
  self.settle(false)
  self.drain_input()
  self.submit_replay = false
  // Revealing the dragged caret can scroll the field under a still pointer.
  // Advance only on the geometry the host just accepted, after any queued Up.
  if res is Accepted &&
    self.pointer is Some({ text: Some(ts), .. }) &&
    ts.edge &&
    self.pointer_at is Some((x, y)) &&
    !self.check_pointer() {
    self.extend_text_selection(ts, x, y)
  }
}

///|
/// The first half of a frame: everything up to the encoded packet.
fn[X : FramePoints] SceneDriver::stage_frame(
  self : SceneDriver,
  viewport_w : Float,
  viewport_h : Float,
  scale : Float,
  clear_color : @nb.Color,
  shaper : &@engine.TextLayoutPort,
  points : X,
) -> Staging {
  let prior_stage = turn_stage(App)
  defer turn_stage(prior_stage) |> ignore
  guard self.has_live_root() else { return Ended(NoRoot) }
  // Direction is outermost: it asks for the edges of source text, which the projection answers.
  let shaper = self.layout_port(
    match self.project_text {
      Some(wrap) => wrap(shaper)
      None => shaper
    },
  )
  self.text_shaper = Some(shaper)
  if self.text_fields > 0 {
    self.input_shaper = Some(shaper)
  }

  self.set_viewport(viewport_w, viewport_h)
  self.scale = scale
  guard self.run_frame_work() else { return Ended(Unchanged) }
  // A hidden window is drawn nothing (I2): commands and streams ran above, and
  // the view settles so it is current when the window is shown.
  if self.occluded {
    self.graph.flush() |> ignore
    return Ended(Unchanged)
  }
  if self.watch is Some(w) && !self.halted {
    w.run_timers()
    guard self.has_live_root() else { return Ended(NoRoot) }
  }
  self.tick_inertia()
  self.effect_runs_in_frame = self.graph.flush()
  self.commit_layers_in_frame()
  points.before_layout(self, shaper)
  // Every shaping step of the frame is one pass, run at most three times: a
  // pass that saw the font epoch move is discarded and shaped again, and one
  // that never holds still leaves the frame on screen and layout owed.
  let shown = self.overlay_revision
  let caret = self.staged_caret
  let early = for attempt = 0; attempt < 3; attempt = attempt + 1 {
    let before = shaper.font_epoch()
    // Another window may have reset the shared font table since this scene
    // last shaped: its shapes are gone even with nothing dirty here.
    if before != self.scene.font_epoch() {
      self.scene.on_submit_result(NeedReshape, self.vw, self.vh)
    }
    self.run_layout(shaper)
    if self.frame_work is Some(work) {
      work.after_layout(self.scene)
    }
    let mut converged = false
    if points.after_layout(self, shaper) {
      converged = true
    }
    if self.watch is Some(w) {
      for pass = 0; w.sync_layout(pass); pass = pass + 1 {
        self.flush_and_layout(shaper)
        converged = true
      }
    }
    for list in self.lists {
      if list.converge() > 0 {
        converged = true
      }
    }
    if converged {
      self.flush_and_layout(shaper)
    }
    // A cursor set before the list had a height scrolls now.
    if self.apply_reveals() {
      self.flush_and_layout(shaper)
    }
    // `settle_focus_scopes` walks the whole tree for the innermost active trap on
    // every call, so a frame that changed no structure, no focus scope and no hit
    // field has nothing for it to find. `dirty_hit` is the honest trigger:
    // `mark_structural_change` sets it for every attach, detach and focus-scope
    // write, including the removal of the focused node itself.
    // How the pass ends short of encoding, `None` when it encodes.
    let mut early : FrameOutcome? = None
    if self.layers is Some(_) {
      if !self.converge_frame(shaper) {
        early = Some(NoRoot)
      }
    } else {
      let focus_relevant = self.staged == 0 ||
        (self.scene.dirty_flags() & (@engine.dirty_view | @engine.dirty_hit)) !=
        0U ||
        self.scene.has_layer_stack()
      if focus_relevant && self.scene.settle_focus_scopes(self.vw, self.vh) {
        self.run_layout(shaper)
      }
      // A focus scope that moved focus moved the IME owner too: the composition
      // it left is discarded, and that edit has to be in this packet.
      if self.sync_ime_owner() {
        self.flush_and_layout(shaper)
      }
    }
    if early is None {
      if self.scroll_hook is Some(h) && (h.sync)(shaper) {
        // That layout put the layers back at the origin. A lost anchor waits for the next settle.
        if self.layers is Some(l) {
          l.place(self.vw, self.vh, shaper, 0) |> ignore
        }
        converged = true
      }
      if self.code is Some(h) {
        (h.stage)(shaper)
      }
      let next_overlay = self.focused_overlay_edit()
      // Like Elm's edit generation, preserve reveal on a batch of edits that
      // returns the caret to its old state. The session detects a new focus owner.
      let revision = next_overlay.map(overlay => {
        (self.ime_session, overlay.revision, overlay.edit.focus)
      })
      let auto_reveal = self.overlay_revision != revision
      // Skip a frame that settled to nothing.
      //
      // `element::Runtime` gets away with testing `dirty_paint | dirty_scroll`
      // alone (`runtime.mbt` §4) because its whole-tree reconcile marks paint for
      // every change it makes. A fine-grained write does not: `set_keymap` moves
      // only `keymap_dirty`, which no public flag reports. So the test here is the
      // conjunction — nothing ran, nothing converged, nothing is dirty — and the
      // encode inputs that carry no dirty bit of their own are compared directly.
      // An action table that moved since it was last staged counts as a change
      // too: a `Graph::batch` that ran the payload effects before this frame
      // leaves no effect run and no dirty bit, only a newer table. Keymap and
      // focus-scope writes mark the scene themselves (`node.mbt`). The first
      // frame never skips, and a halted one skips unless something changed.
      let settled_dirty = self.scene.dirty_flags() & self.restage_mask()
      self.scene.clear_dirty(@engine.dirty_view)
      if self.staged > 0 &&
        self.effect_runs_in_frame == 0 &&
        !(self.layers is Some(l) && l.pending()) &&
        !auto_reveal &&
        self.staged_actions_rev == self.live_actions_rev &&
        !converged &&
        !points.needs_frame(self) &&
        scale == self.last_scale &&
        clear_color == self.last_clear &&
        (
          settled_dirty &
          (
            @engine.dirty_paint |
            @engine.dirty_scroll |
            @engine.dirty_view |
            @engine.dirty_hit
          )
        ) ==
        0U {
        early = Some(Unchanged)
      } else if next_overlay is Some({ text: id, edit, offset, .. }) {
        self.scene.clear_all_text_overlays()
        let style = match self.field_styles {
          Some(styles) if styles.get(pack_id(id)) is Some(s) => s
          _ => @engine.TextOverlayStyle::default()
        }
        let mut caret = self.scene.apply_text_edit_overlay(
          id,
          edit,
          style,
          true,
          auto_reveal,
          self.vw,
          self.vh,
          shaper,
        )
        if auto_reveal {
          caret = self.scene.apply_text_edit_overlay(
            id,
            edit,
            style,
            true,
            false,
            self.vw,
            self.vh,
            shaper,
          )
        }
        self.staged_caret = caret.map(value => {
          let caret_utf16 = value.caret_utf16 + offset - edit.focus
          (self.ime_session, { ..value, caret_utf16, })
        })
        self.overlay_revision = revision
      } else {
        if self.overlay_revision is Some(_) || self.painters is Some(_) {
          self.scene.clear_all_text_overlays()
        }
        self.staged_caret = None
        self.overlay_revision = revision
      }
      turn_stage(Paint) |> ignore
      // The primary overlay owns reveal and IME. Add decorations only after
      // its final post-scroll pass, including diagnostics on unfocused fields.
      if early is None && self.painters is Some(painters) {
        for paint in painters {
          paint(shaper)
        }
      }
    }
    // Effects of this pass may have mounted the window's first text field.
    if self.text_fields > 0 {
      self.input_shaper = Some(shaper)
    }
    if !self.epoch_moved(shaper, before) {
      break early
    }
    // A discarded pass showed nothing: the next one reveals the caret again.
    self.overlay_revision = shown
    self.staged_caret = caret
    if self.code is Some(h) {
      (h.rewind)()
    }
  } nobreak {
    self.scene.mark_dirty(@engine.dirty_layout)
    return Ended(Unchanged)
  }
  if early is Some(outcome) {
    if outcome is Unchanged {
      self.unchanged = self.unchanged + 1
    }
    return Ended(outcome)
  }
  // These read application code (`bind_record_key`), so they run before the packet is made.
  if self.publish is Some(p) {
    (p.stage)()
  }
  turn_stage(Paint) |> ignore
  let ext_packet = try
    points.encode(self, viewport_w, viewport_h, scale, clear_color)
  catch {
    _ => None
  } noraise {
    p => Some(p)
  }
  // `None` when the hook failed; `Some(None)` when it left the frame to the base packet.
  let packet : FixedArray[Byte]? = match ext_packet {
    Some(Some(p)) => Some(p.base)
    Some(None) =>
      Some(self.scene.encode(viewport_w, viewport_h, scale, clear_color)) catch {
        _ => None
      }
    None => None
  }
  self.staged_ext = match ext_packet {
    Some(p) => p
    None => None
  }
  guard packet is Some(bytes) else {
    self.drop_packet()
    return Ended(EncodeFailed)
  }
  self.staged_packet = Some(bytes)
  self.packet_digest_valid = false
  self.last_scale = scale
  self.last_clear = clear_color
  self.stage_actions()
  self.staged = self.staged + 1
  Packet(bytes)
}

///|
/// Drops the input that waits, for a window that closes from inside a callback or a frame. Returns
/// how many events were dropped.
pub fn SceneDriver::discard_pending_input(self : SceneDriver) -> Int32 {
  let n = self.pending_input.length()
  self.pending_input.clear()
  n
}

///|
/// The packet the window has, or answers to now. `None` before the first one, after a refusal and
/// after an encode failure.
pub fn SceneDriver::staged_packet(self : SceneDriver) -> FixedArray[Byte]? {
  self.staged_packet
}

///|
fn fnv1a(bytes : FixedArray[Byte]) -> UInt64 {
  let mut h = 0xcbf29ce484222325UL
  for i = 0; i < bytes.length(); i = i + 1 {
    h = (h ^ bytes[i].to_uint64()) * 0x100000001b3UL
  }
  h
}

///|
/// The only entry an untrusted subtree has.
///
/// Returns the refusals; an empty array means the subtree was admitted into
/// `parent`'s next child region. Every check answers from `spec` alone, so a
/// refused proposal never allocates a slot, and a repeated admit releases the
/// previous proposal's scope — but only after the new one has passed, so a
/// rejected replacement cannot take the live one down with it.
pub fn SceneDriver::admit_proposal(
  self : SceneDriver,
  parent : NodeHandle,
  spec : ProposalSpec,
) -> Array[RejectReason] {
  let reasons : Array[RejectReason] = []
  // Checked before anything is released: a refused replacement must leave the
  // proposal already in place untouched.
  if !self.owns_node(parent) || parent.is_virtual_list() {
    reasons.push(InvalidParent)
  }
  if spec.want_layer {
    reasons.push(LayerRequested)
  }
  if spec.want_modal_inert_floor {
    reasons.push(ModalInertFloorRequested)
  }
  if spec.want_focus_trap {
    reasons.push(FocusTrapRequested)
  }
  if spec.want_root_overflow is Some(of) && !(of is Clip) {
    reasons.push(RootClipCancelled)
  }
  // The container is a node too: a proposal of exactly `budget` rows would
  // otherwise occupy `budget + 1` slots.
  let requested = spec.rows.length() + 1
  if requested > proposal_node_budget {
    reasons.push(NodeBudgetExceeded(requested, proposal_node_budget))
  }
  if reasons.length() > 0 {
    for r in reasons {
      self.rejections.push(r)
    }
    return reasons
  }
  let same_parent = match self.proposal_parent {
    Some(p) => physical_equal(p, parent)
    None => false
  }
  // Releasing the scope detaches the container, and `commit_children` keeps
  // only ids that are still valid, so the region the proposal leaves behind in
  // its old parent needs no separate clear.
  if self.proposal_scope is Some(old) {
    old.dispose()
    self.proposal_scope = None
  }
  if !same_parent || self.proposal_slot < 0 {
    self.proposal_slot = parent.reserve_slot()
    self.proposal_parent = Some(parent)
  }
  let scope = self.root_scope.child()
  self.proposal_scope = Some(scope)
  let container = NodeHandle::box(scope, self.scene, spec.key, layout={
    ..@engine.LayoutStyle::default(),
    direction: Column,
  })
  for i, row in spec.rows {
    let child = NodeHandle::text(
      scope,
      self.scene,
      virtual_list_row_key(spec.key, i),
      row,
      layout=@engine.LayoutStyle::default().with_h(Pt(18.0)),
    )
    container.append(child) |> ignore
  }
  parent.write_slot(self.proposal_slot, [container.id()]) |> ignore
  self.scene.mark_dirty(@engine.dirty_view)
  reasons
}

///|
/// Whether a proposal is currently mounted.
///
/// The scope itself is deliberately NOT exposed: a caller could `dispose()` it
/// and leave its slot in the parent. Release goes through `revoke_proposal`.
pub fn SceneDriver::has_proposal(self : SceneDriver) -> Bool {
  self.proposal_scope is Some(_)
}

///|
/// Unmounts the current proposal. `false` when there is none.
pub fn SceneDriver::revoke_proposal(self : SceneDriver) -> Bool {
  guard self.proposal_scope is Some(scope) else { return false }
  if self.proposal_parent is Some(p) && self.proposal_slot >= 0 {
    p.write_slot(self.proposal_slot, []) |> ignore
  }
  scope.dispose()
  self.proposal_scope = None
  true
}

///|
/// Install once so editors on the same driver share the lifetime of live shapes.
pub fn SceneDriver::enable_virtual_text(self : SceneDriver) -> Unit {
  if self.project_text is None {
    self.project_text = Some(@engine.virtual_text_port())
  }
}

///|
/// Set this on a scene embedded in a larger focus order. Modal scopes
/// still wrap. At the outer boundary apply_tab_in_scope yields to the host.
pub fn SceneDriver::set_tab_exit(self : SceneDriver, enabled : Bool) -> Unit {
  self.tab_exit = enabled
}
