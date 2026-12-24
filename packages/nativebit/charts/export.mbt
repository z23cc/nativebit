///|
fn escape_xml(text : String) -> String {
  let out = StringBuilder()
  for c in text {
    match c {
      '&' => out.write_string("&amp;")
      '<' => out.write_string("&lt;")
      '>' => out.write_string("&gt;")
      '"' => out.write_string("&quot;")
      '\'' => out.write_string("&apos;")
      _ if c >= ' ' && c != '\u{FFFF}' && c != '\u{FFFE}' => out.write_char(c)
      _ => out.write_char(' ')
    }
  }
  out.to_string()
}

///|
/// Serialize the retained paths without flattening curves. Captions stay editable.
pub fn Frame::svg(self : Frame, family~ : String = "system-ui") -> String {
  let out = StringBuilder()
  let add = (s : String) => out.write_string(s)
  let (w, h) = self.size
  add(
    "<svg xmlns='http://www.w3.org/2000/svg' width='\{w}' height='\{h}' viewBox='0 0 \{w} \{h}'>",
  )
  if self.clip {
    let b = self.box
    let id = "plot-\{w}-\{h}-\{b.x}-\{b.y}-\{b.w}-\{b.h}"
    add(
      "<defs><clipPath id='\{id}'><rect x='\{b.x}' y='\{b.y}' width='\{b.w}' height='\{b.h}'/></clipPath></defs><g clip-path='url(#\{id})'>",
    )
  }
  let paint = (attr : String, c : @nb.Color) => {
    "\{attr}='rgb(\{c.r()},\{c.g()},\{c.b()})' opacity='\{c.a().to_double()/255}'"
  }
  let xy = (p : @vector.Point) => "\{p.x} \{p.y}"
  for s in self.shapes {
    if s.width > 0 {
      let pen = paint("stroke", s.ink)
      add("<path fill='none' \{pen} stroke-width='\{s.width}'")
    } else {
      add("<path " + paint("fill", s.ink))
    }
    if s.even {
      add(" fill-rule='evenodd'")
    }
    add(" d='")
    s.path.visit(
      p => add("M\{xy(p)}"),
      p => add("L\{xy(p)}"),
      (a, b, c) => add("C\{xy(a)} \{xy(b)} \{xy(c)}"),
      () => add("Z"),
    )
    add("'/>")
  }
  if self.clip {
    add("</g>")
  }
  for l in self.labels {
    let color = paint("fill", l.ink.unwrap_or(self.text_color))
    add(
      "<text x='\{l.x}' y='\{l.y+12}' font-family='\{escape_xml(family)}' font-size='11' \{color} xml:space='preserve'>\{escape_xml(l.text)}</text>",
    )
  }
  add("</svg>")
  out.to_string()
}

///|
pub fn Frame::png(
  self : Frame,
  cache : @vector.TextCache,
  family~ : String = "system-ui",
  scale~ : Double = 1,
) -> Bytes raise {
  let (w, h) = self.size
  guard scale > 0 && finite(scale) && w * scale <= 16384 && h * scale <= 16384 else {
    fail("invalid chart pixel dimensions")
  }
  let bitmap = @vector.Bitmap::new(
    (w * scale).ceil().to_int(),
    (h * scale).ceil().to_int(),
  )
  let c = @vector.Canvas::new(bitmap, scale~)
  self.draw(c)
  for l in self.labels {
    c.text(
      cache.measure(l.text, size=11, family~),
      l.x,
      l.y + 12,
      Solid(l.ink.unwrap_or(self.text_color)),
    )
  }
  bitmap.png()
}
