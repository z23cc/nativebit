///|
/// How a host key event is read before it reaches the driver (Elm's L0 and
/// edit-sequence rules).

///|
/// Whether a key may reach the driver at all: the window must have key focus,
/// and a host edit the driver already took (same IME session, an edit
/// sequence at or below the highest it applied or queued) is a repeat.
fn SignalHost::admits_key(
  self : SignalHost,
  session : UInt32,
  seq : UInt64,
) -> Bool {
  guard self.window_focused else { return false }
  seq == 0UL ||
  !((session == self.confirmed_session && seq <= self.confirmed_seq) ||
  (session == self.queued_session && seq <= self.queued_seq))
}

///|
/// The characters a key with no interpretation carries. A window that
/// interprets keys for a field stamps them with the IME session and sends
/// what they type as `InsertText`, so its unmodified characters only name a
/// chord. A key it did not interpret (no session: a secret field, or one
/// typed before the window learned of the field) types them.
fn key_chars(session : UInt32, chars : String, mods : UInt32) -> String {
  if session == 0U || (mods & (@engine.mod_ctrl | @engine.mod_meta)) != 0U {
    chars
  } else {
    ""
  }
}
