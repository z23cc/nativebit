///|
/// Standard output strings (not k* input) from infocmp -1 xterm-256color:
/// macOS and ncurses 6.5 misc/terminfo.src. Suffix 65 marks a different
/// expansion. tparm samples (2,4), color 19, rep ('X',3), sgr 1,1,1,0,1,1,0,0,1.
test "each advertised xterm-256color output has an effect or a named exception" {
  let caps : Array[(String, Bytes)] = [
    ("acsc", b"``aaffggiijjkkllmmnnooppqqrrssttuuvvwwxxyyzz{{||}}~~"),
    ("bel", b"\x07"),
    ("blink", b"\x1b[5m"),
    ("bold", b"\x1b[1m"),
    ("cbt", b"\x1b[Z"),
    ("civis", b"\x1b[?25l"),
    ("clear", b"\x1b[H\x1b[2J"),
    ("cnorm", b"\x1b[?12l\x1b[?25h"),
    ("cr", b"\r"),
    ("csr", b"\x1b[3;5r"),
    ("cub", b"\x1b[2D"),
    ("cub1", b"\x08"),
    ("cud", b"\x1b[2B"),
    ("cud1", b"\n"),
    ("cuf", b"\x1b[2C"),
    ("cuf1", b"\x1b[C"),
    ("cup", b"\x1b[3;5H"),
    ("cuu", b"\x1b[2A"),
    ("cuu1", b"\x1b[A"),
    ("cvvis", b"\x1b[?12;25h"),
    ("dch", b"\x1b[2P"),
    ("dch1", b"\x1b[P"),
    ("dim", b"\x1b[2m"),
    ("dl", b"\x1b[2M"),
    ("dl1", b"\x1b[M"),
    ("ech", b"\x1b[2X"),
    ("ed", b"\x1b[J"),
    ("el", b"\x1b[K"),
    ("el1", b"\x1b[1K"),
    ("flash", b"\x1b[?5h$<100/>\x1b[?5l"),
    ("home", b"\x1b[H"),
    ("hpa", b"\x1b[3G"),
    ("ht", b"\t"),
    ("hts", b"\x1bH"),
    ("ich", b"\x1b[2@"),
    ("il", b"\x1b[2L"),
    ("il1", b"\x1b[L"),
    ("ind", b"\n"),
    ("indn", b"\x1b[2S"),
    ("initc", b"\x1b]4;2;rgb:01/00/00\x1b\\"),
    ("invis", b"\x1b[8m"),
    ("is2", b"\x1b[!p\x1b[?3;4l\x1b[4l\x1b>"),
    ("mc0", b"\x1b[i"),
    ("mc4", b"\x1b[4i"),
    ("mc5", b"\x1b[5i"),
    ("meml", b"\x1bl"),
    ("memu", b"\x1bm"),
    ("mgc", b"\x1b[?69l"),
    ("nel", b"\x1bE"),
    ("oc", b"\x1b]104\x07"),
    ("op", b"\x1b[39;49m"),
    ("rc", b"\x1b8"),
    ("rep", b"X\x1b[2b"),
    ("rev", b"\x1b[7m"),
    ("ri", b"\x1bM"),
    ("rin", b"\x1b[2T"),
    ("ritm", b"\x1b[23m"),
    ("rmacs", b"\x1b(B"),
    ("rmam", b"\x1b[?7l"),
    ("rmcup", b"\x1b[?1049l"),
    ("rmcup65", b"\x1b[?1049l\x1b[23;0;0t"),
    ("rmir", b"\x1b[4l"),
    ("rmkx", b"\x1b[?1l\x1b>"),
    ("rmm", b"\x1b[?1034l"),
    ("rmso", b"\x1b[27m"),
    ("rmul", b"\x1b[24m"),
    ("rs1", b"\x1bc"),
    ("rs165", b"\x1bc\x1b]104\x07"),
    ("rs2", b"\x1b[!p\x1b[?3;4l\x1b[4l\x1b>"),
    ("sc", b"\x1b7"),
    ("setab", b"\x1b[48;5;19m"),
    ("setaf", b"\x1b[38;5;19m"),
    ("sgr", b"\x1b(0\x1b[0;1;2;4;7m"),
    ("sgr0", b"\x1b(B\x1b[m"),
    ("sitm", b"\x1b[3m"),
    ("smacs", b"\x1b(0"),
    ("smam", b"\x1b[?7h"),
    ("smcup", b"\x1b[?1049h"),
    ("smcup65", b"\x1b[?1049h\x1b[22;0;0t"),
    ("smglp", b"\x1b[?69h\x1b[3s"),
    ("smglr", b"\x1b[?69h\x1b[3;5s"),
    ("smgrp", b"\x1b[?69h\x1b[;3s"),
    ("smir", b"\x1b[4h"),
    ("smkx", b"\x1b[?1h\x1b="),
    ("smm", b"\x1b[?1034h"),
    ("smso", b"\x1b[7m"),
    ("smul", b"\x1b[4m"),
    ("tbc", b"\x1b[3g"),
    ("u6", b"\x1b[5;3R"),
    ("u7", b"\x1b[6n"),
    ("u8", b"\x1b[?1;2c"),
    ("u9", b"\x1b[c"),
    ("vpa", b"\x1b[3d"),
  ]
  for (name, code) in caps {
    let t = Terminal::new(6, 20, scrollback=2)
    t.feed(b"top\r\nabcdefgh\r\n0123456789\r\nlast\x1b[2;4H")
    match name {
      "acsc" | "u6" | "u8" => continue // maps and input patterns
      "mc0" | "mc4" | "mc5" | "initc" | "oc" => continue // printer and palette changes
      "bel" | "flash" | "blink" | "invis" => continue // presentation effects
      "meml" | "memu" | "smm" | "rmm" => continue // memory lock and eight-bit meta
      "mgc" | "smglp" | "smglr" | "smgrp" => continue // horizontal margins
      "cnorm" | "cvvis" => t.feed(b"\x1b[?25l")
      "rc" => t.feed(b"\x1b7\x1b[H")
      "rmacs" => t.feed(b"\x1b(0")
      "smam" | "rs2" | "is2" => t.feed(b"\x1b[?7l")
      "rmcup" | "rmcup65" => t.feed(b"\x1b[?1049h")
      "rmkx" => t.feed(b"\x1b[?1h")
      "rmir" => t.feed(b"\x1b[4h")
      "op" | "rmso" | "rmul" | "ritm" | "sgr0" => t.feed(b"\x1b[31;7;4;3m")
      _ => ()
    }
    let state = () => {
      (
        t.cursor(),
        t.transcript(),
        t.visible,
        t.style,
        t.graphics,
        t.autowrap,
        t.insert,
        t.modes.application_cursor,
        t.tabs[3],
        t.tabs[8],
        t.margin,
        t.saved_row,
        t.replies,
      )
    }
    let before = state()
    t.feed(code)
    assert_true(before != state(), msg=name)
  }
}

