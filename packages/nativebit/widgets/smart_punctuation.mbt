///|
/// The smart quotes of a locale: German low-high, French angle, otherwise
/// curly (Chinese and Japanese included).
fn Locale::smart_quotes(self : Locale) -> @signal.SmartQuotes {
  match self.language {
    "de" => @signal.SmartQuotes::new("„", "“", "‚", "‘")
    "fr" =>
      @signal.SmartQuotes::new(
        "«\u{202F}", "\u{202F}»", "‹\u{202F}", "\u{202F}›",
      )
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
