///|
/// What a copy puts on the clipboard, or a paste takes from it.
#derive(Eq, Debug)
pub(all) struct Clip {
  text : String
  /// The same with its formatting, as HTML. "" for none. What a paste brings can be from anywhere.
  html : String
}

///|
/// The longest HTML that a paste takes, in UTF-16 units. A host asks for the length before it copies
/// anything, and gives only the text when there is more.
pub let max_clip_html : Int32 = 2000000

///|
pub fn Clip::text(text : String) -> Clip {
  { text, html: "", }
}

///|
fn Clip::is_empty(self : Clip) -> Bool {
  self.text.is_empty() && self.html.is_empty()
}

///|
fn Clip::within_limit(self : Clip) -> Clip {
  if self.html.length() > max_clip_html {
    Clip::text(self.text)
  } else {
    self
  }
}

///|
/// Primary-mod `V` with Shift, a paste of the text alone. Only a field that keeps its text itself
/// has it. For any other one it is the app's to bind.
fn SceneDriver::is_bare_paste(self : SceneDriver, chord : UInt32) -> Bool {
  chord == @engine.chord_char(self.primary_mod | @engine.mod_shift, 'v')
}

///|
/// The clipboard of the host now. A field of plain text costs no read of HTML.
fn SceneDriver::read_clip(self : SceneDriver, read : () -> String) -> Clip {
  let html = match self.clipboard_html {
    Some(read) if self.has_doc_field() => read()
    _ => ""
  }
  Clip::{ text: read(), html, }.within_limit()
}

///|
fn SceneDriver::has_doc_field(self : SceneDriver) -> Bool {
  self.fields.values().any(field => field is Doc(_, _))
}
