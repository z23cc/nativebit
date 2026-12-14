///|
fn Terminal::sgr(self : Terminal, params : Array[Int32]) -> Unit {
  for index = 0; index < params.length(); {
    let code = params[index]
    let style = self.style
    self.style = match code {
      0 => default_style
      1 => { ..style, bold: true, }
      4 => { ..style, underline: true, }
      7 => { ..style, inverse: true, }
      22 => { ..style, bold: false, }
      24 => { ..style, underline: false, }
      27 => { ..style, inverse: false, }
      30..<=37 => { ..style, foreground: Indexed(code - 30), }
      39 => { ..style, foreground: Default, }
      40..<=47 => { ..style, background: Indexed(code - 40), }
      49 => { ..style, background: Default, }
      90..<=97 => { ..style, foreground: Indexed(code - 82), }
      100..<=107 => { ..style, background: Indexed(code - 92), }
      38 | 48 => {
        let (color, next) = extended_color(params, index + 1)
        if color is Some(color) {
          self.style = if code == 38 {
            { ..style, foreground: color, }
          } else {
            { ..style, background: color, }
          }
        }
        continue next
      }
      _ => style
    }
    continue index + 1
  }
}

///|
fn extended_color(params : Array[Int32], index : Int32) -> (Color?, Int32) {
  let len = params.length()
  if index >= len {
    return (None, len)
  }
  match params[index] {
    5 if index + 1 < len => {
      let color = params[index + 1]
      (if color <= 255 { Some(Indexed(color)) } else { None }, index + 2)
    }
    2 if index + 3 < len => {
      let r = params[index + 1]
      let g = params[index + 2]
      let b = params[index + 3]
      (
        if r <= 255 && g <= 255 && b <= 255 {
          Some(Rgb(r, g, b))
        } else {
          None
        },
        index + 4,
      )
    }
    _ => (None, len)
  }
}
