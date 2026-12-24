///|
test "lookup and explicit language agree, unknown text stays plain" {
  for name in ["src/FILE.RS", "rs", "rust", "C:\\dev\\lib.rs"] {
    assert_eq(@grammars.find(name).name, "rust")
  }
  assert_eq(@grammars.find("a.svg").name, "xml")
  assert_true(@grammars.find("unknown").scanner().line("42", 0).0.is_empty())
}

///|
test "every grammar preserves ordered UTF-16 ranges and cached suffixes across edits" {
  let pieces = [
    "x", "😀", "/*", "*/", "'", "\"", "\"\"\"", "`", "${", "}", "{", "\\", "//",
    "12", "#", "<<EOF", "EOF", "<p>", "</p>", "if ", "_", " ", "r#\"", "\"#", "<script>",
    "</script>", "\t", "<!--", "-->", "```", "[=[", "]=]", "(*", "*)", "#=", "=#",
    "\\",
  ]
  let mut seed = 1234567U
  fn pick(n : Int32) -> Int32 {
    seed = seed * 1664525U + 1013904223U
    ((seed >> 8) % n.reinterpret_as_uint()).reinterpret_as_int()
  }
  for
    name in [
      "js", "ts", "jsx", "tsx", "json", "jsonc", "py", "rs", "go", "c", "cpp", "cs",
      "java", "kt", "swift", "m", "rb", "php", "dart", "scala", "html", "css", "scss",
      "svg", "mbt", "markdown", "yaml", "toml", "ini", "sql", "bash", "powershell",
      "dockerfile", "makefile", "cmake", "diff", "graphql", "protobuf", "lua", "perl",
      "r", "julia", "haskell", "ocaml", "fsharp", "elixir", "erlang", "clojure",
      "zig", "nix", "terraform", "glsl", "wgsl", "hlsl", "latex",
    ] {
    let g = @grammars.find(name)
    assert_true(g.name != "")
    let lexer = g.scanner()
    let lines = Array::makei(36, _ => {
      Array::makei(pick(12), _ => pieces[pick(pieces.length())]).join("")
    })
    let states = [0]
    for line in lines {
      states.push(lexer.line(line[:], states.last().unwrap()).1)
    }
    for iteration = 0; iteration < 6; iteration = iteration + 1 {
      let at = pick(lines.length())
      lines[at] = pieces[pick(pieces.length())] + pieces[pick(pieces.length())]
      let fresh = g.scanner()
      let mut full = 0
      for i, line in lines {
        let (expected, next) = fresh.line(line[:], full)
        full = next
        if i < at {
          continue
        }
        let (tokens, after) = lexer.line(line[:], states[i])
        assert_eq(tokens, expected, msg=name)
        states[i + 1] = after
        let mut cursor = 0
        for t in tokens {
          assert_true(
            cursor <= t.start && t.start < t.end && t.end <= line.length(),
          )
          cursor = t.end
        }
      }
    }
  }
}

///|
test "JSX and embedded code resume after nested quotes, templates and comments" {
  for
    (g, head, tail) in [
      (@grammars.jsx, "<p x=\"y\">{`a${foo({v: `b${", "42}`})}`}</p>"),
      (@grammars.html, "<script>const x = /*", " */ 42;</script>"),
      (@grammars.html, "<style>/*", " */ p{font-size:42px}</style>"),
      (@grammars.rust, "/* /* */", " */ 42"),
      (@grammars.rust, "r##\"a\"#", "\"## 42"),
      (@grammars.python, "f\"\"\"price", "{42}\"\"\""),
      (@grammars.go, "`raw", "\\` 42"),
    ] {
    let scanner = g.scanner()
    let state = scanner.line(head[:], 0).1
    assert_true(state > 0, msg=head)
    assert_eq(scanner.line("a".repeat(8193)[:], state).1, state)
    let (tokens, last) = scanner.line(tail[:], state)
    assert_true(tokens.iter().any(t => t.kind is Number), msg=head)
    assert_eq(last, 0, msg=head)
  }
  for (lang, start) in [(@grammars.ruby, "<<~TEXT"), (@grammars.php, "<<<TEXT")] {
    let scan = lang.scanner()
    let state = scan.line(start[:], 0).1
    assert_true(scan.line("hi", state).0[0].kind is Literal)
    assert_eq(scan.line("  TEXT;", state).1, 0)
  }
}

///|
test "overflow cannot turn a closing delimiter into a new multiline string" {
  for
    (g, head) in [
      (@grammars.rust, "r" + "#".repeat(64) + "\""),
      (@grammars.lua, "[" + "=".repeat(63) + "["),
      (@grammars.markdown, "`".repeat(65)),
      (@grammars.bash, "<<" + "A".repeat(65)),
      (@grammars.julia, "#=".repeat(17)),
      (@grammars.php, "<<<" + "X".repeat(65)),
      (@grammars.javascript, "`${".repeat(8) + "`"),
    ] {
    let scanner = g.scanner()
    let mut state = scanner.line(head[:], 0).1
    assert_true(state < 0)
    for line in ["`", "\"", "return 42", "more text"] {
      let (tokens, next) = scanner.line(line[:], state)
      assert_false(tokens.iter().any(t => t.kind is Literal))
      state = next
    }
  }
}

///|
test "MoonBit permits alias names as identifiers" {
  let scan = @grammars.moonbit.scanner()
  let (tokens, _) = scan.line("let typealias = fnalias + traitalias", 0)
  assert_eq(tokens.length(), 1)
  assert_true(tokens[0].kind is Keyword)
}
