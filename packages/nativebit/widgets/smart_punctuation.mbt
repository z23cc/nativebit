///|
/// The smart quotes of a locale: German low-high, French angle, otherwise
/// curly (Chinese and Japanese included).
fn Locale::smart_quotes(self : Locale) -> @signal.SmartQuotes {
  match self.language {
    "de" =>
      @signal.SmartQuotes::new("„", "“", "‚", "‘")
    "fr" =>
      @signal.SmartQuotes::new("«", "»", "‹", "›")
    _ => @signal.SmartQuotes::english()
  }
}

///|
/// Turn smart punctuation on for `buffer` in this Ui's locale (English
/// quotes without one). Typed characters only; see
/// `TextBuffer::set_smart_punctuation`. Do not call it for code or secret
/// fields. For the rich editor, call it on the editor's text buffers
/// where the app keeps them; a `CodeEditor` is code, so leave it off.
pub fn Ui::enable_smart_punctuation(
  self : Ui,
  buffer : @signal.TextBuffer,
) -> Unit {
  let quotes = match self.locale_now() {
    Some(locale) => locale.smart_quotes()
    None => @signal.SmartQuotes::english()
  }
  buffer.set_smart_punctuation(Some(quotes))
}

///|
/// `Ui::text_input` with smart punctuation in this Ui's locale.
pub fn Ui::smart_text_input(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  buffer : @signal.TextBuffer,
  label~ : String = "",
  show_label~ : Bool = true,
  error~ : () -> String = no_error,
  enabled~ : () -> Bool = always,
  on_submit? : (String) -> Unit,
  show_clear~ : Bool = false,
  width~ : Float = 260.0,
  input_h~ : Float = 34.0,
  layout~ : (@engine.LayoutStyle) -> @engine.LayoutStyle = identity_layout,
) -> @signal.NodeHandle {
  self.enable_smart_punctuation(buffer)
  self.text_input(
    sc,
    parent,
    key,
    buffer,
    label~,
    show_label~,
    error~,
    enabled~,
    on_submit?,
    show_clear~,
    width~,
    input_h~,
    layout~,
  )
}
