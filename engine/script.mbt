///|
/// Deterministic line-based `--script` DSL compiler (`docs/phase2-spec.md` §5).
/// Zero generics and zero closures (R1/R2/R3): parses scripts into `ScriptFrame`s whose in-ring
/// events are encoded strictly via `encode_event_ring` (single binary writer).
#derive(Eq, Debug)
pub(all) enum ScriptSubmitSpec {
  Accepted
  Retry
  NeedFull(Int32, Int32, Float)
  NeedReshape
}

///|
#derive(Eq, Debug)
pub(all) enum ScriptOp {
  Paste(String)
  ScrollTo(UInt64, Double, Double)
  StreamReplace(UInt32, UInt64, UInt64, String)
  StreamAppend(UInt32, UInt64, UInt64, String)
  StreamCancel(UInt32, UInt64)
}

///|
#derive(Eq, Debug)
pub(all) struct ScriptFrame {
  now_ns : UInt64
  submit : ScriptSubmitSpec
  ops : Array[ScriptOp]
  ring_bytes : FixedArray[Byte]
}

///|
#derive(Eq, Debug)
pub suberror ScriptParseError {
  CarriageReturnNotAllowed(Int32)
  MissingFrameHeader(Int32)
  UnknownCommand(Int32, String)
  InvalidSyntax(Int32, String)
  DuplicateField(Int32, String)
  OutOfBandAfterInRing(Int32)
  DuplicatePasteInFrame(Int32)
  NonMonotonicTimestamp(Int32)
  RingEncodeFailed(Int32, EventEncodeError)
}

///|
priv enum ScriptTok {
  Word(String)
  Str(String)
  Sep // `;;`
}

///|
fn hex_val(cu : Int32) -> Int32 {
  if cu >= 48 && cu <= 57 {
    cu - 48
  } else if cu >= 65 && cu <= 70 {
    cu - 65 + 10
  } else if cu >= 97 && cu <= 102 {
    cu - 97 + 10
  } else {
    -1
  }
}

///|
/// Quote-aware tokenizer that parses `"..."` string literals BEFORE splitting `;;`,
/// supporting only the frozen escape set `\\`, `\"`, `\n`, `\t`, `\u{XXXX}`.
fn tokenize_script_line(
  line : String,
  line_no : Int32,
) -> Array[ScriptTok] raise ScriptParseError {
  let toks : Array[ScriptTok] = []
  let len = line.length()
  let mut i = 0
  while i < len {
    let cu = line.code_unit_at(i).to_int()
    if cu == 32 || cu == 9 {
      i = i + 1
      continue
    }
    if cu == 35 {
      // '#' comment outside quotes terminates the line
      break
    }
    if cu == 59 {
      if i + 1 < len && line.code_unit_at(i + 1).to_int() == 59 {
        toks.push(Sep)
        i = i + 2
        continue
      }
      raise InvalidSyntax(line_no, "single ';' is not allowed; use ';;'")
    }
    if cu == 34 {
      let (s, next_i) = parse_quoted_string(line, i, line_no)
      toks.push(Str(s))
      i = next_i
      continue
    }
    // Word token, possibly `key="value"` (merged quote-aware!)
    let start = i
    let mut eq_quote = -1
    while i < len {
      let c = line.code_unit_at(i).to_int()
      if c == 32 || c == 9 {
        break
      }
      if c == 59 && i + 1 < len && line.code_unit_at(i + 1).to_int() == 59 {
        break
      }
      if c == 34 {
        if i > start && line.code_unit_at(i - 1).to_int() == 61 {
          eq_quote = i
          break
        } else {
          raise InvalidSyntax(line_no, "unexpected quote inside token")
        }
      }
      i = i + 1
    }
    if eq_quote >= 0 {
      let prefix = line.unsafe_substring(start~, end=eq_quote)
      let (val, next_i) = parse_quoted_string(line, eq_quote, line_no)
      // Emit `key=` word followed by `Str(val)` so key-value parser handles both cleanly
      toks.push(Word(prefix))
      toks.push(Str(val))
      i = next_i
    } else {
      toks.push(Word(line.unsafe_substring(start~, end=i)))
    }
  }
  toks
}

