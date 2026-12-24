///|
fn named_shape(name : String) -> Shape? {
  Some(
    match name {
      "rect" | "process" | "rectangle" | "proc" => Rect
      "rounded" | "event" => Round
      "stadium" | "pill" | "terminal" => Stadium
      "circle" | "circ" => Circle
      "diam" | "diamond" | "decision" | "question" => Diamond
      "hex" | "hexagon" | "prepare" => Hexagon
      "subproc"
      | "fr-rect"
      | "framed-rectangle"
      | "subprocess"
      | "subroutine" => Subroutine
      "db" | "cyl" | "database" | "cylinder" => Cylinder
      "odd" => Flag
      "lean-r" | "lean-right" | "in-out" => Slanted(0.2, 0, 0.2, 0)
      "lean-l" | "lean-left" | "out-in" => Slanted(0, 0.2, 0, 0.2)
      "trap-b" | "priority" | "trapezoid" | "trapezoid-bottom" =>
        Slanted(0.2, 0.2, 0, 0)
      "trap-t" | "manual" | "inv-trapezoid" | "trapezoid-top" =>
        Slanted(0, 0, 0.2, 0.2)
      "data-store" | "datastore" => Outline("store")
      "double-circle" | "dbl-circ" => Outline("double")
      "card" | "notch-rect" | "notched-rectangle" => Outline("card")
      "lin-rect"
      | "lined-rectangle"
      | "lined-process"
      | "lin-proc"
      | "shaded-process" => Outline("lined")
      "comment" | "brace-l" | "brace" => Outline("brace")
      "doc" | "document" => Outline("doc")
      "delay" | "half-rounded-rectangle" => Outline("delay")
      "das" | "horizontal-cylinder" | "h-cyl" => Outline("das")
      "disk" | "lin-cyl" | "lined-cylinder" => Outline("disk")
      "display" | "curv-trap" | "curved-trapezoid" => Outline("display")
      "div-rect" | "div-proc" | "divided-rectangle" | "divided-process" =>
        Outline("div")
      "extract" | "tri" | "triangle" => Outline("tri")
      "internal-storage" | "window-pane" | "win-pane" => Outline("pane")
      "lin-doc" | "lined-document" => Outline("lin-doc")
      "loop-limit" | "notch-pent" | "notched-pentagon" => Outline("pent")
      "manual-file" | "flip-tri" | "flipped-triangle" => Outline("flip")
      "manual-input" | "sloped-rectangle" | "sl-rect" => Outline("slope")
      "docs" | "documents" | "st-doc" | "stacked-document" => Outline("docs")
      "st-rect" | "processes" | "procs" | "stacked-rectangle" =>
        Outline("stack")
      "flag" | "paper-tape" => Outline("tape")
      "bow-rect" | "stored-data" | "bow-tie-rectangle" => Outline("bow")
      "tag-doc" | "tagged-document" => Outline("tag-doc")
      "tag-rect" | "tagged-rectangle" | "tag-proc" | "tagged-process" =>
        Outline("tag")
      "text" | "brace-r" | "braces" => Outline(name)
      "start" | "sm-circ" | "small-circle" => Symbol("start", 16, 16, false)
      "stop" | "framed-circle" | "fr-circ" => Symbol("stop", 22, 22, false)
      "junction" | "f-circ" | "filled-circle" =>
        Symbol("junction", 10, 10, false)
      "cross-circ" | "summary" | "crossed-circle" =>
        Symbol("cross", 32, 32, false)
      "fork" | "join" => Symbol("fork", 70, 7, false)
      "bolt" | "com-link" | "lightning-bolt" => Symbol("bolt", 24, 34, false)
      "hourglass" | "collate" => Symbol("hourglass", 32, 32, false)
      _ => return None
    },
  )
}

