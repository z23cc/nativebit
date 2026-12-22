///|
/// A window or control's shortcut. The command can be a palette id or a typed
/// application message. Its label and the chord always use the same modifier.
#derive(Eq, Debug)
pub(all) struct Shortcut[A] {
  chord : UInt32
  command : A
  label : String
}

///|
/// A printable ASCII shortcut for the host's Ctrl or Command modifier.
/// Unsupported characters and modifiers do not create a binding.
pub fn[A] Shortcut::primary(
  primary_mod : UInt32,
  key : Char,
  command : A,
  shift~ : Bool = false,
) -> Shortcut[A]? {
  guard primary_mod == @engine.mod_ctrl || primary_mod == @engine.mod_meta else {
    return None
  }
  let mods = if shift { primary_mod | @engine.mod_shift } else { primary_mod }
  let chord = @engine.chord_char(mods, key)
  guard chord != 0U else { return None }
  let key = key.to_ascii_uppercase()
  let label = if primary_mod == @engine.mod_ctrl {
    if shift {
      "Ctrl+Shift+\{key}"
    } else {
      "Ctrl+\{key}"
    }
  } else if shift {
    "⇧⌘\{key}"
  } else {
    "⌘\{key}"
  }
  Some({ chord, command, label, })
}

///|
/// Pass the result to the existing focus-scoped key handler on the owning node.
pub fn[A] Shortcut::bind(
  self : Shortcut[A],
  send : (A) -> Unit,
) -> (UInt32, () -> Unit) {
  (self.chord, () => send(self.command))
}

///|
/// The first binding for this command in the given scope, or no hint.
pub fn[A : Eq] shortcut_label(
  shortcuts : Array[Shortcut[A]],
  command : A,
) -> String {
  for shortcut in shortcuts {
    if shortcut.command == command {
      return shortcut.label
    }
  }
  ""
}
