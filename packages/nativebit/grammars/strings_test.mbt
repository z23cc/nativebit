///|
test "PHP attributes contain expressions" {
  expect_ink(
    @grammars.php,
    "#[Assert\\IsTrue(message: 'The password cannot match your given name')]",
    "password",
    Some(Literal),
  )
}

///|
test "PHP short interpolation" {
  expect_ink(@grammars.php, "echo \"Hello $name\";", "name", None)
}

///|
test "PHP heredoc interpolation" {
  expect_ink(@grammars.php, "echo <<<EOF\nHello $name\nEOF;", "name", None)
}

///|
test "PHP nowdoc" {
  expect_ink(
    @grammars.php,
    "echo <<<'EOF'\nHello $name\nEOF;",
    "name",
    Some(Literal),
  )
}

///|
test "PHP braced interpolation" {
  expect_ink(@grammars.php, "echo \"Hello {$name}\";", "name", None)
}

///|
test "Ruby percent arrays" {
  expect_ink(@grammars.ruby, "%w[foo bar]", "foo", Some(Literal))
}

///|
test "Ruby symbol arrays" {
  expect_ink(@grammars.ruby, "%i[foo bar]", "bar", Some(Literal))
}

///|
test "Ruby percent literals nest" {
  expect_ink(@grammars.ruby, "%(foo (x) end)", "end", Some(Literal))
}

///|
test "Ruby quoted percent" {
  expect_ink(@grammars.ruby, "%q!foo #{ 42 }!", "42", Some(Literal))
}

///|
test "Ruby interpolated percent" {
  expect_ink(@grammars.ruby, "%Q!foo #{ 42 }!", "42", Some(Number))
}

///|
test "Ruby document" {
  expect_ink(
    @grammars.ruby,
    "=begin foo\nfoo bar baz\n=end",
    "baz",
    Some(Comment),
  )
}

///|
test "Ruby heredoc expression" {
  expect_ink(
    @grammars.ruby,
    "msg = <<-HTML\n<h4>#{bar}</h4>\nHTML",
    "bar",
    None,
  )
}

///|
test "Ruby method after opener" {
  expect_ink(
    @grammars.ruby,
    "message = <<-MESSAGE.chomp\nx\nMESSAGE",
    "chomp",
    Some(Property),
  )
}

///|
test "Ruby backtick command" {
  expect_ink(
    @grammars.ruby,
    "version = `#{MAVERICKS_PKG_PATH}/usr/bin/clang --version`",
    "MAVERICKS_PKG_PATH",
    Some(Constant),
  )
}

///|
test "Ruby shifts are not heredocs" {
  expect_ink(
    @grammars.ruby,
    "@b<<1;b2c end\n# Regexes",
    "Regexes",
    Some(Comment),
  )
}

///|
test "Ruby method name is not a command" {
  expect_ink(
    @grammars.ruby,
    "def `(expression)\n# Regexes",
    "Regexes",
    Some(Comment),
  )
}

///|
test "C continuation" {
  expect_ink(
    @grammars.c,
    "\"array:\\\n0x00000000, 0x00000000,\\n\"",
    "0x00000000",
    Some(Literal),
  )
}

///|
test "C++ user delimiter" {
  expect_ink(
    @grammars.cpp,
    "R\"\"\"\"(raw string with\n\"quotes\" here)\"\"\"\"",
    "here",
    Some(Literal),
  )
}

///|
test "C include" {
  expect_ink(@grammars.c, "# include <stdint.h>", "stdint", Some(Literal))
}

///|
test "Objective C import" {
  expect_ink(
    @grammars.objective_c,
    "#import <Use/GTLT.h>",
    "Use",
    Some(Literal),
  )
}

///|
test "C sharp verbatim" {
  expect_ink(
    @grammars.csharp,
    "@\"\n\"\"she says \\\"\" is not an escaped character in verbatimstrings\"\"\n\";",
    "escaped",
    Some(Literal),
  )
}

///|
test "C sharp raw count" {
  expect_ink(
    @grammars.csharp,
    "\"\"\"\"\nSome have \"\"\"quoted text\"\"\" in them. \\\"\n\"\"\"\";",
    "quoted",
    Some(Literal),
  )
}

///|
test "C sharp nested verbatim interpolation" {
  expect_ink(@grammars.csharp, "$@\"\n\"\"{nested}\"\"\n\"", "nested", None)
}

