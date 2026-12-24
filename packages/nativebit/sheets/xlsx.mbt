///|
#derive(Hash, Eq, @debug.Debug)
pub(all) enum NumberFormat {
  Builtin(Int32)
  Pattern(String)
}

///|
pub(all) struct Xlsx {
  book : Book
  formats : Map[(String, Int32, Int32), NumberFormat]
  widths : Map[(String, Int32), Double]
  merges : Map[String, Array[String]]
  frozen : Map[String, (Int32, Int32)]
  warnings : Array[String]
}

///|
pub fn Xlsx::new(book : Book) -> Xlsx {
  { book, formats: {}, widths: {}, merges: {}, frozen: {}, warnings: [], }
}

///|
priv struct Archive {
  doc : Xlsx
  parts : Map[String, Bytes]
  ignored : Map[String, Bool]
  formats : Array[NumberFormat]
  strings : Array[String]
  mut count : Int32
  mut units : Int32
}

///|
fn Archive::part(
  a : Archive,
  path : String,
  tag : String,
) -> Node raise XlsxError {
  guard a.parts.get(path) is Some(b) else { raise InvalidBook }
  a.parts.remove(path)
  let n = xml(b, a.ignored)
  guard n.tag == tag else { raise InvalidXml }
  n
}

///|
fn address(s : String) -> (Int32, Int32) raise XlsxError {
  let (r, c) = point(s[:]) catch { _ => raise InvalidBook }
  guard valid(r, c) else { raise InvalidBook }
  (r, c)
}

///|
fn rect(s : String) -> String raise XlsxError {
  guard s.split_once(":") is Some((a, b)) else { raise InvalidBook }
  let (r, c) = address(a.to_owned())
  let (i, j) = address(b.to_owned())
  guard i >= r && j >= c else { raise InvalidBook }
  label(c) + (r + 1).to_string() + ":" + label(j) + (i + 1).to_string()
}

///|
fn Node::rich(n : Node) -> String {
  let s = StringBuilder()
  for t in n.children {
    if t.tag == "t" {
      s.write_string(t.text)
    }
    if t.tag == "r" {
      for p in t.all("t") {
        s.write_string(p.text)
      }
    }
  }
  s.to_string()
}

///|
fn Archive::styles(a : Archive, n : Node) -> Unit raise XlsxError {
  let codes = Map([])
  if n.one("numFmts") is Some(f) {
    for t in f.all("numFmt") {
      guard t.attr("formatCode").length() <= 1024 else { raise TooLarge }
      codes[t.int("numFmtId")] = t.attr("formatCode")
    }
  }
  if n.one("cellXfs") is Some(xfs) {
    for xf in xfs.all("xf") {
      let id = xf.int("numFmtId")
      guard id >= 0 else { raise InvalidBook }
      if id >= 164 && !codes.contains(id) {
        a.ignored["unknown numFmtId"] = true
        a.formats.push(Builtin(0))
        continue
      }
      a.formats.push(codes.get(id).map_or(Builtin(id), s => Pattern(s)))
    }
  }
}

