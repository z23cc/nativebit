///|
fn expect_ink(
  lang : @grammars.Language,
  src : String,
  field : String,
  want : @grammars.Kind?,
) -> Unit raise {
  let lexer = lang.scanner()
  let mut state = 0
  let mut found = false
  for s in src.split("\n") {
    let (tokens, next) = lexer.line(s, state)
    state = next
    if !found && s.find(field[:]) is Some(i) {
      found = true
      for j = i; j < i + field.length(); j = j + 1 {
        let actual = tokens
          .iter()
          .find_first(t => t.start <= j && j < t.end)
          .map(t => t.kind)
        assert_eq(actual, want, msg=src + " / " + field)
      }
    }
  }
  assert_true(found)
}

///|
test "facts 0 json Property" {
  expect_ink(@grammars.json, "{\"key\": 2}", "\"key\"", Some(Property))
}

///|
test "facts 1 json Comment" {
  expect_ink(@grammars.json, "// note", "// note", Some(Comment))
}

///|
test "facts 2 jsx Comment" {
  expect_ink(
    @grammars.jsx,
    "<Item // note\n x={42}/>",
    "// note",
    Some(Comment),
  )
}

///|
test "facts 3 tsx Comment" {
  expect_ink(
    @grammars.tsx,
    "<Item a={1 // note\n} />",
    "// note",
    Some(Comment),
  )
}

///|
test "facts 4 css Property" {
  expect_ink(
    @grammars.css,
    ".card#total:hover { margin-top: 2px; }",
    "margin-top",
    Some(Property),
  )
}

///|
test "facts 5 scss Number" {
  expect_ink(
    @grammars.scss,
    ".card#total:hover { margin-top: 2px; }",
    "2px",
    Some(Number),
  )
}

///|
test "facts 6 css Property" {
  expect_ink(@grammars.css, "p.card#total:hover {}", "card", Some(Property))
}

///|
test "facts 7 css Property" {
  expect_ink(@grammars.css, "p.card#total:hover {}", "total", Some(Property))
}

///|
test "facts 8 css Property" {
  expect_ink(@grammars.css, "p.card#total:hover {}", "hover", Some(Property))
}

///|
test "facts 9 css Tag" {
  expect_ink(@grammars.css, "p.card#total:hover {}", "p", Some(Tag))
}

///|
test "facts 10 scss Constant" {
  expect_ink(@grammars.scss, "p { display: block }", "block", Some(Constant))
}

///|
test "facts 11 html Literal" {
  expect_ink(@grammars.html, "<p data-id=abc>", "abc", Some(Literal))
}

///|
test "facts 12 xml Literal" {
  expect_ink(@grammars.xml, "<![CDATA[<b>]]>", "<b>", Some(Literal))
}

///|
test "facts 13 xml Property" {
  expect_ink(
    @grammars.xml,
    "<svg:path fill-opacity=\"1\"/>",
    "fill-opacity",
    Some(Property),
  )
}

///|
test "facts 14 html Tag" {
  expect_ink(
    @grammars.html,
    "<custom-element value=x>",
    "custom-element",
    Some(Tag),
  )
}

///|
test "facts 15 ruby Comment" {
  expect_ink(@grammars.ruby, "a = /['\"]/ # done", "# done", Some(Comment))
}

///|
test "facts 16 ruby Constant" {
  expect_ink(@grammars.ruby, "a = :hello", ":hello", Some(Constant))
}

///|
test "facts 17 ruby Literal" {
  expect_ink(@grammars.ruby, "a = /[a-z]/i", "/[a-z]/i", Some(Literal))
}

///|
test "facts 18 ruby plain" {
  expect_ink(@grammars.ruby, "value / 2", "/", None)
}

///|
test "facts 19 kotlin Literal" {
  expect_ink(
    @grammars.kotlin,
    "val s = \"\"\"x \" // text\"\"\"",
    "// text",
    Some(Literal),
  )
}

///|
test "facts 20 scala Literal" {
  expect_ink(
    @grammars.scala,
    "val s = s\"hello ${f(\"//\")}\"",
    "//",
    Some(Literal),
  )
}

///|
test "facts 21 cpp Number" {
  expect_ink(@grammars.cpp, "1'000'000", "1'000'000", Some(Number))
}

///|
test "facts 22 cpp Literal" {
  expect_ink(@grammars.cpp, "#include <vector>", "<vector>", Some(Literal))
}

///|
test "facts 23 dart plain" {
  expect_ink(@grammars.dart, "import dart.core;", "core", None)
}

