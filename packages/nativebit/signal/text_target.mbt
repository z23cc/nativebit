///|
/// One edit that a host made of the text it was shown. It means the same from every host.
///
/// A host edits its own copy of the text and does not wait for an answer, so it may have made the
/// edit before it saw what others changed. `number` says on which text: `number >> 20` names the
/// text that was published to it, as `TextMirror::number` does, and the rest counts the edits of
/// its own that it made in that text since. This is the rule for all edits:
///
/// - `range` is a place in that text, with those edits. The edit goes to where that place is now:
///   every change since moves it, as it moves a caret.
/// - Without a range the edit is for the composition, or else for what is selected now. An edit with
///   a range that only gives what this gives in the text of the host is the same: a host that
///   compares its text to say what changed leaves out what the two have in common.
/// - The caret goes behind the text, or into it where a composition says.
/// - When the selection had moved and text of the host went to it, the places before and after that
///   text are apart. A range over both is none, and an edit that would only delete it is dropped.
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
  /// What the host is shown in this session. `None` asks without telling a host.
  mirror : (UInt32?) -> TextMirror
  edit : (HostEdit) -> Unit
  /// A selector or a chord. Whether the field took it.
  key : (KeyInput) -> Bool
  select_all : () -> Unit
  /// The selected text, for the clipboard, and with `true` it goes. `None` when there is none.
  copy : (Bool) -> String?
  paste : (String) -> Unit
  /// Puts text in for all of what `mirror` shows, as an assistive technology asks.
  replace : (String) -> Unit
  is_composing : () -> Bool
  /// Ends the composition, with the text it has or as if it had not been.
  finish : (Bool) -> Unit
  /// Another number for each settled value.
  revision : () -> UInt64
  /// The text node with the caret, what is selected in it, and a number that changes with them.
  overlay : () -> (@engine.StableId, @engine.TextEditState, Int32)?
}

///|
/// Makes a node a field whose text `target` keeps. The field goes with the node.
pub fn SceneDriver::adopt_text_target(
  self : SceneDriver,
  node : NodeHandle,
  key : UInt64,
  target : TextTarget,
) -> Unit {
  self.scene.set_control_flags(
    node.id(),
    @engine.ctrl_focusable | @engine.ctrl_text_input,
  )
  |> ignore
  self.register_field(node, Doc(target, key))
}

///|
/// The text under the composition of this field changed by something else than the input method: a
/// peer, undo, a command. The field has ended the composition already. The host drops its marked
/// text, and what it still sends for it is of an old session, so nothing of it lands in the new
/// text. Every such change ends here.
pub fn SceneDriver::composition_ended(
  self : SceneDriver,
  field : @engine.StableId,
) -> Unit {
  if field.is_present() && pack_id(field) == self.ime_owner {
    self.discard_session()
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
      if (target.copy)(cut) is Some(text) {
        self.write_clipboard(origin, text)
      }
      true
    })
  } else if primary('v') {
    if self.clipboard_reader is Some(read) {
      let text = self.paste_text(origin, read)
      if !text.is_empty() {
        self.apply_paste(text) |> ignore
      }
    }
    true
  } else {
    self.edit_field(Doc(target, key), _ => (target.key)(ev))
  }
}
