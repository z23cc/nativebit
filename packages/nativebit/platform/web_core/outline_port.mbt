///|
fn host_text_outline(
  text : String,
  families : String,
  spans : String,
  rtl : Bool,
) -> String = "host" "text_outline"

///|
/// The outlines of one line for text in SVG pictures, traced by the page's `text_outlines.mjs`: an
/// app that hands this to `with_surfaces` needs `connectOutlines` in its `setup` (`docs/images.md`).
/// What it takes and answers is described in `platform/common/nb_outline.h`.
pub fn web_outlines(
  text : String,
  families : String,
  spans : FixedArray[Double],
  rtl : Bool,
) -> FixedArray[Double] {
  let words = spans.map(v => Float::from_double(v).reinterpret_as_uint())
  let answer = host_text_outline(
    text,
    families,
    pack_words(Array::from_fixed_array(words)),
    rtl,
  )
  FixedArray::makei(answer.length() / 2, i => {
    packed_f32(answer, i * 4).to_double()
  })
}