///|
fn Reader::attributes(self : Reader, node : Node) -> Unit raise Refused {
  let values : Map[String, String] = Map([])
  let mut shape = None
  let space = () => self.run(c => is_blank(c) || c == '\n') |> ignore
  for ;; {
    space()
    let key = self.id()
    guard !values.contains(key) &&
      key
      is ("shape"
      | "label"
      | "icon"
      | "img"
      | "form"
      | "pos"
      | "h"
      | "w"
      | "constraint") else {
      raise Refused
    }
    space()
    guard self.take(":") else { raise Refused }
    space()
    let quoted = self.take("\"")
    let at = self.at
    let value = if quoted {
      let text = self.run(c => c != '"')
      guard self.take("\"") else { raise Refused }
      text
    } else {
      self.run(c => !(c is (',' | '}' | '{' | '"'))).trim().to_owned()
    }
    guard value != "" && value.length() <= max_label else { raise Refused }
    if key == "shape" {
      shape = named_shape(value)
      if shape is None {
        self.at = at
        raise Refused
      }
    }
    values[key] = value
    space()
    if self.take("}") {
      break
    }
    guard self.take(",") else { raise Refused }
  }
  if values.get("label") is Some(text) {
    node.label = clean(text)
  }
  if shape is Some(s) {
    guard values.length() == (if values.contains("label") { 2 } else { 1 }) else {
      raise Refused
    }
    node.shape = s
    return
  }
  let name = match (values.get("icon"), values.get("img")) {
    (Some("fa:user"), None) if values.get("form") is Some("square") => "user"
    (None, Some(_)) if !values.contains("form") => "image"
    _ => raise Refused
  }
  guard values.get("constraint").unwrap_or("off") is ("on" | "off") else {
    raise Refused
  }
  let dimension = (key : String, fallback : Double) => {
    guard values.get(key) is Some(str) else { return fallback }
    let mut n = 0
    for c in str {
      guard c.is_ascii_digit() && n < 1024 else { return 0.0 }
      n = n * 10 + c.to_int() - 48
    }
    n.to_double()
  }
  let h = dimension("h", 48)
  let w = dimension("w", h)
  let pos = values.get("pos").unwrap_or("b")
  guard w > 0 && h > 0 && w <= 1024 && h <= 1024 && pos is ("t" | "b") else {
    raise Refused
  }
  node.shape = Symbol(name, w, h, pos == "t")
}

///|
fn flow_label(text : String) -> String {
  guard text.contains("fa-") else { return text }
  let r : Reader = { text: text.to_array(), at: 0, }
  let out = StringBuilder()
  while r.at < r.text.length() {
    let word = r.run(c => {
      c.is_ascii_alphabetic() || c.is_ascii_digit() || c is ('-' | ':' | '_')
    })
    if word == "" {
      out.write_char(r.peek())
      r.at += 1
    } else {
      out.write_string(
        match word {
          "fa:fa-twitter" => "🐦"
          "fa:fa-ban" => "⊘"
          "fa:fa-spinner" => "⟳"
          "fa:fa-camera-retro" => "📷"
          "fab:fa-truck-bold" => "🚚"
          _ => word
        },
      )
    }
  }
  out.to_string()
}

///|
fn symbol(
  name : String,
  b : Box,
  color : @nb.Color,
  out : Array[@engine.Stroke],
) -> Unit {
  let { x, y, w, h, } = b
  let (u, v, m, n) = (x + w, y + h, x + w / 2, y + h / 2)
  let line = (a, b, c, d) => {
    out.push(@engine.Stroke::line(a, b, c, d, width=1, color~))
  }
  let dot = (a, b, size) => {
    out.push(@engine.Stroke::line(a, b, a, b, width=size, color~).round_ends())
  }
  match name {
    "fork" => out.push(@engine.Stroke::line(x, n, u, n, width=h, color~))
    "hourglass" => {
      line(x, y, u, y)
      line(u, y, x, v)
      line(x, v, u, v)
      line(u, v, x, y)
    }
    "bolt" => {
      line(u - 4, y, x, n + 3)
      line(x, n + 3, m + 1, n + 3)
      line(m + 1, n + 3, x + 4, v)
      line(x + 4, v, u, n - 3)
      line(u, n - 3, m - 1, n - 3)
      line(m - 1, n - 3, u - 4, y)
    }
    "user" | "image" => {
      out.append(rounded(b, 0, color))
      if name == "user" {
        dot(m, y + h * 0.32, h.min(w) * 0.32)
        out.push(
          @engine.Stroke::curve(
            x + w * 0.2,
            y + h * 0.8,
            x + w * 0.2,
            n,
            u - w * 0.2,
            n,
            u - w * 0.2,
            y + h * 0.8,
            width=3,
            color~,
          ),
        )
      } else {
        dot(x + w * 0.75, y + h * 0.28, h.min(w) * 0.15)
        line(x, n + h * 0.2, x + w * 0.32, y + h * 0.34)
        line(x + w * 0.32, y + h * 0.34, m, n + h * 0.06)
        line(m, n + h * 0.06, x + w * 0.64, n)
        line(x + w * 0.64, n, u, y + h * 0.8)
      }
    }
    "cross" => {
      out.append(rounded(b, h / 2, color))
      let k = h * 0.354
      line(m - k, n - k, m + k, n + k)
      line(m + k, n - k, m - k, n + k)
    }
    "stop" => {
      out.append(rounded(b, h / 2, color))
      dot(m, n, h - 7)
    }
    _ => dot(m, n, h)
  }
}