///|
fn parse_quoted_string(
  line : String,
  open_quote : Int32,
  line_no : Int32,
) -> (String, Int32) raise ScriptParseError {
  let len = line.length()
  let sb = StringBuilder()
  let mut i = open_quote + 1
  while i < len {
    let cu = line.code_unit_at(i).to_int()
    if cu == 34 {
      return (sb.to_string(), i + 1)
    }
    if cu == 92 {
      if i + 1 >= len {
        raise InvalidSyntax(line_no, "unterminated escape sequence")
      }
      let esc = line.code_unit_at(i + 1).to_int()
      if esc == 92 {
        sb.write_char('\\')
        i = i + 2
      } else if esc == 34 {
        sb.write_char('"')
        i = i + 2
      } else if esc == 110 {
        sb.write_char('\n')
        i = i + 2
      } else if esc == 116 {
        sb.write_char('\t')
        i = i + 2
      } else if esc == 117 {
        // \u{XXXX}
        if i + 2 >= len || line.code_unit_at(i + 2).to_int() != 123 {
          raise InvalidSyntax(line_no, "expected '\\u{HEX}'")
        }
        let mut j = i + 3
        let mut cp = 0
        let mut digits = 0
        while j < len && line.code_unit_at(j).to_int() != 125 {
          let hv = hex_val(line.code_unit_at(j).to_int())
          if hv < 0 || digits >= 6 {
            raise InvalidSyntax(line_no, "invalid hex in \\u{...}")
          }
          cp = (cp << 4) | hv
          digits = digits + 1
          j = j + 1
        }
        if j >= len ||
          digits == 0 ||
          cp > 0x10FFFF ||
          (cp >= 0xD800 && cp <= 0xDFFF) {
          raise InvalidSyntax(line_no, "invalid unicode scalar in \\u{...}")
        }
        sb.write_char(Int32::unsafe_to_char(cp))
        i = j + 1
      } else {
        raise InvalidSyntax(line_no, "unsupported escape sequence")
      }
    } else {
      // Preserve UTF-16 pairs verbatim
      if cu >= 0xD800 && cu <= 0xDBFF && i + 1 < len {
        let lo = line.code_unit_at(i + 1).to_int()
        if lo >= 0xDC00 && lo <= 0xDFFF {
          let cp = 0x10000 + ((cu - 0xD800) << 10) + (lo - 0xDC00)
          sb.write_char(Int32::unsafe_to_char(cp))
          i = i + 2
          continue
        }
      }
      if cu >= 0xD800 && cu <= 0xDFFF {
        raise InvalidSyntax(line_no, "lone surrogate in string literal")
      }
      sb.write_char(Int32::unsafe_to_char(cu))
      i = i + 1
    }
  }
  raise InvalidSyntax(line_no, "unterminated string literal")
}

///|
fn parse_u64_strict(
  s : String,
  line_no : Int32,
) -> UInt64 raise ScriptParseError {
  if s.length() == 0 {
    raise InvalidSyntax(line_no, "empty uint64")
  }
  let mut acc = 0UL
  let mut digits = 0
  for i = 0; i < s.length(); i = i + 1 {
    let cu = s.code_unit_at(i).to_int()
    if cu == 95 {
      // allow visual '_' separators like 1_000_000
      continue
    }
    if cu < 48 || cu > 57 {
      raise InvalidSyntax(line_no, "invalid uint64: " + s)
    }
    let d = (cu - 48).to_uint64()
    if acc > (18446744073709551615UL - d) / 10UL {
      raise InvalidSyntax(line_no, "uint64 overflow: " + s)
    }
    acc = acc * 10UL + d
    digits = digits + 1
  }
  if digits == 0 {
    raise InvalidSyntax(line_no, "invalid uint64: " + s)
  }
  acc
}

///|
fn parse_u32_strict(
  s : String,
  line_no : Int32,
) -> UInt32 raise ScriptParseError {
  let v = parse_u64_strict(s, line_no)
  if v > 4294967295UL {
    raise InvalidSyntax(line_no, "uint32 overflow: " + s)
  }
  v.to_uint()
}

///|
fn parse_i32_strict(
  s : String,
  line_no : Int32,
) -> Int32 raise ScriptParseError {
  if s.length() == 0 {
    raise InvalidSyntax(line_no, "empty int32")
  }
  let neg = s.code_unit_at(0).to_int() == 45
  let body = if neg { s.unsafe_substring(start=1, end=s.length()) } else { s }
  let mag = parse_u64_strict(body, line_no)
  if neg {
    if mag > 2147483648UL {
      raise InvalidSyntax(line_no, "int32 underflow: " + s)
    }
    if mag == 2147483648UL {
      -2147483648
    } else {
      -mag.to_int()
    }
  } else {
    if mag > 2147483647UL {
      raise InvalidSyntax(line_no, "int32 overflow: " + s)
    }
    mag.to_int()
  }
}

///|
fn parse_double_strict(
  s : String,
  line_no : Int32,
) -> Double raise ScriptParseError {
  if s.length() == 0 {
    raise InvalidSyntax(line_no, "empty number")
  }
  // Strip optional visual '_' separators before parsing
  let sb = StringBuilder()
  let mut has_digit = false
  for i = 0; i < s.length(); i = i + 1 {
    let cu = s.code_unit_at(i).to_int()
    if cu == 95 {
      continue
    }
    if cu >= 48 && cu <= 57 {
      has_digit = true
    } else if cu != 45 && cu != 43 && cu != 46 && cu != 101 && cu != 69 {
      raise InvalidSyntax(line_no, "invalid float: " + s)
    }
    sb.write_char(Int32::unsafe_to_char(cu))
  }
  if !has_digit {
    raise InvalidSyntax(line_no, "invalid float: " + s)
  }
  let clean = sb.to_string()
  let v = @string.parse_double(clean) catch {
    _ => raise InvalidSyntax(line_no, "invalid float: " + s)
  }
  if v.is_nan() || v.is_inf() {
    raise InvalidSyntax(line_no, "non-finite float: " + s)
  }
  v
}

///|
fn parse_float_strict(
  s : String,
  line_no : Int32,
) -> Float raise ScriptParseError {
  let d = parse_double_strict(s, line_no)
  let f = Float::from_double(d)
  if f.is_nan() || f.is_inf() {
    raise InvalidSyntax(line_no, "non-finite float32: " + s)
  }
  f
}

