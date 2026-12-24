///|
/// One edit that a host made of the text it was shown. It means the same from every host.
///
/// A host edits its own copy of the text and does not wait for an answer, so it may have made the
/// edit before it saw what others changed. `number` says on which text: `number >> 20` names the
/// text that was published to it, as `TextMirror::number` does, and the rest counts the edits of
/// its own that it made in that text since. This is the rule for all edits:
///
/// - `range` names characters of that text, with those edits. Each has its own place, and every
///   change since carries it along. What is still there of them goes, wherever it is now, and
///   nothing else does: what others wrote between them stays. An atom goes as a whole.
/// - The text comes where the first of them that is still there is. When none is, or the range is
///   empty, it comes behind the nearest character before the range that is still there, or else
///   before the nearest one after it. So no change of others leaves an edit without a place.
/// - When the text is what is there already, nothing changes but the caret.
/// - Without a range the edit is for the composition, or else for what is selected now. An edit with
///   a range that only gives what this gives in the text of the host is the same: a host that
///   compares its text to say what changed leaves out what the two have in common. The key came
///   after what selected the text that is selected now, only the host's copy is old, so it is for
///   that selection. Any other edit with a range never looks at the selection.
/// - The caret goes behind the text, or into it where a composition says. The text and the caret
///   are one change.
/// - It is dropped when it is of another session, when its number is not greater than that of an
///   edit that was made, and when its range is in a text so old that its places are no longer known.
///   Typed text of another session that has no range and settles no composition is a key that was
///   typed ahead, as right after a Tab: it goes to the field that has the focus now.
/// - `number` is 0 for an edit of a host that does not count, as a browser. It is for the text as
///   it is now.
pub(all) struct HostEdit {
  session : UInt32
  number : UInt64
  /// Start and end, in UTF-16 units.
  range : (Int32, Int32)?
  change : HostChange
}

///|
pub(all) enum HostChange {
  /// Puts in settled text. A composition ends with it.
  Insert(String)
  /// Puts in text that is still composed, and what is selected in it.
  Compose(String, (Int32, Int32))
  /// Ends the composition with the text it has.
  Settle
}

///|
/// What a host is shown of a text: a part of it that holds the selection.
#derive(Eq, Debug)
pub(all) struct TextMirror {
  text : String
  /// Start and end, in UTF-16 units.
  selection : (Int32, Int32)
  marked : (Int32, Int32)?
  /// Names this text to the host. A greater one than before says that something else than the edits
  /// of the host changed what it is shown, and the host takes it over even with edits under way.
  number : UInt64
}

///|
/// The bits of `HostEdit::number` that count the edits of the host.
pub let host_edit_bits : Int32 = 20

///|
/// A field whose text is not one `TextBuffer`. Its owner keeps the text and draws it. The driver
/// gives it the focus, the input method, the keys and the clipboard, as it does for a field of its
/// own.
pub(all) struct TextTarget {
  /// What the host is shown in this session.
  mirror : (UInt32) -> TextMirror
  edit : (HostEdit) -> Unit
  /// What a key does that means something to this field in particular, asked for before `key`. Then
  /// nobody else acts on it, a browser neither, which has to know at once also while the key waits
  /// for a frame. So asking changes nothing.
  chord : (KeyInput) -> (() -> Unit)?
  /// A selector of the platform, or a key that it has none for. Whether the field took it.
  key : (KeyInput) -> Bool
  select_all : () -> Unit
  /// The selected text, for the clipboard, and with `true` it goes. `None` when there is none.
  copy : (Bool) -> Clip?
  /// `true` when the user asks for the text without its formatting. The HTML is "" then.
  paste : (Clip, Bool) -> Unit
  /// What an assistive technology is told. Its `number` is for `replace`.
  read : () -> TextMirror
  /// Puts text in for all of the text that `read` gave with this number, wherever that is now.
  /// `false` when nothing was replaced.
  replace : (String, UInt64) -> Bool
  is_composing : () -> Bool
  /// Whether it can only be read. It has the focus, the keys and the clipboard then, but no input
  /// method, and an assistive technology hears that it takes no value.
  is_read_only : () -> Bool
  /// Ends the composition, with the text it has or as if it had not been.
  finish : (Bool) -> Unit
  /// Another number for each settled value.
  revision : () -> UInt64
  /// `None` while no text node has the caret.
  overlay : () -> TextCaret?
}

///|
/// Where the caret of a field is drawn.
pub(all) struct TextCaret {
  /// A text node with `ctrl_editable_text`, and what is selected in it.
  text : @engine.StableId
  edit : @engine.TextEditState
  /// Where the caret is in the text that the host is shown.
  offset : Int32
  /// Another one for each selection and text.
  revision : Int32
}

