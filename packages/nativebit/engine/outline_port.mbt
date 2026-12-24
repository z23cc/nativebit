///|
/// The outlines of text in the fonts of the system, for pictures that contain text. A host that
/// has none lends no port.
pub(open) trait OutlinePort {
  /// The numbers that `platform/common/nb_outline.h` describes, or none when the text cannot be
  /// laid out. `families` are names split by a line break, and `flags` are those of that file.
  fn outline(
    Self,
    String,
    families~ : String,
    size~ : Double,
    weight~ : Int32,
    flags~ : Int32,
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
