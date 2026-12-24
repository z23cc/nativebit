///|
#derive(Eq, Debug)
pub enum FontAccessError {
  Unsupported
  Denied
  Unavailable
}

///|
/// Family to pass to the shaper, then localized display name.
pub type FontNames = Result[Array[(String, String)], FontAccessError]

///|
pub fn decode_font_names(data : String) -> FontNames {
  match data {
    "-" => Err(Unsupported)
    "!" => Err(Denied)
    "" => Err(Unavailable)
    _ => {
      let names = []
      for line in data.split("\n") {
        if line.split_once("\t") is Some((name, label)) && !name.is_empty() {
          names.push((name.to_owned(), label.to_owned()))
        }
      }
      names.sort_by((a, b) => a.1.compare(b.1))
      Ok(names)
    }
  }
}
