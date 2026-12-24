///|
#borrow(text, families, spans, out)
extern "C" fn nb_host_text_outline(
  text : String,
  len : Int32,
  families : String,
  families_len : Int32,
  spans : FixedArray[Double],
  spans_len : Int32,
  rtl : Bool,
  out : FixedArray[Double],
  capacity : Int32,
) -> Int32 = "nb_host_text_outline"

///|
/// Outlines from CoreText. It needs no window.
pub(all) struct MacosOutlinePort {}

///|
pub impl @engine.OutlinePort for MacosOutlinePort with fn outline(
  _,
  text,
  families~,
  spans~,
  rtl~,
) {
  @engine.read_outline(out => {
    nb_host_text_outline(
      text,
      text.length(),
      families,
      families.length(),
      spans,
      spans.length(),
      rtl,
      out,
      out.length(),
    )
  })
}
