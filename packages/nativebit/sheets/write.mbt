///|
const MainUri = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"

///|
const DocRel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"

///|
const RelUri = "http://schemas.openxmlformats.org/package/2006/relationships"

///|
fn relationship(id : Int32, kind : String, path : String) -> String {
  (
    $|<Relationship Id="rId\{id}" Type="\{DocRel}/\{kind}" Target="\{path}"/>
  )
}

///|
fn override_part(path : String, kind : String) -> String {
  (
    $|<Override PartName="/xl/\{path}" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.\{kind}+xml"/>
  )
}

///|
fn styles_xml(styles : Map[NumberFormat, Int32]) -> String raise XlsxError {
  let custom = StringBuilder()
  let xfs = StringBuilder()
  let mut count = 0
  for style in styles.keys() {
    let id = match style {
      Builtin(id) => {
        guard id >= 0 && id < 164 else { raise InvalidBook }
        id
      }
      Pattern(s) => {
        guard s.length() <= 1024 && count < 65000 else { raise TooLarge }
        let index = 164 + count
        count += 1
        let code = escape(s)
        custom.write_string(
          (
            $|<numFmt numFmtId="\{index}" formatCode="\{code}"/>
          ),
        )
        index
      }
    }
    xfs.write_string(
      (
        $|<xf numFmtId="\{id}" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>
      ),
    )
  }
  (
    $|<styleSheet xmlns="\{MainUri}"><numFmts count="\{count}">\{custom.to_string()}</numFmts>
    #|<fonts count="1"><font><sz val="11"/><name val="Calibri"/></font></fonts>
    #|<fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills>
    #|<borders count="1"><border/></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
    $|<cellXfs count="\{styles.length()}">\{xfs.to_string()}</cellXfs>
    #|<cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>
  )
}

///|
fn cell_xml(
  cell : Cell?,
  addr : String,
  style : Int32,
) -> String raise XlsxError {
  let start =
    $|<c r="\{addr}" s="\{style}"
  guard cell is Some(v) else { return start + "/>" }
  if v.source.has_prefix("=") {
    let formula = formula_names(v.source, true)
    guard formula.length() <= 8192 else { raise TooLarge }
    return start + "><f>" + escape(formula[1:].to_owned()) + "</f></c>"
  }
  let (kind, s) = match v.cache {
    Text(t) => {
      guard t.length() <= 32767 else { raise TooLarge }
      let text = escape(t)
      let str =
        $| t="inlineStr"><is><t xml:space="preserve">\{text}</t></is></c>
      return start + str
    }
    Error(e) => ("e", e.text())
    Boolean(t) => ("b", if t { "1" } else { "0" })
    Number(x) => ("n", x.to_string())
    _ => raise InvalidBook
  }
  (
    $|\{start} t="\{kind}"><v>\{s}</v></c>
  )
}

