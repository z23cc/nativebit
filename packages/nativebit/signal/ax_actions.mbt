///|
/// What assistive technology may ask of a node, and the one check every request passes.
///
/// An AX packet offers actions on nodes. When the window takes it (`SceneDriver::ax_published`),
/// the driver keeps that offer: for each node what it was bound to and what it could do. A request
/// names the revision its client held, picks up the node's offer as it arrives, and carries it
/// through the input queue. It runs only if the node still has that binding and can still do what
/// is asked, whatever the kind of action. `SceneDriver::ax_abilities` decides what a node can do,
/// both for the flags of the packet and for the node as it is now.

///|
/// The record and the action the accepted frame showed on a node.
#derive(Eq)
priv struct AxBinding {
  /// The key `bind_record_key` read.
  record : UInt64?
  action : ActionEntry?
}

///|
priv struct AxOffer {
  mut doc : AxText?
  // An opt-in inline publisher has no external AxText document.
  mut inline_value : String?
  // The accepted edit may authorize a follow-up selection, never a second write.
  mut selection_value : String?
  binding : AxBinding
  /// One bit per request kind, `1 << kind`.
  can : UInt32
  /// The first revision of the unbroken run in which the node had this binding.
  since : UInt32
  /// The text of a `TextTarget` (`TextMirror::number`), and the first revision that had it.
  text : (UInt64, UInt32)
}

///|
/// The offers of one AX packet, by engine-packed id.
priv struct AxOffers {
  serial : Int32
  statuses : Array[(AxNote, String, Int32)]
  rev : UInt32
  /// The role the packet's version carries for a declared one.
  nodes : Map[UInt64, AxOffer]
}

///|
fn AxOffers::none() -> AxOffers {
  { rev: 0U, nodes: Map([]), serial: 0, statuses: [], }
}

///|
/// An AX request on its way to its node.
priv struct AxRequest {
  span : (Int32, Int32)?
  kind : Int32
  id : UInt64
  offer : AxOffer
  /// The text of a SetValue.
  value : String
  /// The target of a SetRange, `0.0` to `1.0`.
  position : Float?
}

///|
const AX_PRESS : Int32 = 1

///|
const AX_FOCUS : Int32 = 2

///|
const AX_SET_VALUE : Int32 = 3

///|
const AX_EXPAND : Int32 = 4

///|
const AX_COLLAPSE : Int32 = 5

///|
const AX_INCREMENT : Int32 = 6

///|
const AX_DECREMENT : Int32 = 7

///|
const AX_SET_RANGE : Int32 = 8

///|
fn ax_can(abilities : UInt32, kind : Int32) -> Bool {
  kind >= AX_PRESS && kind <= 10 && ((abilities >> kind) & 1U) != 0U
}

///|
/// The packet last encoded with `encode_ax_publish_packet_v7` becomes the one an AX request is
/// held against. Call it when the window took that packet; a refused or throttled one leaves the
/// previous offers in force, because the client still holds the previous tree.
pub fn SceneDriver::ax_published(self : SceneDriver) -> Unit {
  self.ax_acked = self.ax_staged
  for change in self.ax_acked.statuses {
    let (note, text, serial) = change
    note.announced = text
    note.serial = serial
  }
  self.ax_acked.statuses.clear()
}

///|
fn SceneDriver::ax_binding(
  self : SceneDriver,
  id : @engine.StableId,
) -> AxBinding {
  {
    record: match self.publish {
      Some(p) => (p.key)(id)
      None => None
    },
    action: self.accepted_actions.get(pack_id(id)),
  }
}

///|
/// The role `set_ax_role` declared for the node, as its handlers bear it out: a tree item no
/// `on_ax_expand` answers for is a leaf.
fn SceneDriver::ax_declared(self : SceneDriver, id : UInt64) -> AxRole? {
  self.ax_role_for_note(id, self.ax_notes.get(id))
}

///|
fn SceneDriver::ax_role_for_note(
  self : SceneDriver,
  id : UInt64,
  note : AxNote?,
) -> AxRole? {
  match note {
    Some({ role: Some(TreeItem(item)), .. }) if item.expanded is Some(_) &&
      !(self.native is Some(h) && h.expand.contains(pack_id(engine_unpack(id)))) =>
      Some(TreeItem({ ..item, expanded: None, }))
    Some(n) => n.role
    None => None
  }
}

