///|
test "XLSX roundtrip retains sparse rows and metadata without calculating formulas" {
  let b = Book::new(today=() => abort("no calculation on write"))
  let name = "Q1 & 'Q2' data"
  assert_true(b.add_sheet(name))
  assert_true(b.add_sheet("运费"))
  for
    i, s in [
      "42.5", "2", "=SUM(A1:B1)", "TRUE", "#N/A", "'=2+2", "'  借 & 贷 <\"2026\">  ",
      "=TODAY()",
    ] {
    assert_true(b.set(name, 0, i, s))
  }
  assert_true(b.set("运费", 1048575, 16383, "='Q1 & ''Q2'' data'!C1*2"))
  assert_true(b.value("运费", 1048575, 16383, budget=1) == Pending)
  let doc = Xlsx::new(b)
  doc.formats[(name, 0, 0)] = Builtin(4)
  doc.formats[(name, 8, 6)] = Pattern("yyyy-mm-dd \"月\"")
  doc.widths[(name, 0)] = 22.5
  doc.frozen[name] = (1, 2)
  doc.merges[name] = ["A3:D3", "C7:C9"]
  let first = doc.write()
  assert_true(first == doc.write())
  let copy = Xlsx::read(first, today=() => 45678)
  assert_true(copy.book.sheets() == [name, "运费"])
  assert_true(copy.book.value("运费", 1048575, 16383) == Number(89))
  assert_true(copy.book.value(name, 0, 3) == Boolean(true))
  assert_true(copy.book.value(name, 0, 4) == Error(NotAvailable))
  assert_true(copy.book.value(name, 0, 5) == Text("=2+2"))
  assert_true(copy.book.value(name, 0, 6) == Text("  借 & 贷 <\"2026\">  "))
  assert_true(copy.book.value(name, 0, 7) == Number(45678))
  assert_eq(copy.book.input(name, 0, 2), "=SUM(A1:B1)")
  assert_true(copy.formats == doc.formats)
  assert_true(copy.merges == doc.merges)
  assert_true(copy.frozen == doc.frozen)
  assert_true(copy.widths == doc.widths)
  let parts = unpack(first)
  assert_false(
    parts["xl/worksheets/sheet2.xml"].find(@utf8.encode("…")) is Some(_),
  )
}

///|
fn sample() -> Map[String, String] raise {
  let b = Book::new()
  ignore(b.add_sheet("Sheet"))
  let files = Map([])
  for k, v in unpack(Xlsx::new(b).write()) {
    files[k] = @utf8.decode(v[:])
  }
  files
}

///|
test "shared string runs, numeric character references and unknown features" {
  let files = sample()
  let rel = "xl/_rels/workbook.xml.rels"
  files[rel] = files[rel].replace_all(
    old="</Relationships>",
    new=relationship(3, "sharedStrings", "/xl/sharedStrings.xml") +
      "</Relationships>",
  )
  files["xl/sharedStrings.xml"] = (
    #|<sst><si><r><t>Hi &amp; </t></r><r><t>&#65;&#x1F642;</t></r></si></sst>
  )
  files["xl/worksheets/sheet1.xml"] = (
    #|<worksheet><sheetData><row><c t="s"><v>0</v></c><c t="b"><f>TRUE()</f><v>1</v></c></row></sheetData><autoFilter ref="A1:B2"/></worksheet>
  )
  files["xl/drawings/a.xml"] = "<art/>"
  let x = Xlsx::read(pack(files))
  assert_eq(x.book.value("Sheet", 0, 0).display(), "Hi & A🙂")
  assert_true(x.book.value("Sheet", 0, 1) == Boolean(true))
  assert_true(x.warnings.contains("autoFilter"))
  assert_true(x.warnings.contains("xl/drawings/a.xml"))
  assert_true(x.warnings.contains("r"))
}

///|
test "CRC, archive directory and local headers, names, counts and expansion limits" {
  assert_eq(checksum(b"123456789"), 0xcbf43926U)
  let z = pack({ "a": "Hello" })
  let dir = z.find(b"PK\x01\x02").unwrap()
  let end = z.length() - 22
  let change = (i : Int32, x : Int32) => {
    Bytes::makei(z.length(), j => if i == j { x.to_byte() } else { z[j] })
  }
  for
    bytes in [
      b"",
      z[:end].to_owned(),
      change(dir + 42, 99),
      change(dir + 24, 99),
      change(30, 66),
      change(32, 33),
      change(6, 1),
      change(end + 10, 5),
      change(end + 16, 255),
      change(dir + 27, 2),
      pack({ "../a": "bad" }),
      pack({ "/abs": "bad" }),
    ] {
    assert_true((Ok(unpack(bytes)) catch { e => Err(e) }) is Err(_))
  }
  let huge = Bytes::makei(z.length(), i => {
    if i == dir + 25 {
      255
    } else {
      z[i]
    }
  })
  assert_true((Ok(unpack(huge)) catch { e => Err(e) }) is Err(TooLarge))
  let files = Map([])
  for i in 0..<513 {
    files[i.to_string()] = "a"
  }
  assert_true((Ok(unpack(pack(files))) catch { e => Err(e) }) is Err(TooLarge))
}