///|
fn parse_modifiers(
  s : String,
  line_no : Int32,
) -> UInt32 raise ScriptParseError {
  if s == "0" || s == "none" {
    return 0U
  }
  let mut mask = 0U
  let mut start = 0
  let len = s.length()
  while start <= len {
    let mut end = start
    while end < len && s.code_unit_at(end).to_int() != 43 {
      end = end + 1
    }
    let part = s.unsafe_substring(start~, end~)
    match part {
      "shift" => mask = mask | mod_shift
      "ctrl" => mask = mask | mod_ctrl
      "alt" => mask = mask | mod_alt
      "meta" => mask = mask | mod_meta
      _ => raise InvalidSyntax(line_no, "unknown modifier: " + part)
    }
    start = end + 1
  }
  mask
}

///|
fn parse_selector_code(
  s : String,
  line_no : Int32,
) -> UInt32 raise ScriptParseError {
  match s {
    "move_left" => sel_move_left
    "move_right" => sel_move_right
    "move_up" => sel_move_up
    "move_down" => sel_move_down
    "delete_backward" => sel_delete_backward
    "delete_forward" => sel_delete_forward
    "insert_newline" => sel_insert_newline
    "insert_tab" => sel_insert_tab
    "insert_backtab" => sel_insert_backtab
    "cancel_operation" => sel_cancel_operation
    "move_to_beginning_of_line" => sel_move_to_beginning_of_line
    "move_to_end_of_line" => sel_move_to_end_of_line
    "move_left_and_modify_selection" => sel_move_left_and_modify_selection
    "move_right_and_modify_selection" => sel_move_right_and_modify_selection
    "move_up_and_modify_selection" => sel_move_up_and_modify_selection
    "move_down_and_modify_selection" => sel_move_down_and_modify_selection
    "delete_word_backward" => sel_delete_word_backward
    "delete_word_forward" => sel_delete_word_forward
    "delete_to_beginning_of_line" => sel_delete_to_beginning_of_line
    "move_word_left" => sel_move_word_left
    "move_word_right" => sel_move_word_right
    "move_to_beginning_of_line_and_modify_selection" =>
      sel_move_to_beginning_of_line_and_modify_selection
    "move_to_end_of_line_and_modify_selection" =>
      sel_move_to_end_of_line_and_modify_selection
    _ => parse_u32_strict(s, line_no)
  }
}

///|
fn split_kv_word(w : String) -> (String, String)? {
  for i = 0; i < w.length(); i = i + 1 {
    if w.code_unit_at(i).to_int() == 61 {
      return Some(
        (
          w.unsafe_substring(start=0, end=i),
          w.unsafe_substring(start=i + 1, end=w.length()),
        ),
      )
    }
  }
  None
}

///|
fn parse_i32_pair(
  s : String,
  line_no : Int32,
) -> (Int32, Int32) raise ScriptParseError {
  let mut comma = -1
  for i = 0; i < s.length(); i = i + 1 {
    if s.code_unit_at(i).to_int() == 44 {
      if comma >= 0 {
        raise InvalidSyntax(line_no, "expected 2 comma-separated ints: " + s)
      }
      comma = i
    }
  }
  if comma < 0 {
    raise InvalidSyntax(line_no, "expected a,b pair: " + s)
  }
  let a = parse_i32_strict(s.unsafe_substring(start=0, end=comma), line_no)
  let b = parse_i32_strict(
    s.unsafe_substring(start=comma + 1, end=s.length()),
    line_no,
  )
  (a, b)
}

///|
fn parse_clause_spec(
  s : String,
  line_no : Int32,
) -> MarkedClause raise ScriptParseError {
  let parts : Array[String] = []
  let mut start = 0
  for i = 0; i <= s.length(); i = i + 1 {
    if i == s.length() || s.code_unit_at(i).to_int() == 44 {
      parts.push(s.unsafe_substring(start~, end=i))
      start = i + 1
    }
  }
  if parts.length() != 3 {
    raise InvalidSyntax(line_no, "clause requires start,len,style: " + s)
  }
  let st = parse_u32_strict(parts[0], line_no)
  let ln = parse_u32_strict(parts[1], line_no)
  let style : UInt32 = match parts[2] {
    "unselected" | "0" => 0U
    "selected" | "1" => 1U
    _ => raise InvalidSyntax(line_no, "invalid clause style: " + parts[2])
  }
  { start: st, len: ln, style, }
}