///|
test "facts 24 java plain" {
  expect_ink(@grammars.java, "package app.public.services;", "services", None)
}

///|
test "facts 25 csharp plain" {
  expect_ink(@grammars.csharp, "namespace X.Y;", "Y", None)
}

///|
test "facts 26 typescript Property" {
  expect_ink(
    @grammars.typescript,
    "let o = {class: 1}",
    "class",
    Some(Property),
  )
}

///|
test "facts 27 javascript Property" {
  expect_ink(@grammars.javascript, "o.class", "class", Some(Property))
}

///|
test "facts 28 python Function" {
  expect_ink(@grammars.python, "len(s)", "len", Some(Function))
}

///|
test "facts 29 python Function" {
  expect_ink(@grammars.python, "print", "print", Some(Function))
}

///|
test "facts 30 rust Function" {
  expect_ink(@grammars.rust, "println!(\"ok\")", "println!", Some(Function))
}

///|
test "facts 31 rust TypeName" {
  expect_ink(@grammars.rust, "u32", "u32", Some(TypeName))
}

///|
test "facts 32 go TypeName" {
  expect_ink(@grammars.go, "string", "string", Some(TypeName))
}

///|
test "facts 33 java TypeName" {
  expect_ink(@grammars.java, "int", "int", Some(TypeName))
}

///|
test "facts 34 swift TypeName" {
  expect_ink(@grammars.swift, "Int", "Int", Some(TypeName))
}

///|
test "facts 35 c TypeName" {
  expect_ink(@grammars.c, "int", "int", Some(TypeName))
}

///|
test "facts 36 swift Property" {
  expect_ink(@grammars.swift, "send(to: x)", "to", Some(Property))
}

///|
test "facts 37 objective_c Property" {
  expect_ink(@grammars.objective_c, "[self send:v]", "send", Some(Property))
}

///|
test "facts 38 cpp Constant" {
  expect_ink(@grammars.cpp, "MAX_COUNT", "MAX_COUNT", Some(Constant))
}

///|
test "facts 39 javascript Literal" {
  expect_ink(
    @grammars.javascript,
    "let pattern = /foo/",
    "/foo/",
    Some(Literal),
  )
}

///|
test "facts 40 javascript plain" {
  expect_ink(@grammars.javascript, "count / item", "/", None)
}

///|
test "facts 41 csharp TypeName" {
  expect_ink(
    @grammars.csharp,
    "[Attr] class record {}",
    "record",
    Some(TypeName),
  )
}

///|
test "facts 42 rust Function" {
  expect_ink(@grammars.rust, "fn test(){}", "test", Some(Function))
}

///|
test "facts 43 python Function" {
  expect_ink(@grammars.python, "@cached", "cached", Some(Function))
}

///|
test "facts 44 rust Function" {
  expect_ink(@grammars.rust, "#[derive(Debug)]", "derive", Some(Function))
}

///|
test "facts 45 php plain" {
  expect_ink(@grammars.php, "$class = 1;", "class", None)
}

///|
test "facts 46 python plain" {
  expect_ink(@grammars.python, "def f(x: int):", "x", None)
}

///|
test "XML declarations and template script elements keep their tag rules" {
  expect_ink(
    @grammars.xml,
    "<?xml version=\"1.0\"?>",
    "version",
    Some(Property),
  )
  expect_ink(@grammars.html, "<!DOCTYPE html>", "DOCTYPE", Some(Tag))
  expect_ink(
    @grammars.html,
    "<script type='text/html'>\n<b class='badge'>x</b>\n</script>",
    "class",
    Some(Property),
  )
}

///|
test "Dart member references have no declaration color" {
  expect_ink(@grammars.dart, "Person(this.name);", "name", None)
  expect_ink(@grammars.dart, "Model.status", "status", None)
}

///|
test "nested comments retain the outer scope and embedded slashes stay literals" {
  for lang in [@grammars.kotlin, @grammars.scala] {
    expect_ink(
      lang,
      "/* outer /* inner */\ncall(\"text\")\n*/",
      "text",
      Some(Comment),
    )
    expect_ink(lang, "val x = \"// example\"", "// example", Some(Literal))
  }
}

///|
test "constant identifiers start with an uppercase letter" {
  expect_ink(@grammars.javascript, "😀 文本 FOO_1", "😀", None)
  expect_ink(@grammars.javascript, "😀 文本 FOO_1", "文本", None)
  expect_ink(@grammars.javascript, "😀 文本 FOO_1", "FOO_1", Some(Constant))
}