///|
test "reject declarations and invalid XML, addresses and disguised numeric formula" {
  let files = sample()
  for
    invalid in [
      "<!DOCTYPE x [<!ENTITY e 'x'>]><x/>",
      "<x>&xx;</x>",
      "<a x='1' x='2'/>",
      "<a></b>",
      "<x>&#0;</x>",
      "<r/>junk",
      "<x>".repeat(41) + "</x>".repeat(41),
    ] {
    assert_true(
      (Ok(xml(@utf8.encode(invalid[:]), {})) catch { e => Err(e) }) is Err(_),
    )
  }
  for
    invalid in [
      "<c t='s'><v>-1</v></c>", "<c r='A2'/>", "<c r='XFE1'/>", "<c s='999'/>", "<c><v>=3*4</v></c>",
    ] {
    files["xl/worksheets/sheet1.xml"] = "<worksheet><sheetData><row>" +
      invalid +
      "</row></sheetData></worksheet>"
    assert_true((Ok(Xlsx::read(pack(files))) catch { e => Err(e) }) is Err(_))
  }
}

///|
test "shared formulas copy mixed references and expose plain function names" {
  let files = sample()
  files["xl/worksheets/sheet1.xml"] = (
    #|<worksheet><sheetData><row><c><v>5</v></c>
    #|<c><f t="shared" si="0" ref="B1:B2"> A1 + $A$1 </f><v>0</v></c></row>
    #|<row><c><v>9</v></c><c><f t="shared" si="0"/><v>0</v></c></row>
    #|<row><c><f>_xlfn.XLOOKUP(9,A1:A2,B1:B2)</f></c></row></sheetData></worksheet>
  )
  let x = Xlsx::read(pack(files))
  assert_false(x.warnings.any(w => w.has_prefix("f@")))
  let b = x.book
  assert_eq(b.input("Sheet", 1, 1), "= A2 + $A$1 ")
  assert_eq(b.value("Sheet", 2, 0).display(), "14")
  assert_eq(b.input("Sheet", 2, 0), "=XLOOKUP(9,A1:A2,B1:B2)")
}

///|
test "ZIP expansion is bounded both before and during DEFLATE" {
  let z = pack({ "a": "0123456789".repeat(100) })
  let dir = z.find(b"PK\x01\x02").unwrap()
  assert_eq(z[8], 8)
  let declared = (size : Int32) => {
    Bytes::makei(z.length(), i => {
      let at = if i < dir { 22 } else { dir + 24 }
      if i >= at && i < at + 4 {
        (size >> ((i - at) * 8)).to_byte()
      } else {
        z[i]
      }
    })
  }
  assert_true(
    (Ok(unpack(declared(16000000))) catch { e => Err(e) }) is Err(TooLarge),
  )
  assert_true(
    (Ok(unpack(declared(0x7fffffff))) catch { e => Err(e) }) is Err(TooLarge),
  )
  assert_true(
    (Ok(unpack(declared(999))) catch { e => Err(e) }) is Err(InvalidZip),
  )
  assert_true(
    (Ok(unpack(declared(1001))) catch { e => Err(e) }) is Err(InvalidZip),
  )
  for j in 0..<z.length() {
    assert_true((Ok(unpack(z[:j].to_owned())) catch { e => Err(e) }) is Err(_))
  }
}

///|
test "extreme coordinates, wide column repetitions and custom entities in real parts" {
  let files = sample()
  for
    bad in [
      "<sheetData><row r='2147483647'/></sheetData>",
      "<sheetData><row><c r='XFD2147483648'/></row></sheetData>",
      "<sheetData><row><c t='inlineStr'><is><t>&xx;</t></is></c></row></sheetData>",
      "<cols>" +
      "<col min='1' max='16384' width='10'/>".repeat(32) +
      "</cols><sheetData/>",
      "<cols><col min='1' max='2147483647'/></cols><sheetData/>",
      "<cols><col min='1' max='2' width='NaN'/></cols><sheetData/>",
    ] {
    files["xl/worksheets/sheet1.xml"] = "<worksheet>" + bad + "</worksheet>"
    assert_true((Ok(Xlsx::read(pack(files))) catch { e => Err(e) }) is Err(_))
  }
  files["xl/workbook.xml"] = "<!DOCTYPE workbook [<!ENTITY xx SYSTEM 'never'>]>" +
    files["xl/workbook.xml"]
  assert_true(
    (Ok(Xlsx::read(pack(files))) catch { e => Err(e) }) is Err(InvalidXml),
  )
}