///|
test "Kotlin field" {
  expect_ink(
    @grammars.kotlin,
    "println(\"Current residents: $field\")",
    "field",
    None,
  )
}

///|
test "Scala short hole" {
  expect_ink(@grammars.scala, "s\"Hello, $name\"", "name", None)
}

///|
test "Dart short hole" {
  expect_ink(@grammars.dart, "print('$prefix $name');", "prefix", None)
}

///|
test "Swift expression" {
  expect_ink(
    @grammars.swift,
    "\"\\(items.count) items in the stack\"",
    "items",
    None,
  )
}

///|
test "Swift hash multiline" {
  expect_ink(
    @grammars.swift,
    "#\"\"\"\nDefaults.publisher(\\#(expression))\n\"\"\"#",
    "expression",
    None,
  )
}

///|
test "Python format fill" {
  expect_ink(@grammars.python, "f'input={value!s:#06x}'", "#06x", Some(Literal))
}

///|
test "JavaScript shebang" {
  expect_ink(@grammars.javascript, "#!/usr/bin/env node", "node", Some(Comment))
}

///|
test "JavaScript adjacent division and regular expression" {
  expect_ink(
    @grammars.javascript,
    "a = /regex//2/1; //syntactically correct",
    "2",
    Some(Number),
  )
}

///|
test "TypeScript division after increment" {
  expect_ink(@grammars.typescript, "x++ / y / 2", "y", None)
}

///|
test "MoonBit expression" {
  expect_ink(@grammars.moonbit, "\"\\{err}\"", "err", None)
}

///|
test "Scala Unicode character escapes" {
  expect_ink(@grammars.scala, "'\\u1234'", "1234", Some(Literal))
}

///|
test "Scala triple quotes end before a comment" {
  expect_ink(
    @grammars.scala,
    "\"\"\"test: one \", two \"\", three \"\"\"\"\"\" // comment",
    "comment",
    Some(Comment),
  )
}

///|
test "a Python lambda colon is not a format specifier" {
  expect_ink(@grammars.python, "f'{(lambda x: x*2)(3)}'", "2", Some(Number))
}

///|
test "Python format fields can be nested" {
  expect_ink(@grammars.python, "f'{n:{width}}'", "width", None)
}

///|
test "JS template dollars require braces" {
  expect_ink(@grammars.javascript, "`$name`", "name", Some(Literal))
}

///|
test "PHP line comments stop at a closing tag" {
  expect_ink(@grammars.php, "<?= // ?>", "?>", None)
}

///|
test "a PHP attribute can contain a line comment" {
  expect_ink(
    @grammars.php,
    "#[\n  // something ]\n  Foo\n]",
    "something",
    Some(Comment),
  )
}

///|
test "MoonBit bytes" {
  expect_ink(@grammars.moonbit, "b\"zip \"", "b", Some(Literal))
}

///|
test "C sharp interpolated raw with repeated brace delimiter" {
  expect_ink(
    @grammars.csharp,
    "$$\"\"\"single {x} double {{v}} tail\"\"\"",
    "}}",
    None,
  )
}

///|
test "Scala with a plain string has no variable expansion" {
  expect_ink(@grammars.scala, "\"$name\"", "name", Some(Literal))
}

///|
test "Ruby append does not hide the following comment" {
  expect_ink(@grammars.ruby, "list<<item\n# Regexes", "Regexes", Some(Comment))
}

///|
test "spliced C line comments continue onto the next physical line" {
  for lang in [@grammars.c, @grammars.cpp] {
    expect_ink(lang, "// splice \\\nnext\nint number;", "next", Some(Comment))
    expect_ink(lang, "// splice \\\nnext\nint number;", "int", Some(TypeName))
  }
}

///|
test "an empty intervening line ends a spliced C string" {
  expect_ink(@grammars.c, "\"first\\\n\n// note", "note", Some(Comment))
}

///|
test "a PHP heredoc ending inside a list leaves the next line in code" {
  expect_ink(@grammars.php, "[<<<EOF\ntext\nEOF,\n42]", "42", Some(Number))
}

///|
test "indented and terminated heredocs do not treat embedded labels as closers" {
  expect_ink(
    @grammars.php,
    "<<<EOF\n{$name} EOF\ntext\nEOF;",
    "text",
    Some(Literal),
  )
}
