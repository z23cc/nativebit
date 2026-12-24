///|
fn Ui::inline_arrow(
  self : Ui,
  sc : @signal.Scope,
  ahead : Bool,
  vertical : Bool,
) -> UInt32 {
  if ahead != (!vertical && self.driver.direction(sc) is Rtl) {
    @engine.vk_right
  } else {
    @engine.vk_left
  }
}

///|
fn Ui::inline_delta(self : Ui, sc : @signal.Scope, distance : Float) -> Float {
  if self.driver.direction(sc) is Rtl {
    -distance
  } else {
    distance
  }
}

///|
/// Keep visual isolates out of values read by assistive technology or copied from fields.
fn ltr_literal(text : String) -> String {
  "\u{2066}\{text}\u{2069}"
}

///|
fn inline_literals(text : String) -> String {
  let out = StringBuilder()
  let prefixes = [
    "⌥", "⇧", "⌃", "Cmd+", "Alt+", "Shift+", "https://", "http://", "www.",
    "/", "~/", "./", "../", "`",
  ]
  let digit = (c : UInt16) => c >= "0"[0] && c <= "9"[0]
  let mut start = 0
  while start < text.length() {
    let mut end = start
    if text[start] == "`"[0] {
      end += 1
      while end < text.length() && text[end] != "\n"[0] {
        end += 1
        if text[end - 1] == "`"[0] {
          break
        }
      }
    } else {
      while end < text.length() && text[end] > " "[0] && text[end] != "`"[0] {
        end += 1
      }
    }
    let token = text[start:end]
    let version = token.length() > 1 &&
      token.contains(".") &&
      (digit(token[0]) || (token.has_prefix("v") && digit(token[1])))
    if version ||
      token.contains("⌘") ||
      token.contains("Ctrl+") ||
      token.contains(":\\") ||
      prefixes.iter().any(s => token.has_prefix(s)) {
      out.write_string(ltr_literal(token.to_owned()))
    } else {
      out.write_string(token.to_owned())
    }
    start = end
    while end < text.length() && text[end] <= " "[0] {
      end += 1
    }
    out.write_string(text[start:end].to_owned())
    start = end
  }
  out.to_string()
}

///|
fn Ui::display_literals(
  self : Ui,
  sc : @signal.Scope,
  text : () -> String,
) -> () -> String {
  () => {
    if self.driver.direction(sc) is Rtl {
      inline_literals(text())
    } else {
      text()
    }
  }
}
