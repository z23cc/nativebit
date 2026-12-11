///|
/// Thin stateless Keymap chord parser, macOS display formatter, and scope binder
/// (`docs/phase2-batch2-spec.md` §2.5 D2). Zero closures in data structs.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct Shortcut {
  chord : UInt32
  command : UInt32
  label : String
}

///|
fn ascii_lower_str(s : String) -> String {
  let sb = StringBuilder()
  for i = 0; i < s.length(); i = i + 1 {
    let cu = s.code_unit_at(i).to_int()
    if cu >= 65 && cu <= 90 {
      sb.write_char((cu + 32).unsafe_to_char())
    } else {
      sb.write_char(cu.unsafe_to_char())
    }
  }
  sb.to_string()
}

///|
fn trim_ascii_spaces(s : String) -> String {
  let mut lo = 0
  let mut hi = s.length()
  while lo < hi &&
        (s.code_unit_at(lo).to_int() == 32 || s.code_unit_at(lo).to_int() == 9) {
    lo = lo + 1
  }
  while hi > lo &&
        (
          s.code_unit_at(hi - 1).to_int() == 32 ||
          s.code_unit_at(hi - 1).to_int() == 9
        ) {
    hi = hi - 1
  }
  s.unsafe_substring(start=lo, end=hi)
}

///|
/// Parse a human-readable shortcut specification (e.g. `"meta+k"`, `"ctrl+shift+p"`,
/// `"meta+shift+."`, `"meta+shift+>"`, `"esc"`, `"return"`, `"space"`) into an
/// `@engine.normalize_chord` `UInt32`.
///
/// Accepts both primary layout base keys with Shift (e.g. `"cmd+shift+."` produced by macOS
/// `charactersByApplyingModifiers:` stripping Shift) and shifted fallback glyphs (e.g.
/// `"cmd+shift+>"`).
///
/// Rejects (`None`):
/// - Empty / malformed strings, unknown or duplicate modifiers;
/// - `"tab"` (reserved for L4 focus traversal);
/// - Non-ASCII or control characters.
pub fn parse_chord(spec : String) -> UInt32? {
  parse_chord_with_primary(spec, @engine.mod_meta)
}

///|
/// Parse a normalized chord string resolving `"mod"` / `"primary"` against the
/// host-declared `primary_mod` (`@engine.mod_meta` on macOS, `@engine.mod_ctrl` on Windows).
pub fn parse_chord_with_primary(spec : String, primary_mod : UInt32) -> UInt32? {
  let trimmed = trim_ascii_spaces(spec)
  if trimmed.length() == 0 {
    return None
  }
  // Split on '+' while preserving a trailing literal '+' token if written as "meta++".
  let parts : Array[String] = []
  let mut start = 0
  let len = trimmed.length()
  let mut i = 0
  while i < len {
    if trimmed.code_unit_at(i).to_int() == 43 {
      if i == start && i == len - 1 {
        parts.push("+")
        start = len
        break
      }
      parts.push(trim_ascii_spaces(trimmed.unsafe_substring(start~, end=i)))
      start = i + 1
      if start == len {
        return None
      }
      if start == len - 1 && trimmed.code_unit_at(start).to_int() == 43 {
        parts.push("+")
        start = len
        break
      }
    }
    i = i + 1
  }
  if start < len {
    parts.push(trim_ascii_spaces(trimmed.unsafe_substring(start~, end=len)))
  }
  if parts.is_empty() {
    return None
  }

  let mut mods = 0U
  let key_idx = parts.length() - 1
  for pi = 0; pi < key_idx; pi = pi + 1 {
    let tok = ascii_lower_str(parts[pi])
    let bit = match tok {
      "shift" => @engine.mod_shift
      "ctrl" | "control" => @engine.mod_ctrl
      "alt" | "opt" | "option" => @engine.mod_alt
      "meta" | "cmd" | "command" => @engine.mod_meta
      "mod" | "primary" =>
        if primary_mod == @engine.mod_ctrl || primary_mod == @engine.mod_meta {
          primary_mod
        } else {
          @engine.mod_meta
        }
      _ => return None
    }
    if (mods & bit) != 0U {
      return None
    }
    mods = mods | bit
  }

  let raw_key = parts[key_idx]
  if raw_key.length() == 0 {
    return None
  }
  let key_low = ascii_lower_str(raw_key)
  let chord = match key_low {
    "tab" => return None
    "return" | "enter" => @engine.chord_key(mods, @engine.vk_return)
    "space" => @engine.chord_key(mods, @engine.vk_space)
    "backspace" | "delete" => @engine.chord_key(mods, @engine.vk_backspace)
    "esc" | "escape" => @engine.chord_key(mods, @engine.vk_escape)
    "fwddelete" | "forwarddelete" =>
      @engine.chord_key(mods, @engine.vk_forward_delete)
    "left" => @engine.chord_key(mods, @engine.vk_left)
    "right" => @engine.chord_key(mods, @engine.vk_right)
    "down" => @engine.chord_key(mods, @engine.vk_down)
    "up" => @engine.chord_key(mods, @engine.vk_up)
    "home" => @engine.chord_key(mods, @engine.vk_home)
    "end" => @engine.chord_key(mods, @engine.vk_end)
    "pageup" => @engine.chord_key(mods, @engine.vk_page_up)
    "pagedown" => @engine.chord_key(mods, @engine.vk_page_down)
    "f1" => @engine.chord_key(mods, @engine.vk_f1)
    "f2" => @engine.chord_key(mods, @engine.vk_f2)
    "f3" => @engine.chord_key(mods, @engine.vk_f3)
    "f4" => @engine.chord_key(mods, @engine.vk_f4)
    "f5" => @engine.chord_key(mods, @engine.vk_f5)
    "f6" => @engine.chord_key(mods, @engine.vk_f6)
    "f7" => @engine.chord_key(mods, @engine.vk_f7)
    "f8" => @engine.chord_key(mods, @engine.vk_f8)
    "f9" => @engine.chord_key(mods, @engine.vk_f9)
    "f10" => @engine.chord_key(mods, @engine.vk_f10)
    "f11" => @engine.chord_key(mods, @engine.vk_f11)
    "f12" => @engine.chord_key(mods, @engine.vk_f12)
    "plus" => @engine.chord_char(mods, '+')
    _ => {
      if raw_key.length() != 1 {
        return None
      }
      let cu = raw_key.code_unit_at(0).to_int()
      if cu < 0x21 || cu > 0x7E {
        return None
      }
      @engine.chord_char(mods, cu.unsafe_to_char())
    }
  }
  if chord == 0U {
    None
  } else {
    Some(chord)
  }
}