///|
/// What a node declared as `role` can do, one bit per request kind. `click` is whether a press
/// has a handler or a host action. Focus is not among them: `focus_node` decides it.
fn SceneDriver::ax_abilities(
  self : SceneDriver,
  id : @engine.StableId,
  role : AxRole?,
  enabled : Bool,
  click : Bool,
) -> UInt32 {
  let wire = role
  if !enabled || (wire is Some(r) && r.is_passive()) {
    return 0U
  }
  let k = pack_id(id)
  let (expand, step, range) = match self.native {
    Some(h) => (h.expand.contains(k), h.step.contains(k), h.range.contains(k))
    None => (false, false, false)
  }
  let mut can = 0U
  // Either handler of a disclosure answers for both.
  let opens = role is Some(Disclosure(_) | RequiredDisclosure) &&
    (expand || click)
  if (click && !(wire is Some(Slider(_) | SpinButton(_) | Tree))) || opens {
    can = can | (1U << AX_PRESS)
  }
  let newer = role is Some(r) && r.code() > 24U
  if opens ||
    (expand && (!newer || role is Some(TreeItem({ expanded: Some(_), .. })))) {
    can = can | (1U << AX_EXPAND) | (1U << AX_COLLAPSE)
  }
  if self.fields.get(k) is Some(field) &&
    !(field is Doc(t, _) && (t.is_read_only)()) &&
    (!(wire is Some(r) && r.code() > 24U) || wire is Some(SpinButton(_))) {
    can = can | (1U << AX_SET_VALUE)
    if field is Plain(_, _) {
      can = can | (1U << 9) | (1U << 10)
    }
  }
  if role is Some(Slider(_) | SpinButton(_)) {
    if step {
      can = can | (1U << AX_INCREMENT) | (1U << AX_DECREMENT)
    }
    if range {
      can = can | (1U << AX_SET_RANGE)
    }
  }
  can
}

///|
/// Keeps what the packet stamped `rev` offers until the window answers for it.
fn SceneDriver::stage_ax_offers(
  self : SceneDriver,
  rev : UInt32,
  nodes : Array[AxRec],
  baseline : Bool,
) -> Unit {
  let offers : Map[UInt64, AxOffer] = Map([])
  // Commit text and the serial only on acknowledgement. Hidden notes retain their history.
  let mut serial = self.ax_acked.serial
  let statuses = []
  if baseline {
    // A new client must not hear old serials when a modal later uncovers a status.
    for _, note in self.ax_notes {
      if note.serial != 0 {
        statuses.push((note, note.announced, 0))
      }
    }
  }
  for node in nodes {
    if node.role is Status && self.ax_notes.get(node.packed_id) is Some(note) {
      let mut stamp = note.serial
      if baseline || note.announced != node.label {
        stamp = 0
        if !baseline && !node.label.is_empty() {
          serial = if serial == 2147483647 { 1 } else { serial + 1 }
          stamp = serial
        }
        statuses.push((note, node.label, stamp))
      }
      node.row_count = stamp
    }
    let binding = self.ax_binding(engine_unpack(node.packed_id))
    let old = self.ax_acked.nodes.get(node.packed_id)
    let since = match old {
      Some(old) if old.binding == binding => old.since
      _ => rev
    }
    let text = if self.fields.get(pack_id(engine_unpack(node.packed_id)))
      is Some(Doc(t, _)) {
      (t.read)().number
    } else {
      0UL
    }
    let text = match old {
      Some(old) if old.text.0 == text => old.text
      _ => (text, rev)
    }
    offers[node.packed_id] = {
      binding,
      can: node.can,
      since,
      text,
      doc: None,
      inline_value: None,
      selection_value: None,
    }
  }
  self.ax_staged = { rev, nodes: offers, serial, statuses, }
}

///|
/// The offer a client that held revision `rev` saw on `id`: `None` when the window's tree has no
/// such node, or the node was bound to something else then. To set a value the text has to be the
/// one it saw as well.
fn SceneDriver::ax_offer(
  self : SceneDriver,
  id : UInt64,
  rev : UInt32,
  sets_value~ : Bool,
) -> AxOffer? {
  guard self.ax_acked.nodes.get(id) is Some(offer) else { return None }
  // Ages, because revisions wrap.
  let age = (r : UInt32) => (self.ax_acked.rev - r) & NBAX_REV_MASK
  if rev == 0U ||
    (
      age(rev) <= age(offer.since) &&
      (!sets_value || age(rev) <= age(offer.text.1))
    ) {
    Some(offer)
  } else {
    None
  }
}

