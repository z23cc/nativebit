///|
#borrow(text, out)
extern "C" fn replacement(
  text : String,
  n : Int32,
  out : Bytes,
  capacity : Int32,
) -> Int32 = "nb_mac_replacement"

///|
/// Use macOS text shortcuts for this buffer only. Call on the UI thread.
pub fn text_replacements(
  field : @signal.TextBuffer,
  lookup? : (String) -> String?,
) -> Unit {
  let find = lookup.unwrap_or_else(() => {
    let out = Bytes::make(16384, 0)
    word => {
      let n = replacement(word, word.length(), out, out.length())
      if n > 0 {
        Some(@utf8.decode_lossy(out[:n]))
      } else {
        None
      }
    }
  })
  field.set_replacements(Some(find))
}