///|
/// Format a normalized chord `UInt32` in canonical macOS modifier order (`⌃⌥⇧⌘` + key).
pub fn format_chord(chord : UInt32) -> String {
  if chord == 0U {
    return ""
  }
  let mods = chord & 0xFU
  let tag = (chord >> 4) & 0xFU
  let payload = chord >> 8
  let sb = StringBuilder()
  if (mods & @engine.mod_ctrl) != 0U {
    sb.write_char('⌃')
  }
  if (mods & @engine.mod_alt) != 0U {
    sb.write_char('⌥')
  }
  if (mods & @engine.mod_shift) != 0U {
    sb.write_char('⇧')
  }
  if (mods & @engine.mod_meta) != 0U {
    sb.write_char('⌘')
  }
  if tag == @engine.chord_tag_char {
    let cp = payload.reinterpret_as_int()
    if cp >= 97 && cp <= 122 {
      sb.write_char((cp - 32).unsafe_to_char())
    } else if cp >= 0x21 && cp <= 0x7E {
      sb.write_char(cp.unsafe_to_char())
    }
  } else if tag == @engine.chord_tag_key {
    let name = if payload == @engine.vk_return ||
      payload == @engine.vk_keypad_enter {
      "↩"
    } else if payload == @engine.vk_tab {
      "⇥"
    } else if payload == @engine.vk_space {
      "␣"
    } else if payload == @engine.vk_backspace {
      "⌫"
    } else if payload == @engine.vk_escape {
      "⎋"
    } else if payload == @engine.vk_home {
      "↖"
    } else if payload == @engine.vk_page_up {
      "⇞"
    } else if payload == @engine.vk_forward_delete {
      "⌦"
    } else if payload == @engine.vk_end {
      "↘"
    } else if payload == @engine.vk_page_down {
      "⇟"
    } else if payload == @engine.vk_left {
      "←"
    } else if payload == @engine.vk_right {
      "→"
    } else if payload == @engine.vk_down {
      "↓"
    } else if payload == @engine.vk_up {
      "↑"
    } else if payload == @engine.vk_f1 {
      "F1"
    } else if payload == @engine.vk_f2 {
      "F2"
    } else if payload == @engine.vk_f3 {
      "F3"
    } else if payload == @engine.vk_f4 {
      "F4"
    } else if payload == @engine.vk_f5 {
      "F5"
    } else if payload == @engine.vk_f6 {
      "F6"
    } else if payload == @engine.vk_f7 {
      "F7"
    } else if payload == @engine.vk_f8 {
      "F8"
    } else if payload == @engine.vk_f9 {
      "F9"
    } else if payload == @engine.vk_f10 {
      "F10"
    } else if payload == @engine.vk_f11 {
      "F11"
    } else if payload == @engine.vk_f12 {
      "F12"
    } else {
      "Key(\{payload})"
    }
    sb.write_string(name)
  }
  sb.to_string()
}

///|
/// Construct a `Shortcut` entry from a chord string (returns `None` on invalid chord).
pub fn shortcut(
  spec : String,
  command : UInt32,
  label~ : String = "",
) -> Shortcut? {
  match parse_chord(spec) {
    Some(chord) =>
      Some({
        chord,
        command,
        label: if label.length() > 0 {
          label
        } else {
          format_chord(chord)
        },
      })
    None => None
  }
}

///|
/// Mount a table of `Shortcut`s onto an `Element` scope via `Element::keymap`.
pub fn[Msg] bind_shortcuts(
  el : @element.Element[Msg],
  shortcuts : Array[Shortcut],
  on_command : (UInt32) -> Msg,
) -> @element.Element[Msg] {
  let pairs : Array[(UInt32, UInt32)] = Array(capacity=shortcuts.length())
  for sc in shortcuts {
    if sc.chord != 0U {
      pairs.push((sc.chord, sc.command))
    }
  }
  el.keymap(pairs, on_command)
}