///|
/// Makes a node of this window a field whose text `target` keeps. The field goes with the node.
/// `false` when the node is gone or of another window, or while a frame is in flight.
pub fn SceneDriver::adopt_text_target(
  self : SceneDriver,
  node : NodeHandle,
  key : UInt64,
  target : TextTarget,
) -> Bool {
  let scene = self.scene
  guard !self.graph.is_write_gate_closed() && self.owns_node(node) else {
    return false
  }
  scene.set_control_flags(
    node.id(),
    scene.declared_control_flags(node.id()) |
    @engine.ctrl_focusable |
    @engine.ctrl_text_input,
  )
  |> ignore
  self.register_field(node, Doc(target, key))
  true
}

///|
/// The text under the composition of this field changed by something else than the input method: a
/// peer, undo, a command. The field has ended the composition already. The host drops its marked
/// text, and what it still sends for it is of an old session, so nothing of it lands in the new
/// text. Every such change ends here. With `kept` the text that was composed stays, and the app
/// hears of it as of what was typed.
pub fn SceneDriver::composition_ended(
  self : SceneDriver,
  field : @engine.StableId,
  kept~ : Bool,
) -> Unit {
  guard field.is_present() && pack_id(field) == self.ime_owner else { return }
  self.discard_session()
  if kept && self.fields.get(self.ime_owner) is Some(Doc(_, key)) {
    self.outbox.push(TextEdited(key))
  }
}

///|
fn SceneDriver::discard_session(self : SceneDriver) -> Unit {
  self.outbox.push(DiscardIme(self.ime_session))
  self.ime_session = self.ime_session + 1U
}

///|
/// Ends the composition of a field that loses the input method, with the text it has.
fn SceneDriver::keep_composition(self : SceneDriver, field : FieldRef) -> Unit {
  self.edit_field(field, fr => {
    match fr {
      Plain(b, _) => b.unmark() |> ignore
      Doc(t, _) => (t.finish)(true)
      Secret(_, _) => ()
    }
    true
  })
  |> ignore
  self.outbox.push(DiscardIme(self.ime_session))
}

///|
fn SceneDriver::target_edit(
  self : SceneDriver,
  target : TextTarget,
  key : UInt64,
  start : Int32,
  len : Int32,
  change : HostChange,
) -> Bool {
  let (session, number) = self.keys.running
  let edit : HostEdit = {
    session: self.ime_session,
    // Text typed right after a Tab still quotes the session of the field before.
    number: if session == self.ime_session {
      number
    } else {
      0UL
    },
    range: if start >= 0 {
      Some((start, start + len.max(0)))
    } else {
      None
    },
    change,
  }
  self.edit_field(Doc(target, key), _ => {
    (target.edit)(edit)
    true
  })
}

///|
/// Whether the field with the focus has a meaning of its own for a key. A host asks for one that
/// waits in the queue. The answer is for the focus as it is now.
pub fn SceneDriver::has_key_meaning(self : SceneDriver, ev : KeyInput) -> Bool {
  self.focused_field() is Some(Doc(t, _)) && (t.chord)(ev) is Some(_)
}

///|
fn SceneDriver::target_chord(
  self : SceneDriver,
  target : TextTarget,
  key : UInt64,
  ev : KeyInput,
  origin : KeyOrigin,
) -> Bool {
  let chord = @engine.normalize_chord(ev.key_code, ev.mods, ev.chars)
  let primary = (c : Char) => chord == @engine.chord_char(self.primary_mod, c)
  let cut = primary('x')
  if primary('a') {
    (target.select_all)()
    true
  } else if cut || primary('c') {
    self.edit_field(Doc(target, key), _ => {
      if (target.copy)(cut) is Some(clip) {
        self.write_clipboard(origin, clip)
      }
      true
    })
  } else if primary('v') || self.is_bare_paste(chord) {
    if self.clipboard_reader is Some(read) {
      let bare = self.is_bare_paste(chord)
      let clip = self.pasted(origin, read, rich=!bare)
      if !clip.is_empty() {
        self.apply_paste(clip, bare) |> ignore
      }
    }
    true
  } else {
    // A selector was asked for before.
    ev.selector == 0U &&
    self.edit_field(Doc(target, key), _ => (target.key)(ev))
  }
}

///|
/// The parts of a key for a field that keeps its text itself. Windows says in one key what settles
/// and what is composed next, `InsertText` with all of the new text and then a mark over the end of
/// it. What is composed was never settled, so it comes in with the mark.
fn settled_apart(
  interps : Array[@engine.KeyInterp],
) -> Array[@engine.KeyInterp] {
  guard interps
    is [
      InsertText(start, len, text),
      SetMarkedText(mark, mark_len, sel_start, sel_len, composed, clauses),
    ] &&
    start >= 0 &&
    mark >= 0 else {
    return interps
  }
  let a = (mark - start).clamp(min=0, max=text.length())
  let b = (mark + mark_len - start).clamp(min=a, max=text.length())
  guard a < b else { return interps }
  let settled = "\{text[:a]}\{text[b:]}"
  let mark = @engine.KeyInterp::SetMarkedText(
    mark,
    mark_len - (b - a),
    sel_start,
    sel_len,
    composed,
    clauses,
  )
  if len == 0 && settled.is_empty() {
    [mark]
  } else {
    [InsertText(start, len, settled), mark]
  }
}