///|
/// An assistive-technology request on the node with scene key `node_key`:
/// `1` press, `2` focus, `3` set value, `4` expand, `5` collapse, `6` increment, `7` decrement,
/// `8` set range, to `position`.
/// The key is resolved to the node now, so a request that waits behind other input keeps the
/// node it named. Only a node of the tree the window last took may be named, for something that
/// tree offered, and nothing in a hidden subtree answers. `rev` is the revision of the tree the
/// client held, `0` for the last one the window took.
pub fn SceneDriver::push_ax_action(
  self : SceneDriver,
  kind : Int32,
  node_key : UInt64,
  value~ : String = "",
  position? : Float,
  rev~ : UInt32 = 0U,
) -> Bool {
  let id = self.scene.find_by_key(node_key)
  guard id.is_present() else { return false }
  self.push_ax_action_packed(kind, engine_pack(id), value~, position?, rev~)
}

///|
/// `push_ax_action` for a node named the way an NBAX packet names it: by its
/// `packed_id`, the engine's `(gen << 32) | idx`. This is what a native AX
/// bridge hands back. A stale generation names no node.
/// With immediate, reject busy input instead of acknowledging a queued action.
pub fn SceneDriver::push_ax_action_packed(
  self : SceneDriver,
  kind : Int32,
  packed_id : UInt64,
  value~ : String = "",
  position? : Float,
  span? : (Int32, Int32),
  rev~ : UInt32 = 0U,
  immediate~ : Bool = false,
) -> Bool {
  guard !immediate || self.can_apply_now() else { return false }
  guard self.ax_offer(packed_id, rev, sets_value=kind == AX_SET_VALUE)
    is Some(offer) else {
    return false
  }
  if (
      kind is (9 | 10) ||
      (kind == AX_SET_VALUE && offer.inline_value is Some(_))
    ) &&
    rev != self.ax_acked.rev {
    return false
  }
  let request : AxRequest = {
    kind,
    id: packed_id,
    offer,
    value,
    position,
    span,
  }
  guard self.begin_consume(Ax(request)) else { return !immediate }
  let result = self.apply_ax(request)
  self.end_consume()
  result
}

///|
/// Whether `request` still means what its client saw: the node is there, takes input, shows the
/// same record and action, and can do what is asked.
fn SceneDriver::ax_stands(self : SceneDriver, request : AxRequest) -> Bool {
  let id = engine_unpack(request.id)
  guard id.is_present() &&
    self.scene.is_valid(id) &&
    !self.is_hidden(id) &&
    self.layer_ok(id) &&
    !self.scene.ax_live_is_hidden(id, p => {
      self.ax_notes.get(p) is Some({ ax_hidden: true, .. })
    }) &&
    self.ax_binding(id) == request.offer.binding else {
    return false
  }
  if self.ax_notes.get(request.id) is Some({ named: Some(live), .. }) &&
    !self.graph.untrack(live) {
    return false
  }
  request.kind == AX_FOCUS ||
  (
    ax_can(request.offer.can, request.kind) &&
    ax_can(
      self.ax_abilities(
        id,
        self.ax_declared(request.id),
        !self.control_disabled(id),
        self.ax_clicks(id),
      ),
      request.kind,
    )
  )
}

///|
/// Whether a press on `id` has something to run now.
fn SceneDriver::ax_clicks(self : SceneDriver, id : @engine.StableId) -> Bool {
  (self.native is Some(h) && (h.can_click)(id)) ||
  self.accepted_entry(id) is Some(_)
}

