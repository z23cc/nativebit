///|
#derive(Eq, Debug)
pub(all) enum CursorShape {
  Block
  Underline
  Bar
}

///|
pub struct Modes {
  alternate_scroll : Bool
  application_cursor : Bool
  bracketed_paste : Bool
  focus : Bool
  mouse : Int32
  sgr_mouse : Bool
  shape : CursorShape
  blink : Bool
}

///|
let initial_modes : Modes = {
  alternate_scroll: true,
  application_cursor: false,
  bracketed_paste: false,
  focus: false,
  mouse: 0,
  sgr_mouse: false,
  shape: Block,
  blink: true,
}

///|
pub fn Terminal::modes(self : Terminal) -> Modes {
  self.modes
}

///|
pub fn Terminal::title(self : Terminal) -> String {
  self.title
}

///|
pub fn Terminal::size(self : Terminal) -> (Int32, Int32) {
  (self.rows, self.columns)
}

///|
pub fn Terminal::alternate(self : Terminal) -> Bool {
  self.main is Some(_)
}

///|
/// Only fixed device/status answers and the grid's own cursor coordinates.
pub fn Terminal::take_replies(self : Terminal) -> Bytes {
  let bytes = @utf8.encode(self.replies)
  self.replies = ""
  bytes
}

///|
fn Terminal::mode(self : Terminal, param : Int32, on : Bool) -> Unit {
  let m = self.modes
  match param {
    1 => self.modes = { ..m, application_cursor: on, }
    7 => {
      self.autowrap = on
      self.wrap = false
    }
    12 => self.modes = { ..m, blink: on, }
    47 | 1047 => self.switch_screen(on)
    25 => self.visible = on
    1000 | 1002 | 1003 =>
      self.modes = { ..m, mouse: if on { param } else { 0 }, }
    1004 => self.modes = { ..m, focus: on, }
    1006 => self.modes = { ..m, sgr_mouse: on, }
    1007 => self.modes = { ..m, alternate_scroll: on, }
    1049 =>
      if !on && !self.alternate() {
        self.restore_cursor()
      } else {
        self.switch_screen(on)
      }
    2004 => self.modes = { ..m, bracketed_paste: on, }
    _ => ()
  }
}

///|
/// Alternate output never enters the main history ring. The saved grid
/// continues to resize, without notifying observers mid-switch.
fn Terminal::switch_screen(self : Terminal, on : Bool) -> Unit {
  if on == self.alternate() {
    return
  }
  if on {
    self.main = Some({ ..self, main: None, })
    self.grid = Array::makei(self.rows, _ => {
      Array::make(self.columns, blank(default_style))
    })
    self.top = 0
    self.count = 0
    self.first = (1UL << 42) + self.tick
    self.cache = Array::make(self.rows, None)
    self.versions = Array::make(self.rows, self.tick)
    self.margin = 0
    self.bottom = self.rows - 1
    self.wrap = false
  } else {
    let t = self.main.unwrap()
    self.grid = t.grid
    self.top = t.top
    self.count = t.count
    self.first = t.first
    self.used = t.used
    self.history_head = t.history_head
    self.cache = t.cache
    self.versions = t.versions
    self.margin = t.margin
    self.bottom = t.bottom
    self.style = t.style
    self.graphics = t.graphics
    self.autowrap = t.autowrap
    self.place_cursor(t.row, t.col)
    self.wrap = t.wrap
    self.main = None
  }
  self.save_cursor()
  self.tick += 1UL
}

///|
fn Terminal::osc(self : Terminal, bytes : Bytes) -> Unit {
  let text = @utf8.decode_lossy(bytes)
  for c in text {
    if c.to_int() < 32 || (c.to_int() >= 127 && c.to_int() <= 159) {
      return
    }
  }
  if text.has_prefix("0;") || text.has_prefix("2;") {
    let title = StringBuilder()
    for c in text[2:].iter().take(256) {
      title.write_char(c)
    }
    self.title = title.to_string()
  } else if text.has_prefix("8;") && text[2:].find(";") is Some(i) {
    let uri = text[i + 3:].to_owned()
    self.style = {
      ..self.style,
      link: if uri.is_empty() {
        None
      } else {
        Some(uri)
      },
    }
  }
}