///|
fn Archive::cell(
  a : Archive,
  name : String,
  t : Node,
  shared : Map[Int32, (Int32, Int32)],
  r : Int32,
  c : Int32,
) -> Unit raise XlsxError {
  guard valid(r, c) && !a.doc.book.cells.contains((name.to_upper(), r, c)) else {
    raise InvalidBook
  }
  let style = t.int("s")
  if style != 0 || !a.formats.is_empty() {
    guard a.formats.get(style) is Some(fmt) else { raise InvalidBook }
    if fmt != Builtin(0) {
      a.doc.formats[(name, r, c)] = fmt
    }
  }
  // Excel stores only the first formula of a shared group. Expand the rest
  // with the same address rules as a copy within the sheet.
  if t.one("f") is Some(f) && f.attr("t") == "shared" {
    let id = f.int("si", or=-1)
    guard id >= 0 else { raise InvalidBook }
    if f.text.is_empty() {
      guard shared.get(id) is Some((i, j)) else { raise InvalidBook }
      if a.doc.book.cells[(name.to_upper(), i, j)].expr is Invalid {
        a.ignored["shared formula: cached values"] = true
        if t.one("v") is None {
          return
        }
      } else {
        guard a.doc.book.copy(name, i, j, r, c) else { raise InvalidBook }
        a.units += a.doc.book.input(name, r, c).length()
        guard a.units <= TotalLimit else { raise TooLarge }
        return
      }
    } else {
      guard !shared.contains(id) else { raise InvalidBook }
      shared[id] = (r, c)
    }
  }
  let v = t.one("v").map_or("", x => x.text)
  let src = if t.one("f") is Some(f) && f.text != "" {
    guard f.text.length() < 8192 else { raise TooLarge }
    formula_names("=" + f.text, false)
  } else {
    match t.attr("t") {
      "inlineStr" => "'" + t.one("is").map_or("", s => s.rich())
      "str" => "'" + v
      "s" => {
        let i = @string.parse_int(v[:]) catch { _ => raise InvalidBook }
        guard a.strings.get(i) is Some(s) else { raise InvalidBook }
        "'" + s
      }
      "b" =>
        match v {
          "1" | "true" => "TRUE"
          "0" | "false" => "FALSE"
          _ => raise InvalidBook
        }
      "" | "n" => {
        guard v == "" || literal(v) is Number(_) else { raise InvalidBook }
        v
      }
      "e" =>
        if literal(v) is Error(_) {
          v
        } else {
          a.ignored["unknown error code"] = true
          "'" + v
        }
      other => {
        a.ignored["type " + other] = true
        "'" + v
      }
    }
  }
  if src != "" {
    a.units += src.length()
    guard src.length() <= 32768 &&
      a.units <= TotalLimit &&
      a.ignored.length() <= 2048 else {
      raise TooLarge
    }
    guard a.doc.book.set(name, r, c, src) else { raise InvalidBook }
  }
}

///|
fn Archive::sheet(a : Archive, name : String, n : Node) -> Unit raise XlsxError {
  if n.one("sheetViews") is Some(views) &&
    views.one("sheetView") is Some(view) &&
    view.one("pane") is Some(p) {
    if p.attr("state").has_prefix("frozen") {
      let r = p.int("ySplit")
      let c = p.int("xSplit")
      guard valid(r, c) else { raise InvalidBook }
      a.doc.frozen[name] = (r, c)
    } else {
      a.ignored["split"] = true
    }
  }
  if n.one("cols") is Some(cols) {
    for col in cols.all("col") {
      let first = col.int("min")
      let last = col.int("max")
      guard first >= 1 && first <= last && last <= Cols else {
        raise InvalidBook
      }
      if col.attrs.get("width") is Some(s) {
        let w = @string.parse_double(s[:]) catch { _ => raise InvalidBook }
        guard w.is_finite() && w >= 0 else { raise InvalidBook }
        a.count += last - first + 1
        guard a.count <= 500000 else { raise TooLarge }
        for j in (first - 1)..<last {
          a.doc.widths[(name, j)] = w
        }
      }
    }
  }
  if n.one("mergeCells") is Some(merges) {
    let ranges = []
    for m in merges.all("mergeCell") {
      ranges.push(rect(m.attr("ref")))
    }
    a.doc.merges[name] = ranges
  }
  guard n.one("sheetData") is Some(rows) else { raise InvalidBook }
  let shared = Map([])
  let mut r = 0
  for row in rows.all("row") {
    r = row.int("r", or=r + 1) - 1
    guard valid(r, 0) else { raise InvalidBook }
    let mut c = 0
    for cell in row.all("c") {
      a.count += 1
      guard a.count <= 500000 else { raise TooLarge }
      if cell.attrs.get("r") is Some(addr) {
        let (i, j) = address(addr)
        guard i == r else { raise InvalidBook }
        c = j
      }
      a.cell(name, cell, shared, r, c)
      c += 1
    }
    r += 1
  }
}

