///|
priv struct Node {
  tag : String
  attrs : Map[String, String]
  text : String
  children : Array[Node]
}

///|
fn Node::attr(n : Node, k : String) -> String {
  n.attrs.get_or_default(k, "")
}

///|
fn Node::one(n : Node, k : String) -> Node? {
  n.children.iter().find_first(x => x.tag == k)
}

///|
fn Node::all(n : Node, k : String) -> Iter[Node] {
  n.children.iter().filter(x => x.tag == k)
}

///|
fn Node::int(n : Node, k : String, or~ : Int32 = 0) -> Int32 raise XlsxError {
  guard n.attrs.get(k) is Some(s) else { return or }
  @string.parse_int(s[:]) catch {
    _ => raise InvalidBook
  }
}

///|
fn valid_xml(c : Char) -> Bool {
  c is ('\t' | '\n' | '\r') || (c >= ' ' && c != '\u{fffe}' && c != '\u{ffff}')
}

///|
fn unescape(s : StringView) -> String raise XlsxError {
  if !s.contains("&") {
    return s.to_owned()
  }
  let out = StringBuilder()
  for (i, part) in s.split("&").mapi((i, p) => (i, p)) {
    if i == 0 {
      out.write_view(part)
      continue
    }
    guard part.split_once(";") is Some((e, tail)) else { raise InvalidXml }
    out.write_char(
      match e {
        "amp" => '&'
        "lt" => '<'
        "gt" => '>'
        "quot" => '"'
        "apos" => '\''
        _ if e.has_prefix("#") => {
          lexmatch e {
            re"^#([0-9]+|x[a-fA-F0-9]+)$" => ()
            _ => raise InvalidXml
          }
          let n = try {
            if e.has_prefix("#x") {
              @string.parse_int(e[2:], radix=16)
            } else {
              @string.parse_int(e[1:])
            }
          } catch {
            _ => raise InvalidXml
          }
          guard n.to_char() is Some(ch) && valid_xml(ch) else {
            raise InvalidXml
          }
          ch
        }
        _ => raise InvalidXml
      },
    )
    out.write_view(tail)
  }
  out.to_string()
}

///|
fn escape(s : String) -> String raise XlsxError {
  guard s.iter().all(valid_xml) else { raise InvalidBook }
  s
  .replace_all(old="&", new="&amp;")
  .replace_all(old="<", new="&lt;")
  .replace_all(old=">", new="&gt;")
  .replace_all(old="\"", new="&quot;")
  .replace_all(old="\r", new="&#13;")
}

///|
priv struct Xml {
  mut s : StringView
  mut left : Int32
  ignored : Map[String, Bool]
}

///|
fn Xml::skip(x : Xml) -> Unit raise XlsxError {
  for ;; {
    x.s = x.s.trim_start()
    guard x.s.has_prefix("<!--") else { return }
    guard x.s[4:].split_once("-->") is Some((body, tail)) &&
      !body.contains("--") else {
      raise InvalidXml
    }
    x.s = tail
  }
}

///|
fn Xml::read(x : Xml, depth : Int32) -> Node raise XlsxError {
  guard depth < 40 && x.left > 0 else { raise TooLarge }
  x.left -= 1
  let full = lexmatch x.s {
    (re"^<" + (re"[A-Za-z_][A-Za-z0-9_.:\-]*" as t), after=rest) => {
      x.s = rest
      t
    }
    _ => raise InvalidXml
  }
  guard full.length() <= 256 else { raise TooLarge }
  let tag = full.rev_split_once(":").map_or(full, p => p.1).to_owned()
  let attrs = Map([])
  let allowed = match tag {
    "Types" => ""
    "Default" => "Extension ContentType"
    "Override" => "PartName ContentType"
    "Relationship" => "Id Target Type TargetMode"
    "c" => "r t s"
    "row" => "r spans"
    "col" => "width customWidth min max"
    "sheet" => "name sheetId r:id"
    "sst" | "cellXfs" | "numFmts" | "mergeCells" => "count uniqueCount"
    "mergeCell" => "ref"
    "numFmt" => "numFmtId formatCode"
    "xf" => "numFmtId applyNumberFormat"
    "pane" => "xSplit ySplit state topLeftCell activePane"
    "sheetView" => "workbookViewId"
    "t" => "xml:space"
    "f" => "si ref"
    "Relationships"
    | "worksheet"
    | "workbook"
    | "sheets"
    | "sheetData"
    | "sheetViews"
    | "cols"
    | "si"
    | "is"
    | "styleSheet"
    | "v"
    | "workbookPr" => ""
    other => {
      guard x.ignored.length() < 2048 else { raise TooLarge }
      x.ignored[other] = true
      ""
    }
  }
  let children = []
  let text = StringBuilder()
  for ;; {
    lexmatch x.s {
      (re"^[[:space:]]*/>", after=rest) => {
        x.s = rest
        return { tag, attrs, children, text: "", }
      }
      (re"^[[:space:]]*>", after=rest) => {
        x.s = rest
        break
      }
      (
        re"^[[:space:]]+" +
        (re"[A-Za-z_][A-Za-z0-9_.:\-]*" as key) +
        re"[[:space:]]*=[[:space:]]*" +
        (re"(\"[^\"<]*\"|'[^'<]*')" as value),
        after=rest,
      ) => {
        guard key.length() <= 256 &&
          attrs.length() < 128 &&
          !attrs.contains(key.to_owned()) else {
          raise InvalidXml
        }
        let v = unescape(value[1:value.length() - 1])
        if !(tag == "f" && key == "t" && v is ("shared" | "normal")) &&
          !key.has_prefix("xmlns") &&
          !allowed.split(" ").any(s => s == key) &&
          !(tag == "xf" && v == "0") {
          x.ignored[tag + "@" + key.to_owned()] = true
        }
        if x.ignored.length() > 2048 {
          raise TooLarge
        }
        attrs[key.to_owned()] = v
        x.s = rest
      }
      _ => raise InvalidXml
    }
  }
  while true {
    if x.s.has_prefix("</") {
      guard x.s[2:].split_once(">") is Some((close, tail)) &&
        close.trim_end() == full else {
        raise InvalidXml
      }
      x.s = tail
      break
    }
    if x.s.has_prefix("<!--") {
      x.skip()
      continue
    }
    if x.s.has_prefix("<") {
      children.push(x.read(depth + 1))
      continue
    }
    guard x.s.find("<") is Some(k) && !x.s[:k].contains("]]>") else {
      raise InvalidXml
    }
    text.write_string(unescape(x.s[:k]))
    x.s = x.s[k:]
  }
  { tag, attrs, children, text: text.to_string(), }
}

///|
fn xml(data : Bytes, ignored : Map[String, Bool]) -> Node raise XlsxError {
  let s = @utf8.decode(data[:]) catch { _ => raise InvalidXml }
  guard s.iter().all(valid_xml) else { raise InvalidXml }
  let x = { s: s[:], left: 650000, ignored, }
  if x.s.has_prefix("<?xml ") {
    guard x.s.split_once("?>") is Some((declaration, rest)) &&
      !declaration[1:].contains("<") else {
      raise InvalidXml
    }
    x.s = rest
  }
  x.skip()
  let root = x.read(0)
  x.skip()
  guard x.s.is_empty() else { raise InvalidXml }
  root
}
