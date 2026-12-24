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
/// The outlines of one line in the fonts of the system, from CoreText or DirectWrite. What it takes
/// and answers is described in `platform/common/nb_outline.h`. It needs no window.
pub fn system_outlines(
  text : String,
  families : String,
  spans : FixedArray[Double],
  rtl : Bool,
) -> FixedArray[Double] {
  let (len, names, numbers) = (text.length(), families.length(), spans.length())
  read_outlines((out, size) => {
    nb_host_text_outline(
      text, len, families, names, spans, numbers, rtl, out, size,
    )
  })
}

///|
pub fn read_outlines(
  fill : (FixedArray[Double], Int32) -> Int32,
) -> FixedArray[Double] {
  for size = 4096 {
    let out = FixedArray::make(size, 0.0)
    let need = fill(out, size)
    if need <= size {
      break if need > 0 { out } else { [] }
    }
    continue need
  }
}