///|
pub fn Xlsx::read(data : Bytes, today? : () -> Int32) -> Xlsx raise XlsxError {
  let a : Archive = {
    doc: Xlsx::new(Book::new(today?)),
    parts: unpack(data),
    ignored: {},
    formats: [],
    strings: [],
    count: 0,
    units: 0,
  }
  ignore(a.part("[Content_Types].xml", "Types"))
  let root = a.part("_rels/.rels", "Relationships")
  for rel in root.all("Relationship") {
    if !rel.attr("Type").has_suffix("/officeDocument") {
      a.ignored[rel.attr("Type")] = true
    }
  }
  let wb = a.part("xl/workbook.xml", "workbook")
  if wb.one("workbookPr") is Some(pr) && pr.attr("date1904") is ("true" | "1") {
    raise Unsupported("date1904")
  }
  let links = a.part("xl/_rels/workbook.xml.rels", "Relationships")
  let targets = Map([])
  for rel in links.all("Relationship") {
    let target = rel.attr("Target")
    let path = if target.has_prefix("/") {
      target[1:].to_owned()
    } else {
      "xl/" + target
    }
    guard !target.contains("..") &&
      !target.contains(":") &&
      rel.attr("TargetMode") != "External" else {
      a.ignored["external relationship"] = true
      continue
    }
    let kind = rel.attr("Type")
    if kind.has_suffix("/worksheet") {
      targets[rel.attr("Id")] = path
    } else if kind.has_suffix("/styles") {
      a.styles(a.part(path, "styleSheet"))
    } else if kind.has_suffix("/sharedStrings") {
      for t in a.part(path, "sst").all("si") {
        a.strings.push(t.rich())
      }
    } else {
      a.ignored[kind] = true
    }
  }
  guard wb.one("sheets") is Some(sheets) else { raise InvalidBook }
  for s in sheets.all("sheet") {
    guard a.doc.book.add_sheet(s.attr("name")) else { raise InvalidBook }
  }
  for s in sheets.all("sheet") {
    guard targets.get(s.attr("r:id")) is Some(path) else {
      raise Unsupported("sheet relationship")
    }
    a.sheet(s.attr("name"), a.part(path, "worksheet"))
  }
  guard !a.doc.book.names.is_empty() else { raise InvalidBook }
  for part in a.parts.keys() {
    a.ignored[part] = true
  }
  a.doc.warnings.append(a.ignored.keys().to_array())
  a.doc.warnings.sort()
  a.doc
}

///|
let file_calls : Map[(Bool, String), String] = {
  let names = Map([])
  for
    entry in [
      "XLOOKUP", "XMATCH", "CONCAT", "TEXTJOIN", "IFS", "SWITCH", "MAXIFS", "MINIFS",
      "_xlws.FILTER", "_xlws.SORT", "UNIQUE", "SEQUENCE", "IFNA", "DAYS",
    ] {
    let bare = entry.strip_prefix("_xlws.").unwrap_or(entry[:]).to_owned()
    let file = "_xlfn." + entry
    names[(true, bare)] = file
    names[(false, file.to_upper())] = bare
  }
  names
}

///|
fn formula_names(s : String, write : Bool) -> String {
  let ts = tokenize(s) catch { _ => return s }
  let out = StringBuilder()
  let mut start = 0
  for i, t in ts {
    guard !t.is_empty() && ts[i + 1] == "(" else { continue }
    let name = t.to_upper().to_owned()
    if file_calls.get((write, name)) is Some(replacement) {
      out.write_view(s[start:t.start_offset()])
      out.write_string(replacement)
      start = t.start_offset() + t.length()
    }
  }
  out.write_view(s[start:])
  out.to_string()
}