///|
fn Xlsx::sheet_xml(
  x : Xlsx,
  name : String,
  styles : Map[NumberFormat, Int32],
  coords : Array[(Int32, Int32)],
) -> String raise XlsxError {
  let out = StringBuilder()
  out.write_string(
    (
      $|<worksheet xmlns="\{MainUri}">
    ),
  )
  if x.frozen.get(name) is Some((r, c)) && (r != 0 || c != 0) {
    guard valid(r, c) else { raise InvalidBook }
    let cell = label(c) + (r + 1).to_string()
    let active = if r == 0 {
      "topRight"
    } else if c == 0 {
      "bottomLeft"
    } else {
      "bottomRight"
    }
    out.write_string(
      (
        $|<sheetViews><sheetView workbookViewId="0"><pane xSplit="\{c}" ySplit="\{r}" topLeftCell="\{cell}" activePane="\{active}" state="frozen"/></sheetView></sheetViews>
      ),
    )
  }
  let cols = []
  for (sheet, j) in x.widths.keys() {
    if sheet == name {
      cols.push(j)
    }
  }
  if !cols.is_empty() {
    cols.sort()
    out.write_string("<cols>")
    for c in cols {
      let w = x.widths[(name, c)]
      guard valid(0, c) && w.is_finite() && w >= 0 else { raise InvalidBook }
      out.write_string(
        (
          $|<col min="\{c+1}" max="\{c+1}" customWidth="1" width="\{w}"/>
        ),
      )
    }
    out.write_string("</cols>")
  }
  out.write_string("<sheetData>")
  coords.sort()
  let mut last = -1
  let mut size = 0
  for (r, c) in coords {
    if r != last {
      if last >= 0 {
        out.write_string("</row>")
      }
      out.write_string(
        (
          $|<row r="\{r+1}">
        ),
      )
      last = r
    }
    let fmt = x.formats.get_or_default((name, r, c), Builtin(0))
    let index = styles.get_or_init(fmt, () => styles.length())
    let v = x.book.cells.get((name.to_upper(), r, c))
    let str = cell_xml(v, label(c) + (r + 1).to_string(), index)
    size += str.length()
    out.write_string(str)
    if size > PartLimit {
      raise TooLarge
    }
  }
  if last >= 0 {
    out.write_string("</row>")
  }
  out.write_string("</sheetData>")
  if x.merges.get(name) is Some(areas) && !areas.is_empty() {
    out.write_string(
      (
        $|<mergeCells count="\{areas.length()}">
      ),
    )
    for s in areas {
      let area = rect(s)
      out.write_string(
        (
          $|<mergeCell ref="\{area}"/>
        ),
      )
    }
    out.write_string("</mergeCells>")
  }
  out.write_string("</worksheet>")
  out.to_string()
}

///|
pub fn Xlsx::write(x : Xlsx) -> Bytes raise XlsxError {
  let names = x.book.sheets()
  guard !names.is_empty() && names.length() <= 507 else { raise InvalidBook }
  let files = Map([])
  let rel = StringBuilder()
  let types = StringBuilder()
  let sheets = StringBuilder()
  let styles : Map[NumberFormat, Int32] = Map([(Builtin(0), 0)])
  let coords = Map([])
  for name in names {
    coords[name] = []
  }
  for (name, r, c) in x.book.cells.keys() {
    coords[x.book.names[name]].push((r, c))
  }
  for (name, r, c) in x.formats.keys() {
    guard coords.contains(name) && valid(r, c) else { raise InvalidBook }
    if !x.book.cells.contains((name.to_upper(), r, c)) {
      coords[name].push((r, c))
    }
  }
  for s in x.frozen.keys() {
    guard coords.contains(s) else { raise InvalidBook }
  }
  for s in x.merges.keys() {
    guard coords.contains(s) else { raise InvalidBook }
  }
  for (s, _) in x.widths.keys() {
    guard coords.contains(s) else { raise InvalidBook }
  }
  let mut total = 0
  for i, name in names {
    let id = i + 1
    let path = "worksheets/sheet\{id}.xml"
    let title = escape(name)
    sheets.write_string(
      (
        $|<sheet name="\{title}" sheetId="\{id}" r:id="rId\{id}"/>
      ),
    )
    rel.write_string(relationship(id, "worksheet", path))
    types.write_string(override_part(path, "worksheet"))
    let data = x.sheet_xml(name, styles, coords[name])
    total += data.length()
    guard total <= TotalLimit else { raise TooLarge }
    files["xl/" + path] = data
  }
  files["xl/styles.xml"] = styles_xml(styles)
  files["xl/workbook.xml"] = (
    $|<workbook xmlns="\{MainUri}" xmlns:r="\{DocRel}"><sheets>\{sheets.to_string()}</sheets><calcPr fullCalcOnLoad="1"/></workbook>
  )
  let root = relationship(1, "officeDocument", "xl/workbook.xml")
  files["_rels/.rels"] = (
    $|<Relationships xmlns="\{RelUri}">\{root}</Relationships>
  )
  rel.write_string(relationship(names.length() + 1, "styles", "styles.xml"))
  files["xl/_rels/workbook.xml.rels"] = (
    $|<Relationships xmlns="\{RelUri}">\{rel.to_string()}</Relationships>
  )
  types.write_string(override_part("styles.xml", "styles"))
  types.write_string(override_part("workbook.xml", "sheet.main"))
  files["[Content_Types].xml"] = (
    $|<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/>\{types.to_string()}</Types>
  )
  pack(files)
}
