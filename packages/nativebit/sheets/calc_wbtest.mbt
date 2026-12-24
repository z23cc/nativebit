///|
test "Calc differential table" {
  let b = Book::new(today=() => 45100)
  ignore(b.add_sheet("Data"))
  for
    i, row in [
      ["Amount", "Price", "Code", "Value"],
      ["3", "10", "A", "1"],
      ["7", "20", "B", "2"],
      ["", "30", "C", "3"],
      ["=1/0", "40", "D", "4"],
      ["TRUE", "50", "E", "5"],
      ["10", "60", "F", "6"],
      ["'7", "70", "G", "7"],
    ] {
    for j, t in row {
      ignore(b.set("Data", i, j, t))
    }
  }
  // These out-of-subset calls have a Calc result. Require the typed error
  // instead of accepting the result of a different format or search mode.
  let unsupported = [
    "TEXT(\"X\",\"0.00\")", "TEXT(42.55,2)", "TEXT(42.55,\"X\")", "TEXT(42.55,\"2\")",
    "TEXT(42.55,A4)", "TEXT(42.55,TRUE)", "TEXT(42.55,A2)", "TEXT(42.55,)", "MATCH(20,B2:B7,2)",
    "MATCH(20,B2:B7,\"2\")", "MATCH(20,B2:B7,A2)", "MATCH(5,B2:B7,-1)", "TEXT(45000,\"mm/dd\")",
    "TEXT(45000,\"yy-mm\")", "TEXT(5,\"$0.00\")",
  ]
  let mut n = 0
  for line in reference.split("\n") {
    let a = line.split("|").to_array()
    let f = a[0].to_owned()
    let expected = a[1].to_owned()
    ignore(b.set("Data", 20 + n, 12, "=" + f))
    let got = b.value("Data", 20 + n, 12)
    if unsupported.contains(f) {
      assert_true(got == Error(Value))
    } else {
      assert_eq(f + "|" + got.display(), f + "|" + expected)
    }
    n += 1
  }
  assert_eq(n, 812)
}

///|
test "IFERROR cannot hide a cycle from one of its members" {
  for order in [0, 1] {
    let b = Book::new()
    ignore(b.add_sheet("Test"))
    for j, f in ["=IFERROR(B1,5)", "=A1", "=IFERROR(A1,D1)", "=8+2"] {
      ignore(b.set("Test", 0, j, f))
    }
    assert_true(b.value("Test", 0, order) == Error(Cycle))
    assert_true(b.value("Test", 0, 1 - order) == Error(Cycle))
    assert_true(b.value("Test", 0, 2) == Number(10))
    ignore(b.set("Test", 0, 1, "=7"))
    assert_true(b.value("Test", 0, 2) == Number(7))
    ignore(b.set("Test", 0, 0, "=IFERROR(B1,D1)"))
    ignore(b.set("Test", 0, 1, "=A1"))
    ignore(b.set("Test", 0, 3, "=6+4"))
    assert_true(b.value("Test", 0, 0) == Error(Cycle))
    assert_true(b.value("Test", 0, 3) == Number(10))
  }
}

///|
test "SUMIF invalidates edits in the implicit range and copies source spelling" {
  let b = Book::new()
  ignore(b.add_sheet("Data"))
  for i in 0..<3 {
    ignore(b.set("Data", i, 0, "5"))
    ignore(b.set("Data", i, 1, "2"))
  }
  ignore(b.set("Data", 0, 2, "=SUMIF(A1:A3,5,B1)"))
  assert_true(b.value("Data", 0, 2) == Number(6))
  ignore(b.set("Data", 2, 1, "3"))
  assert_true(b.value("Data", 0, 2) == Number(7))
  assert_true(b.copy("Data", 0, 2, 1, 2))
  assert_eq(b.input("Data", 1, 2), "=SUMIF(A2:A4,5,B2)")
  for i, x in ["NaN", "Infinity", "1_000", "-Infinity"] {
    ignore(b.set("Data", i, 3, x))
    assert_true(b.value("Data", i, 3) == Text(x))
  }
  ignore(b.set("Data", 0, 4, "=Z9"))
  ignore(b.set("Data", 1, 4, "=COUNTA(E1)"))
  assert_true(b.value("Data", 1, 4) == Number(1))
}

///|
test "patterns outside the supported subset do not silently produce numbers" {
  let b = Book::new()
  ignore(b.add_sheet("Data"))
  for
    f in [
      "=COUNTIF(B1:B5,\"*\" )", "=SUMIF(B1:B5,\"a?\")", "=TEXT(5,\"$0.00\")", "=MATCH(4,A2:A4,-1)",
    ] {
    assert_true(b.set("Data", 0, 0, f))
    assert_true(b.value("Data", 0, 0) == Error(Value))
  }
}

///|
test "overlapping cycles share one result, including a returned sibling" {
  for i in 0..<3 {
    let b = Book::new()
    ignore(b.add_sheet("Data"))
    for j, f in ["=B1+C1", "=A1", "=IFERROR(B1,5)", "=IFERROR(A1,6)"] {
      ignore(b.set("Data", 0, j, f))
    }
    assert_true(b.value("Data", 0, i) == Error(Cycle))
    for j in 0..<3 {
      assert_true(b.value("Data", 0, j) == Error(Cycle))
    }
    assert_true(b.value("Data", 0, 3) == Number(6))
    ignore(b.set("Data", 0, 1, "1"))
    assert_true(b.value("Data", 0, 0) == Number(2))
  }
}
