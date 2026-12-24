///|
/// The outlines of text in the fonts of the system, for pictures that contain text. A host that
/// has none lends no port.
pub(open) trait OutlinePort {
  /// The outlines of one line in the numbers that `platform/common/nb_outline.h` describes, or none
  /// when it cannot be laid out. `families` and `spans` are those of that file.
  fn outline(
    Self,
    String,
    families~ : String,
    spans~ : FixedArray[Double],
    rtl~ : Bool,
  ) -> FixedArray[Double]
}

///|
/// The answer of a host function that writes into a buffer when all of it fits, and always
/// answers how many numbers there are.
pub fn read_outline(
  write : (FixedArray[Double]) -> Int32,
) -> FixedArray[Double] {
  for size = 4096 {
    let out = FixedArray::make(size, 0.0)
    let need = write(out)
    if need <= size {
      break if need > 0 { out } else { [] }
    }
    continue need
  }
}
