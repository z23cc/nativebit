///|
fn book() -> @sheets.Book {
  let b = @sheets.Book::new()
  ignore(b.add_sheet("Main"))
  b
}

///|
test "expressions, functions, typed failures and bounded formatting" {
  let b = book()
  for
    (f, out) in [
      ("1+2*3", "7"),
      ("-2^2", "4"),
      ("(2+3)^2", "25"),
      ("0.1+0.2", "0.3"),
      ("10%*20", "2"),
      ("5+\"3\"", "8"),
      ("\"abc\"=\"aBc\"", "TRUE"),
      ("A1=0", "TRUE"),
      ("A1=\"\"", "TRUE"),
      ("A1+1", "1"),
      ("ROUND(-3.75,1)", "-3.8"),
      ("ABS(-2)", "2"),
      ("MOD(-5,3)", "1"),
      ("POWER(2,3)", "8"),
      ("SQRT(9)", "3"),
      ("SQRT(-1)", "#NUM!"),
      ("IF(1,2,1/0)", "2"),
      ("AND(TRUE,NOT(FALSE))", "TRUE"),
      ("OR(0,1)", "TRUE"),
      ("IFERROR(2/0,9)", "9"),
      ("SUM(1,2,3)", "6"),
      ("AVERAGE(1,2,3)", "2"),
      ("LEFT(\"Hello\",2)&RIGHT(\"Joe\")", "Hee"),
      ("MID(\"Hello\",2,3)", "ell"),
      ("LEN(\"ABC\")", "3"),
      ("SUBSTITUTE(\"a-a\",\"a\",\"c\",2)", "a-c"),
      ("FIND(\"lo\",\"Hello\")", "4"),
      ("TRIM(\" a   b \")", "a b"),
      ("UPPER(\"ab\")&LOWER(\"CD\")", "ABcd"),
      ("VALUE(\"12\")", "12"),
      ("TEXT(1234.5,\"#,##0.00\")", "1,234.50"),
      ("TEXT(0.25,\"0%\")", "25%"),
      ("DATE(1900,3,1)", "61"),
      ("DATE(1900,2,29)", "60"),
      ("DAY(60)", "29"),
      ("DATE(1970,1,1)", "25569"),
      ("YEAR(25569)", "1970"),
      ("MONTH(61)", "3"),
      ("TEXT(DATE(2024,2,29),\"yyyy-mm-dd\")", "2024-02-29"),
      ("TODAY()", "#N/A"),
      ("3/0", "#DIV/0!"),
      ("#REF!+1", "#REF!"),
      ("#REF!/2", "#REF!"),
      ("IF(0,9)", "FALSE"),
      ("1e25", "1E25"),
      ("1e308*1e308", "#NUM!"),
      ("UNKNOWN()", "#NAME?"),
      ("1+", "#VALUE!"),
      ("IF(FALSE,Z10,42)", "42"),
      ("IFERROR(#N/A,5)", "5"),
      ("1/3", "0.333333333333333"),
      ("1e-10", "1E-10"),
    ] {
    assert_true(b.set("MAIN", 9, 25, "=" + f))
    assert_eq(f + " " + b.value("Main", 9, 25).display(), f + " " + out)
  }
}

///|
test "sparse ranges including entire columns, row slices, lookup and criteria" {
  let b = book()
  for i, s in ["Alpha", "Beta", "Gamma"] {
    ignore(b.set("Main", i, 0, s))
    ignore(b.set("Main", i, 1, (i + 1).to_string()))
  }
  ignore(b.set("Main", 1048575, 1, "'50"))
  for
    (f, out) in [
      ("SUM(A:B)", "6"),
      ("MIN(B1:B3)", "1"),
      ("MAX(B:B)", "3"),
      ("COUNT(B:B)", "3"),
      ("COUNTA(B:B)", "4"),
      ("COUNTIF(B1:B3,\">=2\")", "2"),
      ("SUMIF(A:A,\"beta\",B:B)", "2"),
      ("AVERAGE(B:B)", "2"),
      ("SUM(2:2)", "2"),
      ("VLOOKUP(\"beta\",A1:B3,2,FALSE)", "2"),
      ("MATCH(3,B:B,0)", "3"),
      ("INDEX(A1:B3,2,1)", "Beta"),
      ("XLOOKUP(2,B:B,A:A)", "Beta"),
      ("XLOOKUP(6,B1:B3,A1:A3,\"No\")", "No"),
      ("XLOOKUP(6,B1:B3,A:A,\"No\")", "#VALUE!"),
      ("SUM(A1:B3)*2", "12"),
    ] {
    ignore(b.set("Main", 5, 3, "=" + f))
    assert_eq(
      f + " " + b.value("Main", 5, 3, budget=100).display(),
      f + " " + out,
    )
  }
}

///|
test "twenty thousand dependents, bounded read, a back edge and repair" {
  let b = book()
  ignore(b.set("Main", 0, 0, "1"))
  for i in 1..<20000 {
    ignore(b.set("Main", i, 0, "=A\{i}+1"))
  }
  assert_true(b.value("Main", 19999, 0, budget=25) == Pending)
  assert_true(b.value("Main", 19999, 0) == Number(20000))
  ignore(b.set("Main", 0, 0, "=A20000"))
  assert_true(b.value("Main", 19999, 0) == Error(Cycle))
  ignore(b.set("Main", 0, 0, "2"))
  assert_true(b.value("Main", 19999, 0) == Number(20001))
}