///|
test "non-Latin unquoted sheet names, leap dates and explicit text survive XLSX" {
  let b = Book::new()
  ignore(b.add_sheet("销售"))
  ignore(b.add_sheet("本月"))
  ignore(b.set("销售", 0, 0, "=DATE(2024,2,29)"))
  ignore(b.set("本月", 0, 0, "=销售!A1"))
  let x = Xlsx::new(b)
  x.formats[("本月", 0, 0)] = Builtin(14)
  let copy = Xlsx::read(x.write())
  assert_eq(copy.book.value("本月", 0, 0).display(), "45351")
  assert_true(copy.formats[("本月", 0, 0)] == Builtin(14))
}

///|
test "a real high-ratio archive is rejected even when CRC and both sizes are correct" {
  // Python zipfile.ZIP_DEFLATED, xl/workbook.xml containing 16,384 As in 34 bytes.
  let bomb = @base64.decode(
    "UEsDBBQAAAAIACxemF2sw0qWIgAAAABAAAAPAAAAeGwvd29ya2Jvb2sueG1s7cExAQAAAMKgbOtfyhg+QAEAAAAAAAAAAAAAAAAAAABvA1BLAQIUAxQAAAAIACxemF2sw0qWIgAAAABAAAAPAAAAAAAAAAAAAACAAQAAAAB4bC93b3JrYm9vay54bWxQSwUGAAAAAAEAAQA9AAAATwAAAAAA",
  )
  assert_true((Ok(unpack(bomb)) catch { e => Err(e) }) is Err(TooLarge))
}

///|
test "only call sites get the file spelling and already prefixed calls stay single" {
  let b = Book::new()
  ignore(b.add_sheet("Data"))
  let names = [
    "XLOOKUP", "XMATCH", "CONCAT", "TEXTJOIN", "IFS", "SWITCH", "MAXIFS", "MINIFS",
    "FILTER", "SORT", "UNIQUE", "SEQUENCE", "IFNA", "DAYS",
  ]
  let formulas = []
  for i, name in names {
    let prefix = if name == "FILTER" || name == "SORT" {
      "_xlfn._xlws."
    } else {
      "_xlfn."
    }
    let normal = name + "(A1)"
    let wire = prefix + normal
    formulas.push((normal, wire))
    ignore(b.set("Data", i, 1, "=" + normal))
    ignore(b.set("Data", i, 2, "=" + wire))
  }
  let editor =
    #|XLOOKUP (1,A1:A2,B1:B2,"XLOOKUP(")&'XLOOKUP('!A1&"a""FILTER("&MYXLOOKUP(1)&XLOOKUP!A1
  let wire =
    #|_xlfn.XLOOKUP (1,A1:A2,B1:B2,"XLOOKUP(")&'XLOOKUP('!A1&"a""FILTER("&MYXLOOKUP(1)&XLOOKUP!A1
  ignore(b.set("Data", 0, 3, "=" + editor))
  let data = Xlsx::new(b).write()
  let parts = unpack(data)
  let rows = xml(parts["xl/worksheets/sheet1.xml"], {})
    .one("sheetData")
    .unwrap()
  let x = Xlsx::read(data)
  for i, row in rows.children {
    let (normal, file) = formulas[i]
    for j in 0..<2 {
      assert_eq(row.children[j].one("f").unwrap().text, file)
      assert_eq(x.book.input("Data", i, j + 1), "=" + normal)
    }
  }
  assert_eq(rows.children[0].children[2].one("f").unwrap().text, wire)
  assert_eq(x.book.input("Data", 0, 3), "=" + editor)
}

///|
test "unsupported shared masters keep their source but followers use the cached plain value" {
  for master in ["Table1[Col]", "{1,2}", "A1#"] {
    let files = sample()
    files["xl/worksheets/sheet1.xml"] = (
      $|<worksheet><sheetData><row><c><f t="shared" si="3" ref="A1:A4">\{master}</f><v>1</v></c></row>
      #|<row><c><f t="shared" si="3"/><v>17</v></c></row>
      #|<row><c t="str"><f t="shared" si="3"/><v>=2+3</v></c></row>
      #|<row><c t="b"><f t="shared" si="3"/></c></row></sheetData></worksheet>
    )
    let x = Xlsx::read(pack(files))
    assert_true(x.warnings.contains("shared formula: cached values"))
    assert_false(x.warnings.any(w => w.has_prefix("f@")))
    for b in [x.book, Xlsx::read(x.write()).book] {
      assert_eq(b.input("Sheet", 0, 0), "=" + master)
      assert_eq(b.input("Sheet", 1, 0), "17")
      assert_true(b.value("Sheet", 2, 0) == Text("=2+3"))
      assert_true(b.value("Sheet", 3, 0) == Blank)
    }
  }
}

///|
test "only unsupported formula kinds produce a type warning" {
  for kind in ["normal", "array", "dataTable"] {
    let files = sample()
    files["xl/worksheets/sheet1.xml"] = (
      $|<worksheet><sheetData><row><c><f t="\{kind}" ref="A1">2+2</f></c></row></sheetData></worksheet>
    )
    let x = Xlsx::read(pack(files))
    assert_eq(x.warnings.contains("f@t"), kind != "normal")
    assert_false(x.warnings.contains("f@ref"))
  }
}