///|
fn parse_interp_segment(
  toks : Array[ScriptTok],
  line_no : Int32,
) -> KeyInterp raise ScriptParseError {
  if toks.is_empty() {
    raise InvalidSyntax(line_no, "empty interp segment after ';;'")
  }
  let verb = match toks[0] {
    Word(w) => w
    _ => raise InvalidSyntax(line_no, "interp must start with verb")
  }
  match verb {
    "unmark" => {
      if toks.length() != 1 {
        raise InvalidSyntax(line_no, "unmark takes no arguments")
      }
      UnmarkText
    }
    "selector" => {
      if toks.length() != 2 {
        raise InvalidSyntax(line_no, "selector requires exactly 1 argument")
      }
      match toks[1] {
        Word(w) => Selector(parse_selector_code(w, line_no))
        _ => raise InvalidSyntax(line_no, "selector expects name or u32")
      }
    }
    "insert" => {
      let mut repl_start = -1
      let mut repl_len = 0
      let mut has_repl = false
      let mut text : String? = None
      let mut i = 1
      while i < toks.length() {
        match toks[i] {
          Word(w) if w == "text=" => {
            if text is Some(_) {
              raise DuplicateField(line_no, "text")
            }
            if i + 1 >= toks.length() {
              raise InvalidSyntax(line_no, "missing string after text=")
            }
            match toks[i + 1] {
              Str(s) => text = Some(s)
              _ => raise InvalidSyntax(line_no, "text= requires string literal")
            }
            i = i + 2
          }
          Word(w) =>
            match split_kv_word(w) {
              Some(("repl", v)) => {
                if has_repl {
                  raise DuplicateField(line_no, "repl")
                }
                let (rs, rl) = parse_i32_pair(v, line_no)
                repl_start = rs
                repl_len = rl
                has_repl = true
                i = i + 1
              }
              _ => raise InvalidSyntax(line_no, "unknown insert arg: " + w)
            }
          _ => raise InvalidSyntax(line_no, "unexpected token in insert")
        }
      }
      match text {
        Some(t) => InsertText(repl_start, repl_len, t)
        None => raise InvalidSyntax(line_no, "insert requires text=\"...\"")
      }
    }
    "set_marked" => {
      let mut repl_start = -1
      let mut repl_len = 0
      let mut has_repl = false
      let mut sel_start = 0
      let mut sel_len = 0
      let mut has_sel = false
      let mut text : String? = None
      let clauses : Array[MarkedClause] = []
      let mut i = 1
      while i < toks.length() {
        match toks[i] {
          Word(w) if w == "text=" => {
            if text is Some(_) {
              raise DuplicateField(line_no, "text")
            }
            if i + 1 >= toks.length() {
              raise InvalidSyntax(line_no, "missing string after text=")
            }
            match toks[i + 1] {
              Str(s) => text = Some(s)
              _ => raise InvalidSyntax(line_no, "text= requires string literal")
            }
            i = i + 2
          }
          Word(w) =>
            match split_kv_word(w) {
              Some(("repl", v)) => {
                if has_repl {
                  raise DuplicateField(line_no, "repl")
                }
                let (rs, rl) = parse_i32_pair(v, line_no)
                repl_start = rs
                repl_len = rl
                has_repl = true
                i = i + 1
              }
              Some(("sel", v)) => {
                if has_sel {
                  raise DuplicateField(line_no, "sel")
                }
                let (ss, sl) = parse_i32_pair(v, line_no)
                sel_start = ss
                sel_len = sl
                has_sel = true
                i = i + 1
              }
              Some(("clause", v)) => {
                clauses.push(parse_clause_spec(v, line_no))
                i = i + 1
              }
              _ => raise InvalidSyntax(line_no, "unknown set_marked arg: " + w)
            }
          _ => raise InvalidSyntax(line_no, "unexpected token in set_marked")
        }
      }
      match text {
        Some(t) => {
          if !has_sel {
            sel_start = t.length()
            sel_len = 0
          }
          SetMarkedText(repl_start, repl_len, sel_start, sel_len, t, clauses)
        }
        None => raise InvalidSyntax(line_no, "set_marked requires text=\"...\"")
      }
    }
    _ => raise UnknownCommand(line_no, verb)
  }
}

