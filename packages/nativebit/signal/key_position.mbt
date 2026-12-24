///|
/// W3C KeyboardEvent.code, independent of the current keyboard layout.
pub fn KeyInput::code(self : KeyInput) -> String {
  if self.key_code < positions.length().reinterpret_as_uint() {
    let name = positions[self.key_code.reinterpret_as_int()]
    if !name.is_empty() {
      return name
    }
  }
  "Unidentified"
}

///|
/// Unmodified layout text, empty when the host reports none.
pub fn KeyInput::logical(self : KeyInput) -> String {
  self.chars
}

///|
/// Pass the returned key number to chord_key for a position binding.
pub fn key_position(code : String) -> UInt32? {
  if !code.is_empty() {
    for i, name in positions {
      if name == code {
        return Some(i.reinterpret_as_uint())
      }
    }
  }
  None
}

///|
fn KeyInput::match_binding(self : KeyInput, take : (UInt32) -> Bool) -> Bool {
  let c = @engine.normalize_chord(self.key_code, self.mods, self.chars)
  if c == 0U {
    return false
  }
  if take(c) {
    return true
  }
  if (c & 0xF0U) != @engine.chord_tag_char << 4 {
    return false
  }
  if self.key_code >= 18U && self.key_code <= 29U {
    let fallback = @engine.latin_chord(self.key_code, self.mods)
    if fallback != 0U && c != fallback && take(fallback) {
      return true
    }
  }
  take(@engine.chord_key(self.mods, self.key_code))
}
