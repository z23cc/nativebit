///|
#borrow(text, families, out)
extern "C" fn nb_host_text_outline(
  text : String,
  len : Int32,
  families : String,
  families_len : Int32,
  size : Double,
  weight : Int32,
  flags : Int32,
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
  size~,
  weight~,
  flags~,
) {
  @engine.read_outline(out => {
    nb_host_text_outline(
      text,
      text.length(),
      families,
      families.length(),
      size,
      weight,
      flags,
      out,
      out.length(),
    )
  })
}