///|
fn SceneDriver::apply_ax(self : SceneDriver, request : AxRequest) -> Bool {
  guard self.ax_stands(request) else { return false }
  let id = engine_unpack(request.id)
  if request.kind == AX_SET_VALUE && request.offer.inline_value is Some(value) {
    guard self.fields.get(pack_id(id)) is Some(Plain(b, _)) &&
      b.state.text == value else {
      return false
    }
  }
  if self.trace is Some(t) {
    (t.node)(Ax, id)
  }
  // The request acts on the record its published frame showed (rule G2).
  self.input_record = request.offer.binding.record
  let ok = match (request.kind, self.native) {
    (AX_PRESS, _) => self.ax_press(id)
    (AX_FOCUS, _) => self.focus_node(id)
    (9 | 10, _) => self.ax_move_text(id, request)
    (AX_SET_VALUE, _) => {
      let applied = self.ax_set_value(id, request.value, request.offer.text.0)
      // A following selection may arrive before the next throttled publication.
      if applied &&
        request.offer.inline_value is Some(_) &&
        self.fields.get(pack_id(id)) is Some(Plain(b, _)) &&
        b.state.text == request.value {
        request.offer.selection_value = Some(request.value)
      }
      applied
    }
    (AX_EXPAND, _) => self.ax_expand(id, true)
    (AX_COLLAPSE, _) => self.ax_expand(id, false)
    (AX_INCREMENT, Some(h)) => (h.run_step)(id, 1)
    (AX_DECREMENT, Some(h)) => (h.run_step)(id, -1)
    (AX_SET_RANGE, Some(h)) if request.position is Some(to) &&
      to >= 0.0 &&
      to <= 1.0 => (h.run_range)(id, to)
    _ => false
  }
  self.input_record = None
  // Press and Expand may move focus too: the blur watch must see every move, so a later Tab
  // leaving the control is a change it reports.
  if self.focus_hook is Some(h) {
    h.sync_focus()
  }
  ok
}

///|
fn SceneDriver::ax_press(self : SceneDriver, id : @engine.StableId) -> Bool {
  match self.ax_declared(engine_pack(id)) {
    Some(Disclosure(open)) if !self.ax_clicks(id) => self.ax_expand(id, !open)
    // Opening a combo box from assistive technology puts focus on it first, in the same step.
    Some(ComboBox(false)) => self.ax_click(id, true)
    _ => self.ax_click(id, false)
  }
}

///|
fn SceneDriver::ax_click(
  self : SceneDriver,
  id : @engine.StableId,
  focus : Bool,
) -> Bool {
  if self.native is Some(h) && (h.can_click)(id) {
    let before = () => if focus { self.focus_node(id) |> ignore }
    return (h.run_click)(id, Some(before))
  }
  match self.accepted_entry(id) {
    Some(e) => {
      self.invoke(e, id)
      true
    }
    None => false
  }
}

///|
/// Expand and collapse name the state they want; the handler makes asking for the state a control
/// is in a no-op. A disclosure that only has a click is pressed when its state differs.
fn SceneDriver::ax_expand(
  self : SceneDriver,
  id : @engine.StableId,
  open : Bool,
) -> Bool {
  if self.native is Some(h) && h.expand.contains(pack_id(id)) {
    return (h.run_expand)(id, open, () => {
      if open {
        self.focus_node(id) |> ignore
      }
    })
  }
  match self.ax_declared(engine_pack(id)) {
    Some(Disclosure(now)) => now == open || self.ax_click(id, open)
    _ => false
  }
}

///|
fn SceneDriver::ax_set_value(
  self : SceneDriver,
  id : @engine.StableId,
  value : String,
  text : UInt64,
) -> Bool {
  guard self.fields.get(pack_id(id)) is Some(f) else { return false }
  self.intend(AxSetValue)
  self.edit_field(f, fr => {
    match fr {
      Plain(b, _) => {
        // The value lands under any live composition: the host must
        // drop it and compose afresh.
        self.invalidate_composition(b)
        b.replace_from_input(value)
      }
      Secret(s, _) => {
        s.replace_from_input(value)
        true
      }
      Doc(t, _) => (t.replace)(value, text)
    }
  })
}

///|
/// Page the host's designated viewport only while the published layout still stands.
pub fn SceneDriver::try_ax_scroll(
  self : SceneDriver,
  rev : UInt32,
  id : @engine.StableId,
  forward : Bool,
) -> Bool {
  guard rev != 0U &&
    rev == self.ax_acked.rev &&
    self.can_apply_now() &&
    self.graph.pending_effects() == 0 &&
    !self.scene.is_mutated_since_accept() &&
    self.scene.accepted_node(id) is Some(shown) &&
    shown.visible_rect() is Some(rect) &&
    self.scene.scroll_offset_d(id) is Some((x, y)) &&
    self.layer_ok(id) else {
    return false
  }
  let page = rect.h.to_double() * 0.9
  let changed = self.scene.apply_scroll_request(
    id,
    x,
    if forward {
      y + page
    } else {
      y - page
    },
  )
  if changed {
    self.wake()
  }
  changed
}