///|
fn outline(
  name : String,
  b : Box,
  color : @nb.Color,
  out : Array[@engine.Stroke],
) -> Unit {
  let { x, y, w, h, } = b
  let (u, v, m, n) = (x + w, y + h, x + w / 2, y + h / 2)
  let line = (a, b, c, d) => {
    out.push(@engine.Stroke::line(a, b, c, d, width=1, color~).round_ends())
  }
  let arc = (a, b, c, d, e, f, g, h) => {
    out.push(@engine.Stroke::curve(a, b, c, d, e, f, g, h, width=1, color~))
  }
  let poly = (points : Array[(Double, Double)]) => {
    for i, p in points {
      let q = points[(i + 1) % points.length()]
      line(p.0, p.1, q.0, q.1)
    }
  }
  match name {
    "text" => ()
    "double" =>
      out.append(
        rounded({ x: x + 5, y: y + 5, w: w - 10, h: h - 10, }, h / 2 - 5, color),
      )
    "store" => {
      line(x, y, u, y)
      line(x, v, u, v)
    }
    "lined" | "div" | "pane" => {
      if name != "div" {
        line(x + 10, y, x + 10, v)
      }
      if name != "lined" {
        line(x, y + 11, u, y + 11)
      }
    }
    "card" => poly([(x, y + 12), (x + 12, y), (u, y), (u, v), (x, v)])
    "pent" =>
      poly([(x, y + 10), (x + 12, y), (u - 12, y), (u, y + 10), (u, v), (x, v)])
    "slope" => poly([(x, y + 14), (u, y), (u, v), (x, v)])
    "tri" => poly([(x, v), (u, v), (m, y)])
    "flip" => poly([(x, y), (u, y), (m, v)])
    "brace" | "brace-r" | "braces" =>
      for a in [x, u] {
        if (a == x && name == "brace-r") || (a == u && name == "brace") {
          continue
        }
        let d = if a == x { 7.0 } else { -7.0 }
        for q in [y, v] {
          arc(a + d * 2, q, a, q, a + d * 1.6, n, a, n)
        }
      }
    "bow" | "display" | "delay" | "das" => {
      let l = if name == "display" {
        15.0
      } else if name == "das" {
        10.0
      } else {
        0.0
      }
      line(x + l, y, u - 12, y)
      line(x + l, v, u - 12, v)
      arc(u - 12, y, u + 4, y, u + 4, v, u - 12, v)
      match name {
        "delay" => line(x, y, x, v)
        "display" => {
          line(x + l, y, x, n)
          line(x, n, x + l, v)
        }
        "bow" => arc(x, y, x + 15, y, x + 15, v, x, v)
        _ => {
          arc(x + l, y, x - 3, y, x - 3, v, x + l, v)
          arc(u - 12, y, u - 24, y, u - 24, v, u - 12, v)
        }
      }
    }
    "disk" => {
      let rim = q => arc(x, q, x, q + 9, u, q + 9, u, q)
      arc(x, y + 6, x, y - 2, u, y - 2, u, y + 6)
      rim(y + 6)
      rim(y + 11)
      rim(v - 7)
      for a in [x, u] {
        line(a, y + 6, a, v - 7)
      }
    }
    _ => {
      let stacked = name == "docs" || name == "stack"
      let right = if stacked { u - 10 } else { u }
      let top = if stacked { y + 10 } else { y }
      if stacked {
        for k in [5.0, 10.0] {
          line(x + k, top - k, x + k, top - k + 5)
          line(x + k, top - k, right + k, top - k)
          line(right + k, top - k, right + k, v - 9 - k)
          line(right + k, v - 9 - k, right + k - 5, v - 9 - k)
        }
      }
      if name == "stack" {
        poly([(x, top), (right, top), (right, v), (x, v)])
        return
      }
      if name != "tag" {
        let wave = q => {
          arc(x, q, x + w * 0.3, q + 16, x + w * 0.7, q - 16, right, q)
        }
        let a = if name == "tape" { top + 6 } else { top }
        if name == "tape" {
          wave(a)
        } else {
          line(x, a, right, a)
        }
        wave(v - 6)
        for k in [x, right] {
          line(k, a, k, v - 6)
        }
        if name == "lin-doc" {
          line(x + 10, top, x + 10, v - 2)
        }
      }
      if name == "tag" {
        line(u - 14, v, u, v - 14)
      }
      if name == "tag-doc" {
        let a = 12.0 / w
        line(u - 12, v - 6 - 48 * a * (1 - a) * (1 - 2 * a), u, v - 20)
      }
    }
  }
}