///|
/// Compile a line-based `--script` DSL string into `ScriptFrame`s whose in-ring events
/// are encoded via `encode_event_ring`.
pub fn compile_script(
  source : String,
) -> Array[ScriptFrame] raise ScriptParseError {
  // Reject bare '\r' strictly (four-target embedded fixtures use '\n' only)
  for i = 0; i < source.length(); i = i + 1 {
    if source.code_unit_at(i).to_int() == 13 {
      raise CarriageReturnNotAllowed(1)
    }
  }
  let frames : Array[ScriptFrame] = []
  let mut cur_now_ns = 0UL
  let mut cur_submit : ScriptSubmitSpec? = None
  let mut cur_ops : Array[ScriptOp] = []
  let mut cur_events : Array[HostEvent] = []
  let mut cur_has_paste = false
  let mut cur_has_in_ring = false
  let mut cur_start_line = 0
  let mut has_prev_ts = false
  let mut prev_frame_ns = 0UL
  let mut prev_ev_ns = 0UL

  let flush_frame = fn() -> Unit raise ScriptParseError {
    match cur_submit {
      Some(sub) => {
        let ring_bytes = encode_event_ring(cur_events) catch {
          err => raise RingEncodeFailed(cur_start_line, err)
        }
        frames.push({
          now_ns: cur_now_ns,
          submit: sub,
          ops: cur_ops,
          ring_bytes,
        })
        cur_submit = None
        cur_ops = []
        cur_events = []
        cur_has_paste = false
        cur_has_in_ring = false
      }
      None => ()
    }
  }

  let len = source.length()
  let mut line_start = 0
  let mut line_no = 0
  while line_start <= len {
    let mut line_end = line_start
    while line_end < len && source.code_unit_at(line_end).to_int() != 10 {
      line_end = line_end + 1
    }
    line_no = line_no + 1
    let raw_line = source.unsafe_substring(start=line_start, end=line_end)
    let toks = tokenize_script_line(raw_line, line_no)
    if !toks.is_empty() {
      let cmd = match toks[0] {
        Word(w) => w
        _ => raise InvalidSyntax(line_no, "line must start with command verb")
      }
      if cmd == "frame" {
        flush_frame()
        if toks.length() < 3 {
          raise InvalidSyntax(line_no, "frame requires <now_ns> <submit>")
        }
        let now_ns = match toks[1] {
          Word(w) => parse_u64_strict(w, line_no)
          _ => raise InvalidSyntax(line_no, "frame now_ns must be u64")
        }
        if has_prev_ts && (now_ns < prev_frame_ns || now_ns < prev_ev_ns) {
          raise NonMonotonicTimestamp(line_no)
        }
        let sub_word = match toks[2] {
          Word(w) => w
          _ => raise InvalidSyntax(line_no, "frame submit must be word")
        }
        let submit : ScriptSubmitSpec = match sub_word {
          "accepted" => {
            if toks.length() != 3 {
              raise InvalidSyntax(line_no, "unexpected trailing token on frame")
            }
            Accepted
          }
          "retry" => {
            if toks.length() != 3 {
              raise InvalidSyntax(line_no, "unexpected trailing token on frame")
            }
            Retry
          }
          "need_reshape" => {
            if toks.length() != 3 {
              raise InvalidSyntax(line_no, "unexpected trailing token on frame")
            }
            NeedReshape
          }
          "need_full" => {
            if toks.length() != 6 {
              raise InvalidSyntax(
                line_no, "need_full requires <w_px> <h_px> <scale>",
              )
            }
            let w_px = match toks[3] {
              Word(w) => parse_i32_strict(w, line_no)
              _ => raise InvalidSyntax(line_no, "need_full w_px must be i32")
            }
            let h_px = match toks[4] {
              Word(w) => parse_i32_strict(w, line_no)
              _ => raise InvalidSyntax(line_no, "need_full h_px must be i32")
            }
            let sc = match toks[5] {
              Word(w) => parse_float_strict(w, line_no)
              _ => raise InvalidSyntax(line_no, "need_full scale must be f32")
            }
            if w_px <= 0 || h_px <= 0 || sc <= 0.0 {
              raise InvalidSyntax(line_no, "need_full metrics must be positive")
            }
            NeedFull(w_px, h_px, sc)
          }
          _ => raise InvalidSyntax(line_no, "unknown submit spec: " + sub_word)
        }
        cur_now_ns = now_ns
        cur_submit = Some(submit)
        cur_start_line = line_no
        has_prev_ts = true
        prev_frame_ns = now_ns
        prev_ev_ns = now_ns
      } else {
        if cur_submit is None {
          raise MissingFrameHeader(line_no)
        }
        match cmd {
          "paste" => {
            if cur_has_in_ring {
              raise OutOfBandAfterInRing(line_no)
            }
            if cur_has_paste {
              raise DuplicatePasteInFrame(line_no)
            }
            if toks.length() != 2 {
              raise InvalidSyntax(line_no, "paste requires exactly 1 string")
            }
            match toks[1] {
              Str(s) => {
                cur_ops.push(Paste(s))
                cur_has_paste = true
              }
              _ => raise InvalidSyntax(line_no, "paste requires string literal")
            }
          }
          "scroll_to" => {
            if cur_has_in_ring {
              raise OutOfBandAfterInRing(line_no)
            }
            if toks.length() != 4 {
              raise InvalidSyntax(line_no, "scroll_to requires <key> <x> <y>")
            }
            let key = match toks[1] {
              Word(w) => parse_u64_strict(w, line_no)
              _ => raise InvalidSyntax(line_no, "scroll_to key must be u64")
            }
            let x = match toks[2] {
              Word(w) => parse_double_strict(w, line_no)
              _ => raise InvalidSyntax(line_no, "scroll_to x must be double")
            }
            let y = match toks[3] {
              Word(w) => parse_double_strict(w, line_no)
              _ => raise InvalidSyntax(line_no, "scroll_to y must be double")
            }
            cur_ops.push(ScrollTo(key, x, y))
          }
          "stream_replace" | "stream_append" => {
            if cur_has_in_ring {
              raise OutOfBandAfterInRing(line_no)
            }
            if toks.length() != 5 {
              raise InvalidSyntax(
                line_no,
                cmd + " requires <id> <epoch> <seq> \"payload\"",
              )
            }
            let sid = match toks[1] {
              Word(w) => parse_u32_strict(w, line_no)
              _ => raise InvalidSyntax(line_no, "stream id must be u32")
            }
            let epoch = match toks[2] {
              Word(w) => parse_u64_strict(w, line_no)
              _ => raise InvalidSyntax(line_no, "stream epoch must be u64")
            }
            let seq = match toks[3] {
              Word(w) => parse_u64_strict(w, line_no)
              _ => raise InvalidSyntax(line_no, "stream seq must be u64")
            }
            let payload = match toks[4] {
              Str(s) => s
              _ => raise InvalidSyntax(line_no, "stream payload must be string")
            }
            if cmd == "stream_replace" {
              cur_ops.push(StreamReplace(sid, epoch, seq, payload))
            } else {
              cur_ops.push(StreamAppend(sid, epoch, seq, payload))
            }
          }
          "stream_cancel" => {
            if cur_has_in_ring {
              raise OutOfBandAfterInRing(line_no)
            }
            if toks.length() != 3 {
              raise InvalidSyntax(
                line_no, "stream_cancel requires <id> <epoch>",
              )
            }
            let sid = match toks[1] {
              Word(w) => parse_u32_strict(w, line_no)
              _ => raise InvalidSyntax(line_no, "stream id must be u32")
            }
            let epoch = match toks[2] {
              Word(w) => parse_u64_strict(w, line_no)
              _ => raise InvalidSyntax(line_no, "stream epoch must be u64")
            }
            cur_ops.push(StreamCancel(sid, epoch))
          }
          "ptr" => {
            if toks.length() < 4 {
              raise InvalidSyntax(line_no, "ptr requires phase, x, y")
            }
            let phase : PointerPhase = match toks[1] {
              Word("down") => Down
              Word("move") => Move
              Word("up") => Up
              Word("cancel") => Cancel
              _ => raise InvalidSyntax(line_no, "invalid ptr phase")
            }
            let mut win = 1U
            let mut has_win = false
            let mut at_ns = cur_now_ns
            let mut has_at = false
            let mut seq_id = 0U
            let mut has_seq = false
            let mut btn : PointerButton = Primary
            let mut has_btn = false
            let mut mods = 0U
            let mut has_mod = false
            let mut x_pt : Float = 0.0
            let mut has_x = false
            let mut y_pt : Float = 0.0
            let mut has_y = false
            for i = 2; i < toks.length(); i = i + 1 {
              match toks[i] {
                Word(w) =>
                  match split_kv_word(w) {
                    Some(("x", v)) => {
                      if has_x {
                        raise DuplicateField(line_no, "x")
                      }
                      x_pt = parse_float_strict(v, line_no)
                      has_x = true
                    }
                    Some(("y", v)) => {
                      if has_y {
                        raise DuplicateField(line_no, "y")
                      }
                      y_pt = parse_float_strict(v, line_no)
                      has_y = true
                    }
                    Some(("seq", v)) => {
                      if has_seq {
                        raise DuplicateField(line_no, "seq")
                      }
                      seq_id = parse_u32_strict(v, line_no)
                      has_seq = true
                    }
                    Some(("btn", v)) => {
                      if has_btn {
                        raise DuplicateField(line_no, "btn")
                      }
                      btn = match v {
                        "primary" => Primary
                        "secondary" => Secondary
                        "aux" => Aux
                        _ => raise InvalidSyntax(line_no, "invalid btn: " + v)
                      }
                      has_btn = true
                    }
                    Some(("mod", v)) => {
                      if has_mod {
                        raise DuplicateField(line_no, "mod")
                      }
                      mods = parse_modifiers(v, line_no)
                      has_mod = true
                    }
                    Some(("win", v)) => {
                      if has_win {
                        raise DuplicateField(line_no, "win")
                      }
                      win = parse_u32_strict(v, line_no)
                      has_win = true
                    }
                    Some(("at", v)) => {
                      if has_at {
                        raise DuplicateField(line_no, "at")
                      }
                      at_ns = parse_u64_strict(v, line_no)
                      has_at = true
                    }
                    _ => raise InvalidSyntax(line_no, "unknown ptr arg: " + w)
                  }
                _ => raise InvalidSyntax(line_no, "unexpected token in ptr")
              }
            }
            if !has_x || !has_y {
              raise InvalidSyntax(line_no, "ptr requires x= and y=")
            }
            if at_ns < prev_ev_ns {
              raise NonMonotonicTimestamp(line_no)
            }
            prev_ev_ns = at_ns
            cur_has_in_ring = true
            cur_events.push(
              Pointer(win, at_ns, seq_id, phase, btn, mods, x_pt, y_pt),
            )
          }
          "scroll" => {
            if toks.length() < 6 {
              raise InvalidSyntax(
                line_no, "scroll requires phase, x, y, dx, dy",
              )
            }
            let sp : ScrollPhase = match toks[1] {
              Word("none") => None
              Word("began") => Began
              Word("changed") => Changed
              Word("ended") => Ended
              Word("cancelled") => Cancelled
              _ => raise InvalidSyntax(line_no, "invalid scroll phase")
            }
            let mut win = 1U
            let mut has_win = false
            let mut at_ns = cur_now_ns
            let mut has_at = false
            let mut mp : MomentumPhase = None
            let mut has_mp = false
            let mut precise = true
            let mut has_precise = false
            let mut mods = 0U
            let mut has_mod = false
            let mut x_pt : Float = 0.0
            let mut has_x = false
            let mut y_pt : Float = 0.0
            let mut has_y = false
            let mut dx_pt : Float = 0.0
            let mut has_dx = false
            let mut dy_pt : Float = 0.0
            let mut has_dy = false
            for i = 2; i < toks.length(); i = i + 1 {
              match toks[i] {
                Word(w) =>
                  match split_kv_word(w) {
                    Some(("x", v)) => {
                      if has_x {
                        raise DuplicateField(line_no, "x")
                      }
                      x_pt = parse_float_strict(v, line_no)
                      has_x = true
                    }
                    Some(("y", v)) => {
                      if has_y {
                        raise DuplicateField(line_no, "y")
                      }
                      y_pt = parse_float_strict(v, line_no)
                      has_y = true
                    }
                    Some(("dx", v)) => {
                      if has_dx {
                        raise DuplicateField(line_no, "dx")
                      }
                      dx_pt = parse_float_strict(v, line_no)
                      has_dx = true
                    }
                    Some(("dy", v)) => {
                      if has_dy {
                        raise DuplicateField(line_no, "dy")
                      }
                      dy_pt = parse_float_strict(v, line_no)
                      has_dy = true
                    }
                    Some(("precise", v)) => {
                      if has_precise {
                        raise DuplicateField(line_no, "precise")
                      }
                      precise = match v {
                        "1" | "true" => true
                        "0" | "false" => false
                        _ => raise InvalidSyntax(line_no, "invalid precise")
                      }
                      has_precise = true
                    }
                    Some(("momentum", v)) => {
                      if has_mp {
                        raise DuplicateField(line_no, "momentum")
                      }
                      mp = match v {
                        "none" => None
                        "began" => Began
                        "changed" => Changed
                        "ended" => Ended
                        _ => raise InvalidSyntax(line_no, "invalid momentum")
                      }
                      has_mp = true
                    }
                    Some(("mod", v)) => {
                      if has_mod {
                        raise DuplicateField(line_no, "mod")
                      }
                      mods = parse_modifiers(v, line_no)
                      has_mod = true
                    }
                    Some(("win", v)) => {
                      if has_win {
                        raise DuplicateField(line_no, "win")
                      }
                      win = parse_u32_strict(v, line_no)
                      has_win = true
                    }
                    Some(("at", v)) => {
                      if has_at {
                        raise DuplicateField(line_no, "at")
                      }
                      at_ns = parse_u64_strict(v, line_no)
                      has_at = true
                    }
                    _ =>
                      raise InvalidSyntax(line_no, "unknown scroll arg: " + w)
                  }
                _ => raise InvalidSyntax(line_no, "unexpected token in scroll")
              }
            }
            if !has_x || !has_y || !has_dx || !has_dy {
              raise InvalidSyntax(line_no, "scroll requires x=, y=, dx=, dy=")
            }
            if at_ns < prev_ev_ns {
              raise NonMonotonicTimestamp(line_no)
            }
            prev_ev_ns = at_ns
            cur_has_in_ring = true
            cur_events.push(
              Scroll(
                win, at_ns, sp, mp, precise, mods, x_pt, y_pt, dx_pt, dy_pt,
              ),
            )
          }
          "signal" => {
            if toks.length() < 2 {
              raise InvalidSyntax(line_no, "signal requires kind")
            }
            let sk = match toks[1] {
              Word(w) => w
              _ => raise InvalidSyntax(line_no, "signal kind must be word")
            }
            let mut next_i = 2
            let sig : HostSignal = match sk {
              "occluded" => WindowOccluded
              "exposed" => WindowExposed
              "close" => CloseRequested
              "focus" => {
                if toks.length() < 3 {
                  raise InvalidSyntax(line_no, "signal focus requires 0|1")
                }
                next_i = 3
                match toks[2] {
                  Word("1") => WindowFocusChanged(true)
                  Word("0") => WindowFocusChanged(false)
                  _ => raise InvalidSyntax(line_no, "signal focus expects 0|1")
                }
              }
              "appearance" => {
                if toks.length() < 3 {
                  raise InvalidSyntax(line_no, "signal appearance requires 0|1")
                }
                next_i = 3
                match toks[2] {
                  Word("1") => AppearanceChanged(true)
                  Word("0") => AppearanceChanged(false)
                  _ =>
                    raise InvalidSyntax(
                      line_no, "signal appearance expects 0|1",
                    )
                }
              }
              "viewport" => {
                if toks.length() < 5 {
                  raise InvalidSyntax(
                    line_no, "signal viewport requires <w_px> <h_px> <scale>",
                  )
                }
                next_i = 5
                let wp = match toks[2] {
                  Word(w) => parse_i32_strict(w, line_no)
                  _ => raise InvalidSyntax(line_no, "viewport w_px")
                }
                let hp = match toks[3] {
                  Word(w) => parse_i32_strict(w, line_no)
                  _ => raise InvalidSyntax(line_no, "viewport h_px")
                }
                let sc = match toks[4] {
                  Word(w) => parse_float_strict(w, line_no)
                  _ => raise InvalidSyntax(line_no, "viewport scale")
                }
                ViewportChanged(wp, hp, sc)
              }
              _ => raise InvalidSyntax(line_no, "unknown signal kind: " + sk)
            }
            let mut win = 1U
            let mut has_win = false
            let mut at_ns = cur_now_ns
            let mut has_at = false
            for i = next_i; i < toks.length(); i = i + 1 {
              match toks[i] {
                Word(w) =>
                  match split_kv_word(w) {
                    Some(("win", v)) => {
                      if has_win {
                        raise DuplicateField(line_no, "win")
                      }
                      win = parse_u32_strict(v, line_no)
                      has_win = true
                    }
                    Some(("at", v)) => {
                      if has_at {
                        raise DuplicateField(line_no, "at")
                      }
                      at_ns = parse_u64_strict(v, line_no)
                      has_at = true
                    }
                    _ =>
                      raise InvalidSyntax(line_no, "unknown signal arg: " + w)
                  }
                _ => raise InvalidSyntax(line_no, "unexpected token in signal")
              }
            }
            if at_ns < prev_ev_ns {
              raise NonMonotonicTimestamp(line_no)
            }
            prev_ev_ns = at_ns
            cur_has_in_ring = true
            cur_events.push(Signal(win, at_ns, sig))
          }
          "key" => {
            // Split tokens by `Sep` (`;;`): segment 0 = key header, segments 1.. = KeyInterps
            let segs : Array[Array[ScriptTok]] = [[]]
            for i = 0; i < toks.length(); i = i + 1 {
              match toks[i] {
                Sep => segs.push([])
                t => segs[segs.length() - 1].push(t)
              }
            }
            let hdr = segs[0]
            if hdr.length() < 3 {
              raise InvalidSyntax(line_no, "key requires phase and code=")
            }
            let kphase : KeyPhase = match hdr[1] {
              Word("down") => Down
              Word("up") => Up
              Word("repeat") => Repeat
              _ => raise InvalidSyntax(line_no, "invalid key phase")
            }
            let mut win = 1U
            let mut has_win = false
            let mut at_ns = cur_now_ns
            let mut has_at = false
            let mut keycode = 0U
            let mut has_code = false
            let mut mods = 0U
            let mut has_mod = false
            let mut composing = false
            let mut synthetic = false
            let mut session = 0U
            let mut has_session = false
            let mut seq = 0UL
            let mut has_seq = false
            let mut unmod = ""
            let mut has_unmod = false
            let mut i = 2
            while i < hdr.length() {
              match hdr[i] {
                Word("composing") => {
                  if composing {
                    raise DuplicateField(line_no, "composing")
                  }
                  composing = true
                  i = i + 1
                }
                Word("synthetic") => {
                  if synthetic {
                    raise DuplicateField(line_no, "synthetic")
                  }
                  synthetic = true
                  i = i + 1
                }
                Word(w) if w == "unmod=" => {
                  if has_unmod {
                    raise DuplicateField(line_no, "unmod")
                  }
                  if i + 1 >= hdr.length() {
                    raise InvalidSyntax(line_no, "missing string after unmod=")
                  }
                  match hdr[i + 1] {
                    Str(s) => {
                      unmod = s
                      has_unmod = true
                    }
                    _ => raise InvalidSyntax(line_no, "unmod= requires string")
                  }
                  i = i + 2
                }
                Word(w) =>
                  match split_kv_word(w) {
                    Some(("code", v)) => {
                      if has_code {
                        raise DuplicateField(line_no, "code")
                      }
                      keycode = parse_u32_strict(v, line_no)
                      has_code = true
                      i = i + 1
                    }
                    Some(("mod", v)) => {
                      if has_mod {
                        raise DuplicateField(line_no, "mod")
                      }
                      mods = parse_modifiers(v, line_no)
                      has_mod = true
                      i = i + 1
                    }
                    Some(("session", v)) => {
                      if has_session {
                        raise DuplicateField(line_no, "session")
                      }
                      session = parse_u32_strict(v, line_no)
                      has_session = true
                      i = i + 1
                    }
                    Some(("seq", v)) => {
                      if has_seq {
                        raise DuplicateField(line_no, "seq")
                      }
                      seq = parse_u64_strict(v, line_no)
                      has_seq = true
                      i = i + 1
                    }
                    Some(("win", v)) => {
                      if has_win {
                        raise DuplicateField(line_no, "win")
                      }
                      win = parse_u32_strict(v, line_no)
                      has_win = true
                      i = i + 1
                    }
                    Some(("at", v)) => {
                      if has_at {
                        raise DuplicateField(line_no, "at")
                      }
                      at_ns = parse_u64_strict(v, line_no)
                      has_at = true
                      i = i + 1
                    }
                    _ => raise InvalidSyntax(line_no, "unknown key arg: " + w)
                  }
                _ => raise InvalidSyntax(line_no, "unexpected token in key")
              }
            }
            if !has_code {
              raise InvalidSyntax(line_no, "key requires code=")
            }
            if at_ns < prev_ev_ns {
              raise NonMonotonicTimestamp(line_no)
            }
            prev_ev_ns = at_ns
            let interps : Array[KeyInterp] = []
            for s_idx = 1; s_idx < segs.length(); s_idx = s_idx + 1 {
              interps.push(parse_interp_segment(segs[s_idx], line_no))
            }
            cur_has_in_ring = true
            cur_events.push(
              Key(
                win, at_ns, keycode, mods, kphase, composing, synthetic, session,
                seq, unmod, interps,
              ),
            )
          }
          _ => raise UnknownCommand(line_no, cmd)
        }
      }
    }
    if line_end == len {
      break
    }
    line_start = line_end + 1
  }
  flush_frame()
  frames
}
