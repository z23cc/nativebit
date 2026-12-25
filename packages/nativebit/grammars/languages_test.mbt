///|
test "source paths and aliases select the same grammar as the picker" {
  for
    (path, name) in [
      ("README.md", "markdown"),
      ("a.YML", "yaml"),
      ("Cargo.toml", "toml"),
      ("user.ini", "ini"),
      ("db.sql", "sql"),
      (".bashrc", "bash"),
      ("run.ps1", "powershell"),
      ("api/Dockerfile", "dockerfile"),
      ("lib/Makefile", "makefile"),
      ("C:\\src\\CMakeLists.txt", "cmake"),
      ("doc.patch", "diff"),
      ("query.gql", "graphql"),
      ("order.proto", "protobuf"),
      ("cfg.lua", "lua"),
      ("files.pl", "perl"),
      ("data.R", "r"),
      ("a.jl", "julia"),
      ("a.hs", "haskell"),
      ("a.ml", "ocaml"),
      ("F#", "fsharp"),
      ("a.exs", "elixir"),
      ("app.erl", "erlang"),
      ("a.clj", "clojure"),
      ("file.zig", "zig"),
      ("shell.nix", "nix"),
      ("env.tf", "terraform"),
      ("a.vert", "glsl"),
      ("a.wgsl", "wgsl"),
      ("a.hlsli", "hlsl"),
      ("book.tex", "latex"),
    ] {
    assert_eq(@grammars.find(path).name, name)
  }
}

///|
test "only auto dispatches Markdown fences and the fence closes even in a nested quote" {
  for scanner in [@grammars.markdown.scanner(), @grammars.find("md").scanner()] {
    let (_, s) = scanner.line("```rust", 0)
    assert_true(scanner.line("// foo", s).0.is_empty())
    assert_eq(scanner.line("```", s).1, 0)
    assert_true(scanner.line("# title", s).0.is_empty())
  }
  let lexer = @grammars.auto.scanner(path="README.md")
  let (_, s) = lexer.line(" ~~~rs", 0)
  assert_true(lexer.line("// foo", s).0[0].kind is Comment)
  let (_, q) = lexer.line("/*", s)
  assert_eq(lexer.line("  ~~~~", q).1, 0)
  let (_, u) = lexer.line("```unknown", 0)
  assert_true(lexer.line("let x = 42", u).0.is_empty())
  let (_, y) = lexer.line("```yml", 0)
  let (_, a) = lexer.line("key: |", y)
  let (body, b) = lexer.line("  # text", a)
  assert_true(body[0].kind is Literal)
  assert_true(lexer.line("# comment", b).0[0].kind is Comment)
  let (_, html) = lexer.line("```html", 0)
  let (_, js) = lexer.line("<script>", html)
  assert_true(lexer.line("// foo", js).0[0].kind is Comment)
  assert_eq(lexer.line("```", js).1, 0)
}

///|
test "matching bracket counts, multiline scalars and documentation regions" {
  expect_ink(@grammars.lua, "--[=[\n]] note\n]=]", "note", Some(Comment))
  expect_ink(
    @grammars.cmake,
    "set(a [==[\n# text\n]==])",
    "text",
    Some(Literal),
  )
  expect_ink(
    @grammars.graphql,
    "\"\"\"A\n# title\n\"\"\"",
    "title",
    Some(Literal),
  )
  expect_ink(@grammars.toml, "doc = '''\n# title\n'''", "title", Some(Literal))
  expect_ink(
    @grammars.latex,
    "\\begin{verbatim}\n% plain\n\\end{verbatim}\n% note",
    "note",
    Some(Comment),
  )
  expect_ink(@grammars.markdown, "# Heading", "Heading", Some(TypeName))
  expect_ink(@grammars.ini, "[site]\nurl = 12", "site", Some(TypeName))
  expect_ink(
    @grammars.perl,
    "=head1 NAME\nhello\n=cut\nprint 12;",
    "hello",
    Some(Comment),
  )
  expect_ink(
    @grammars.perl,
    "=head1 NAME\nhello\n=cut\nprint 12;",
    "12",
    Some(Number),
  )
  expect_ink(@grammars.diff, "@@ -1 +1 @@\n+cost", "cost", Some(Constant))
  expect_ink(@grammars.sql, "SeLeCt x FROM prices", "SeLeCt", Some(Keyword))
}

///|
test "here terminators end their own literals and hashes inside words stay local" {
  for
    lang in [
      @grammars.bash, @grammars.perl, @grammars.dockerfile, @grammars.terraform,
    ] {
    expect_ink(lang, "cat <<EOF\n# body\nEOF\n# note", "body", Some(Literal))
    expect_ink(lang, "cat <<EOF\n# body\nEOF\n# note", "note", Some(Comment))
  }
  expect_ink(@grammars.bash, "echo foo#bar\ncat <<<hello\n# note", "bar", None)
  expect_ink(@grammars.bash, "cat <<<hello\n# note", "note", Some(Comment))
  expect_ink(
    @grammars.powershell,
    "@\"\n# body\n\"@ | Out-File\n# note",
    "note",
    Some(Comment),
  )
  expect_ink(@grammars.makefile, "ifeq (1,1)\nendif", "endif", Some(Keyword))
  expect_ink(@grammars.clojure, "(int \\;) ; note", ")", None)
}

///|
test "nested comments and escaped delimiters preserve following code" {
  for lang in [@grammars.fsharp, @grammars.ocaml] {
    expect_ink(lang, "(* (* inside *) outside *)", "outside", Some(Comment))
    expect_ink(lang, "let f = (*)\nlet n = 1", "1", Some(Number))
  }
  expect_ink(
    @grammars.haskell,
    "{- {- inside -} outside -}",
    "outside",
    Some(Comment),
  )
  expect_ink(
    @grammars.julia,
    "#= #= inside =# outside =#",
    "outside",
    Some(Comment),
  )
  for
    lang in [
      @grammars.glsl, @grammars.hlsl, @grammars.wgsl, @grammars.protobuf, @grammars.zig,
    ] {
    expect_ink(lang, "// note", "note", Some(Comment))
  }
  for lang in [@grammars.erlang, @grammars.elixir, @grammars.r, @grammars.nix] {
    expect_ink(lang, "\"# % hello\"", "hello", Some(Literal))
  }
}

///|
test "shell arithmetic shifts leave subsequent lines in code" {
  for lang in [@grammars.bash, @grammars.dockerfile] {
    expect_ink(lang, "echo $((x << n))\n# note", "note", Some(Comment))
    expect_ink(lang, "echo $(((x + y)\n << n))\n# note", "note", Some(Comment))
    expect_ink(
      lang,
      "cat $((x << n)) <<EOF\n# body\nEOF",
      "body",
      Some(Literal),
    )
  }
}