///|
test "ACS, REP, custom tabs, wrap, soft reset and legacy screens" {
  let t = Terminal::new(3, 12)
  t.feed(b"\x1b(0lq\x1b[2bk\x1b(Bq")
  assert_eq(t.transcript()[0], "┌───┐q")
  t.feed(b"\x1b[3g\x1b[5G\x1bH\r\t")
  assert_eq(t.cursor(), (0, 4))
  t.feed(b"\x1b[12G\x1b[Z")
  assert_eq(t.cursor(), (0, 4))
  t.feed(b"\x1b[?7l\x1b[12GAB\x1b[!pCD")
  assert_eq(t.transcript(), ["┌───┐q     C", "D", ""])
  for code in [b"\x1b[?47h", b"\x1b[?1047h"] {
    t.feed(code)
    assert_true(t.alternate())
    t.feed(b"\x1b[?47l")
    assert_false(t.alternate())
  }
}

///|
test "REP is limited to a row and saved cursors restore charset and autowrap" {
  let t = Terminal::new(3, 4)
  t.feed(b"A\x1b[9999b")
  assert_eq(t.transcript(), ["AAAA", "A", ""])
  t.feed(b"\x1b[H\x1b[?7l\x1b(0\x1b7\x1b(B\x1b[?7h\x1b8lqqqk")
  assert_eq(t.transcript(), ["┌──┐", "A", ""])
  t.feed(b"\x1b[?1049h\x1b(B\x1b[?7h\x1b[?1049l")
  assert_true(t.graphics && !t.autowrap)
  t.feed(b"\r\xe7\x95\x8c\r")
  assert_eq(t.cursor_width(), 2)
}