///|
test "source-preserving edits, mixed dollar signs and quoted cross-sheet links" {
  let b = book()
  let q = "My 'Q1' sheet"
  assert_true(b.add_sheet(q))
  assert_true(b.set(q, 0, 0, "5"))
  assert_true(
    b.set("Main", 1, 1, "= sum( 'My ''Q1'' sheet'!$A1 : B$2 ) & \"A1\""),
  )
  assert_eq(b.value("Main", 1, 1).display(), "5A1")
  assert_true(b.copy("Main", 1, 1, 2, 2))
  assert_eq(
    b.input("Main", 2, 2),
    "= sum( 'My ''Q1'' sheet'!$A2 : C$2 ) & \"A1\"",
  )
  assert_true(b.splice_rows(q, 0, 0, 1))
  assert_eq(
    b.input("Main", 1, 1),
    "= sum( 'My ''Q1'' sheet'!$A2 : B$3 ) & \"A1\"",
  )
  assert_true(b.rename_sheet(q, "Home"))
  assert_eq(b.input("Main", 1, 1), "= sum( 'Home'!$A2 : B$3 ) & \"A1\"")
  assert_true(b.splice_columns("Home", 1, 1, 0))
  assert_eq(b.input("Main", 1, 1), "= sum( 'Home'!$A2 : A$3 ) & \"A1\"")
  assert_eq(b.value("Main", 1, 1).display(), "5A1")
  assert_true(b.remove_sheet("Home"))
  assert_eq(b.input("Main", 1, 1), "= sum( #REF! ) & \"A1\"")
  assert_true(b.value("Main", 1, 1) == Error(Ref))
  assert_true(b.set("Main", 2, 3, "=A2+$C$1+E$5+$D4"))
  assert_true(b.copy("Main", 2, 3, 1, 1))
  assert_eq(b.input("Main", 1, 1), "=#REF!+$C$1+C$5+$D3")
  assert_true(b.splice_rows("Main", 1, 1, 0))
  assert_eq(b.input("Main", 1, 3), "=#REF!+$C$1+E$4+$D3")
  assert_true(b.set("Main", 1048575, 0, "last"))
  assert_false(b.splice_rows("Main", 0, 0, 1))
  assert_eq(b.input("Main", 1048575, 0), "last")
}

///|
test "dependencies follow clock, edited ranges, deleted cells and future sheets" {
  let mut n = 5
  let mut calls = 0
  let b = @sheets.Book::new(today=() => {
    calls += 1
    n
  })
  ignore(b.add_sheet("Main"))
  ignore(b.set("Main", 0, 0, "=TODAY()+SUM(Sales!C1:E10)"))
  assert_true(b.value("Main", 0, 0) == Error(Ref))
  ignore(b.add_sheet("Sales"))
  assert_eq(b.value("Main", 0, 0).display(), "5")
  ignore(b.set("Sales", 3, 2, "10"))
  assert_eq(b.value("Main", 0, 0).display(), "15")
  ignore(b.set("Sales", 5, 5, "10"))
  n = 20
  assert_eq(b.value("Main", 0, 0).display(), "15")
  assert_eq(calls, 3)
  b.refresh_today()
  assert_eq(b.value("Main", 0, 0).display(), "30")
  ignore(b.set("Sales", 3, 2, ""))
  assert_eq(b.value("Main", 0, 0).display(), "20")
  ignore(b.set("Main", 0, 0, "=TODAY()+D2"))
  assert_eq(b.value("Main", 0, 0).display(), "20")
  ignore(b.set("Sales", 4, 2, "100"))
  assert_eq(b.value("Main", 0, 0).display(), "20")
  assert_eq(calls, 6)
}

///|
test "hostile formulas are bounded and prefix totals reflect intervening edits" {
  let b = book()
  for
    f in [
      "=1+" + "1+".repeat(5000),
      "=" + "(".repeat(100) + "1" + ")".repeat(100),
      "=SUM(A1:",
      "=\"",
      "='!A1",
      "=1/",
    ] {
    ignore(b.set("Main", 0, 0, f))
    assert_true(b.value("Main", 0, 0) == Error(Value))
  }
  for i in 0..<100 {
    ignore(b.set("Main", i, 0, "1"))
    ignore(b.set("Main", i, 1, "=SUM(A$1:A\{i+1})"))
    assert_true(b.value("Main", i, 1) == Number((i + 1).to_double()))
  }
  ignore(b.set("Main", 50, 0, "2"))
  assert_true(b.value("Main", 99, 1, budget=10) == Pending)
  assert_true(b.value("Main", 99, 1) == Number(101))
}

///|
test "a range used as a cell is scalar on cold and warm reads" {
  let b = book()
  ignore(b.set("Main", 0, 0, "1"))
  ignore(b.set("Main", 1, 0, "2"))
  ignore(b.set("Main", 0, 1, "=A1:A2"))
  for i in 0..<2 {
    ignore(b.set("Main", i, 2, "=SUM(B1)"))
    assert_true(b.value("Main", i, 2) == Number(1))
  }
  assert_true(b.add_sheet("Q1!"))
  assert_true(b.rename_sheet("Q1!", "成本"))
  ignore(b.set("成本", 0, 0, "TRUE"))
  ignore(b.set("成本", 1, 0, "FALSE"))
  ignore(b.set("Main", 0, 3, "=AND('成本'!A1:A2)"))
  assert_true(b.value("Main", 0, 3) == Boolean(false))
}
