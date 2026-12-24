///|
fn Effect::name(self : Effect, v : F) -> String {
  if v.is_node() {
    let at = v.place(self.base)
    if self.ops[at] is { code: Input, a, .. } {
      return match a.0.to_int() {
        -1 => "x"
        -2 => "y"
        -3 => "i[17].z"
        i => "i[\{i / 4}][\{i % 4}]"
      }
    }
    return "v\{at}"
  }
  let text = v.0.to_string()
  let end = if text.iter().any(c => c is ('.' | 'e')) { "" } else { ".0" }
  "(\{text}\{end})"
}

///|
/// The functions of `run.mbt` for the GPU. Everything here means the same in all three languages.
let source_head =
  #|float hash(float a, float b) {
  #|uint h = (uint(int(floor(clamp(a, -1.0e9, 1.0e9)))) * 0x9E3779B1u) ^ (uint(int(floor(clamp(b, -1.0e9, 1.0e9)))) * 0x85EBCA77u);
  #|h = (h ^ (h >> 15)) * 0x2C1B3C6Du;
  #|h = (h ^ (h >> 12)) * 0x297A2D39u;
  #|h = h ^ (h >> 15);
  #|return float(h >> 8) / 16777216.0;
  #|}
  #|float quot(float a, float b) {
  #|return abs(b) < 1.0e-12 ? 0.0 : clamp(a / b, -1.0e12, 1.0e12);
  #|}
  #|float angle(float a, float b) {
  #|return a == 0.0 ? (b < 0.0 ? 3.1415927 : 0.0) : atan2(a, b);
  #|}
  #|float4 shade(SHADE_INPUTS float x, float y) {
  #|

///|
fn Effect::print(self : Effect) -> String {
  let out = StringBuilder()
  if self.pictures != 0 {
    out.write_string(picture_head)
  }
  out.write_string(source_head)
  for at, op in self.ops {
    let a = self.name(op.a)
    let b = self.name(op.b)
    let value = match op.code {
      Add => "\{a} + \{b}"
      Sub => "\{a} - \{b}"
      Mul => "\{a} * \{b}"
      Div => "\{a} / \{b}"
      Quot => "quot(\{a}, \{b})"
      Min => "min(\{a}, \{b})"
      Max => "max(\{a}, \{b})"
      Floor => "floor(\{a})"
      Fract => "\{a} - floor(\{a})"
      Abs => "abs(\{a})"
      Sqrt => "sqrt(\{a})"
      Sin => "sin(\{a})"
      Cos => "cos(\{a})"
      Exp => "exp(\{a})"
      Log => "log(\{a})"
      Atan2 => "angle(\{a}, \{b})"
      Below => "\{a} < \{b} ? 1.0 : 0.0"
      Pick => "\{a} != 0.0 ? \{b} : \{self.name(op.c)}"
      Hash => "hash(\{a}, \{b})"
      Sample(s, k) => {
        let unit = s.unit()
        let n = at - k
        if k == 0 {
          let valid = if unit == 2 { " * i[17].w" } else { "" }
          out.write_string(
            "float4 c\{n}=tap(IMAGE_ARG(tex\{unit}) \{a}, \{b})\{valid};\n",
          )
        }
        "c\{n}[\{k}]"
      }
      Input => continue
    }
    out.write_string("float v\{at} = \{value};\n")
  }
  let { r, g, b, a, } = self.out
  out.write_string(
    "return float4(\{self.name(r)}, \{self.name(g)}, \{self.name(b)}, \{self.name(a)});\n}\n",
  )
  out.to_string()
}
