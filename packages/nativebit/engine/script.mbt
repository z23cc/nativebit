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
  UnsupportedFeature
  NeedIconRefresh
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
/// The word at a fixed place of a line, or `InvalidSyntax(line_no, otherwise)`.
fn word_arg(
  tok : ScriptTok,
  line_no : Int32,
  otherwise : String,
) -> String raise ScriptParseError {
  guard tok is Word(w) else { raise InvalidSyntax(line_no, otherwise) }
  w
}

///|
/// The string that follows the word `name=` at `i`, which `before` says a line had already.
fn quoted_arg(
  toks : Array[ScriptTok],
  i : Int32,
  name : String,
  before : String?,
  line_no : Int32,
  otherwise : String,
) -> String raise ScriptParseError {
  if before is Some(_) {
    raise DuplicateField(line_no, name)
  }
  if i + 1 >= toks.length() {
    raise InvalidSyntax(line_no, "missing string after \{name}=")
  }
  guard toks[i + 1] is Str(s) else { raise InvalidSyntax(line_no, otherwise) }
  s
}

///|
/// The `name=value` words of a line, each allowed once. `win` and `at`, which every event has, stay
/// here.
priv struct ScriptFields {
  line_no : Int32
  verb : String
  seen : Array[String]
  mut win : UInt32
  mut at_ns : UInt64
}

///|
fn ScriptFields::new(
  line_no : Int32,
  verb : String,
  now_ns : UInt64,
) -> ScriptFields {
  { line_no, verb, seen: [], win: 1U, at_ns: now_ns, }
}

///|
fn ScriptFields::unknown(
  self : ScriptFields,
  word : String,
) -> ScriptParseError {
  InvalidSyntax(self.line_no, "unknown \{self.verb} arg: \{word}")
}

///|
fn ScriptFields::split(
  self : ScriptFields,
  tok : ScriptTok,
) -> (String, String) raise ScriptParseError {
  guard tok is Word(w) else {
    raise InvalidSyntax(self.line_no, "unexpected token in \{self.verb}")
  }
  guard split_kv_word(w) is Some((name, value)) else { raise self.unknown(w) }
  if self.seen.contains(name) {
    raise DuplicateField(self.line_no, name)
  }
  self.seen.push(name)
  (name, value)
}

///|
/// `split` for a word of an event: `None` when the field is one that every event has.
fn ScriptFields::split_event(
  self : ScriptFields,
  tok : ScriptTok,
) -> (String, String)? raise ScriptParseError {
  match self.split(tok) {
    ("win", v) => {
      self.win = parse_u32_strict(v, self.line_no)
      None
    }
    ("at", v) => {
      self.at_ns = parse_u64_strict(v, self.line_no)
      None
    }
    field => Some(field)
  }
}

///|
/// `insert`, and `set_marked`, which has a selection and clauses too.
fn parse_text_interp(
  verb : String,
  toks : Array[ScriptTok],
  line_no : Int32,
) -> KeyInterp raise ScriptParseError {
  let marked = verb == "set_marked"
  let fields = ScriptFields::new(line_no, verb, 0UL)
  let mut repl = (-1, 0)
  let mut sel : (Int32, Int32)? = None
  let mut text : String? = None
  let clauses : Array[MarkedClause] = []
  for i = 1; i < toks.length(); i = i + 1 {
    match toks[i] {
      Word("text=") => {
        text = Some(
          quoted_arg(
            toks, i, "text", text, line_no, "text= requires string literal",
          ),
        )
        continue i + 2
      }
      Word(w) if marked && split_kv_word(w) is Some(("clause", v)) => {
        clauses.push(parse_clause_spec(v, line_no))
        continue i + 1
      }
      _ => ()
    }
    match fields.split(toks[i]) {
      ("repl", v) => repl = parse_i32_pair(v, line_no)
      ("sel", v) if marked => sel = Some(parse_i32_pair(v, line_no))
      (name, v) => raise fields.unknown("\{name}=\{v}")
    }
  }
  guard text is Some(text) else {
    raise InvalidSyntax(line_no, "\{verb} requires text=\"...\"")
  }
  let (repl_start, repl_len) = repl
  if marked {
    let (sel_start, sel_len) = sel.unwrap_or((text.length(), 0))
    SetMarkedText(repl_start, repl_len, sel_start, sel_len, text, clauses)
  } else {
    InsertText(repl_start, repl_len, text)
  }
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
    "insert" | "set_marked" => parse_text_interp(verb, toks, line_no)
    _ => raise UnknownCommand(line_no, verb)
  }
}

///|
/// Stateful pure-data line parser shared by batch `compile_script` and interactive
/// `--agent-stdio` `AgentCursor` (`docs/phase2-batch2-spec.md` §1.4). Zero closures (R1/R2/R3).
struct ScriptParser {
  mut line_no : Int32
  mut cur_now_ns : UInt64
  mut cur_submit : ScriptSubmitSpec?
  mut cur_ops : Array[ScriptOp]
  mut cur_events : Array[HostEvent]
  mut cur_has_paste : Bool
  mut cur_has_in_ring : Bool
  mut cur_start_line : Int32
  mut has_prev_ts : Bool
  mut prev_frame_ns : UInt64
  mut prev_ev_ns : UInt64
}

///|
pub fn ScriptParser::new() -> ScriptParser {
  {
    line_no: 0,
    cur_now_ns: 0UL,
    cur_submit: None,
    cur_ops: [],
    cur_events: [],
    cur_has_paste: false,
    cur_has_in_ring: false,
    cur_start_line: 0,
    has_prev_ts: false,
    prev_frame_ns: 0UL,
    prev_ev_ns: 0UL,
  }
}

///|
pub fn ScriptParser::has_open_frame(self : ScriptParser) -> Bool {
  self.cur_submit is Some(_)
}

///|
/// Flush any pending open frame (equivalent to EOF in `compile_script`), encoding its
/// in-ring events through the single writer `encode_event_ring`.
/// Clears open-frame state BEFORE encoding so a failed encode can never wedge the cursor.
pub fn ScriptParser::flush(
  self : ScriptParser,
) -> ScriptFrame? raise ScriptParseError {
  match self.cur_submit {
    Some(sub) => {
      let now_ns = self.cur_now_ns
      let ops = self.cur_ops
      let events = self.cur_events
      let start_line = self.cur_start_line
      self.cur_submit = None
      self.cur_ops = []
      self.cur_events = []
      self.cur_has_paste = false
      self.cur_has_in_ring = false
      let ring_bytes = encode_event_ring(events) catch {
        err => raise RingEncodeFailed(start_line, err)
      }
      Some({ now_ns, submit: sub, ops, ring_bytes, })
    }
    None => None
  }
}

///|
/// Feed a single script line (must not contain `\r` or `\n`).
/// Returns `Some(completed_frame)` when a new `frame` header flushes the previous open frame.
pub fn ScriptParser::feed_line(
  self : ScriptParser,
  raw_line : String,
) -> ScriptFrame? raise ScriptParseError {
  for i = 0; i < raw_line.length(); i = i + 1 {
    let cu = raw_line.code_unit_at(i).to_int()
    if cu == 13 {
      raise CarriageReturnNotAllowed(self.line_no + 1)
    }
    if cu == 10 {
      raise InvalidSyntax(self.line_no + 1, "embedded newline in single line")
    }
  }
  self.line_no = self.line_no + 1
  let line_no = self.line_no
  let toks = tokenize_script_line(raw_line, line_no)
  if toks.is_empty() {
    return None
  }
  let cmd = word_arg(toks[0], line_no, "line must start with command verb")
  if cmd == "frame" {
    return self.open_frame(toks)
  }
  if self.cur_submit is None {
    raise MissingFrameHeader(line_no)
  }
  match cmd {
    "paste"
    | "scroll_to"
    | "stream_replace"
    | "stream_append"
    | "stream_cancel" => {
      if self.cur_has_in_ring {
        raise OutOfBandAfterInRing(line_no)
      }
      let op = self.parse_op(cmd, toks)
      self.cur_has_paste = self.cur_has_paste || op is Paste(_)
      self.cur_ops.push(op)
    }
    "ptr" => self.push_pointer(toks)
    "scroll" => self.push_scroll(toks)
    "signal" => self.push_signal(toks)
    "key" => self.push_key(toks)
    _ => raise UnknownCommand(line_no, cmd)
  }
  None
}

///|
/// A `frame` line. What it returns is the frame before it, which it ends.
fn ScriptParser::open_frame(
  self : ScriptParser,
  toks : Array[ScriptTok],
) -> ScriptFrame? raise ScriptParseError {
  let line_no = self.line_no
  if toks.length() < 3 {
    raise InvalidSyntax(line_no, "frame requires <now_ns> <submit>")
  }
  let now_ns = parse_u64_strict(
    word_arg(toks[1], line_no, "frame now_ns must be u64"),
    line_no,
  )
  if self.has_prev_ts &&
    (now_ns < self.prev_frame_ns || now_ns < self.prev_ev_ns) {
    raise NonMonotonicTimestamp(line_no)
  }
  let submit : ScriptSubmitSpec = match
    word_arg(toks[2], line_no, "frame submit must be word") {
    "accepted" => Accepted
    "retry" => Retry
    "need_reshape" => NeedReshape
    "unsupported_feature" => UnsupportedFeature
    "need_icon_refresh" => NeedIconRefresh
    "need_full" => {
      if toks.length() != 6 {
        raise InvalidSyntax(line_no, "need_full requires <w_px> <h_px> <scale>")
      }
      let w_px = parse_i32_strict(
        word_arg(toks[3], line_no, "need_full w_px must be i32"),
        line_no,
      )
      let h_px = parse_i32_strict(
        word_arg(toks[4], line_no, "need_full h_px must be i32"),
        line_no,
      )
      let scale = parse_float_strict(
        word_arg(toks[5], line_no, "need_full scale must be f32"),
        line_no,
      )
      if w_px <= 0 || h_px <= 0 || scale <= 0.0 {
        raise InvalidSyntax(line_no, "need_full metrics must be positive")
      }
      NeedFull(w_px, h_px, scale)
    }
    other => raise InvalidSyntax(line_no, "unknown submit spec: " + other)
  }
  if toks.length() != 3 && !(submit is NeedFull(_)) {
    raise InvalidSyntax(line_no, "unexpected trailing token on frame")
  }
  let flushed = self.flush()
  self.cur_now_ns = now_ns
  self.cur_submit = Some(submit)
  self.cur_start_line = line_no
  self.has_prev_ts = true
  self.prev_frame_ns = now_ns
  self.prev_ev_ns = now_ns
  flushed
}

///|
/// A line that does something outside of the event ring.
fn ScriptParser::parse_op(
  self : ScriptParser,
  cmd : String,
  toks : Array[ScriptTok],
) -> ScriptOp raise ScriptParseError {
  let line_no = self.line_no
  if cmd == "paste" {
    if self.cur_has_paste {
      raise DuplicatePasteInFrame(line_no)
    }
    if toks.length() != 2 {
      raise InvalidSyntax(line_no, "paste requires exactly 1 string")
    }
    guard toks[1] is Str(s) else {
      raise InvalidSyntax(line_no, "paste requires string literal")
    }
    return Paste(s)
  }
  if cmd == "scroll_to" {
    if toks.length() != 4 {
      raise InvalidSyntax(line_no, "scroll_to requires <key> <x> <y>")
    }
    let key = word_arg(toks[1], line_no, "scroll_to key must be u64")
    let key = parse_u64_strict(key, line_no)
    let x = word_arg(toks[2], line_no, "scroll_to x must be double")
    let x = parse_double_strict(x, line_no)
    let y = word_arg(toks[3], line_no, "scroll_to y must be double")
    return ScrollTo(key, x, parse_double_strict(y, line_no))
  }
  if cmd == "stream_cancel" {
    if toks.length() != 3 {
      raise InvalidSyntax(line_no, "stream_cancel requires <id> <epoch>")
    }
  } else if toks.length() != 5 {
    raise InvalidSyntax(
      line_no,
      cmd + " requires <id> <epoch> <seq> \"payload\"",
    )
  }
  let id = word_arg(toks[1], line_no, "stream id must be u32")
  let id = parse_u32_strict(id, line_no)
  let epoch = word_arg(toks[2], line_no, "stream epoch must be u64")
  let epoch = parse_u64_strict(epoch, line_no)
  if cmd == "stream_cancel" {
    return StreamCancel(id, epoch)
  }
  let seq = word_arg(toks[3], line_no, "stream seq must be u64")
  let seq = parse_u64_strict(seq, line_no)
  guard toks[4] is Str(payload) else {
    raise InvalidSyntax(line_no, "stream payload must be string")
  }
  if cmd == "stream_replace" {
    StreamReplace(id, epoch, seq, payload)
  } else {
    StreamAppend(id, epoch, seq, payload)
  }
}

///|
fn ScriptParser::check_event_time(
  self : ScriptParser,
  at_ns : UInt64,
) -> Unit raise ScriptParseError {
  if at_ns < self.prev_ev_ns {
    raise NonMonotonicTimestamp(self.line_no)
  }
}

///|
/// Puts an event in the ring of the open frame. One that cannot be encoded raises before anything
/// changes, so a line that fails leaves the parser as it was.
fn ScriptParser::push_event(
  self : ScriptParser,
  at_ns : UInt64,
  ev : HostEvent,
) -> Unit raise ScriptParseError {
  self.check_event_time(at_ns)
  let _ = encode_event_ring([ev]) catch {
    err => raise RingEncodeFailed(self.line_no, err)
  }
  self.prev_ev_ns = at_ns
  self.cur_has_in_ring = true
  self.cur_events.push(ev)
}

///|
fn ScriptParser::push_pointer(
  self : ScriptParser,
  toks : Array[ScriptTok],
) -> Unit raise ScriptParseError {
  let line_no = self.line_no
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
  let fields = ScriptFields::new(line_no, "ptr", self.cur_now_ns)
  let mut seq_id = 0U
  let mut btn : PointerButton = Primary
  let mut mods = 0U
  let mut x_pt : Float = 0.0
  let mut y_pt : Float = 0.0
  for i = 2; i < toks.length(); i = i + 1 {
    match fields.split_event(toks[i]) {
      None => ()
      Some(("x", v)) => x_pt = parse_float_strict(v, line_no)
      Some(("y", v)) => y_pt = parse_float_strict(v, line_no)
      Some(("seq", v)) => seq_id = parse_u32_strict(v, line_no)
      Some(("btn", v)) =>
        btn = match v {
          "primary" => Primary
          "secondary" => Secondary
          "aux" => Aux
          "back" => Back
          "forward" => Forward
          _ => raise InvalidSyntax(line_no, "invalid btn: " + v)
        }
      Some(("mod", v)) => mods = parse_modifiers(v, line_no)
      Some((name, v)) => raise fields.unknown("\{name}=\{v}")
    }
  }
  if !fields.seen.contains("x") || !fields.seen.contains("y") {
    raise InvalidSyntax(line_no, "ptr requires x= and y=")
  }
  let { win, at_ns, .. } = fields
  self.push_event(
    at_ns,
    Pointer(win, at_ns, seq_id, phase, btn, mods, x_pt, y_pt),
  )
}

///|
fn ScriptParser::push_scroll(
  self : ScriptParser,
  toks : Array[ScriptTok],
) -> Unit raise ScriptParseError {
  let line_no = self.line_no
  if toks.length() < 6 {
    raise InvalidSyntax(line_no, "scroll requires phase, x, y, dx, dy")
  }
  let phase : ScrollPhase = match toks[1] {
    Word("none") => None
    Word("began") => Began
    Word("changed") => Changed
    Word("ended") => Ended
    Word("cancelled") => Cancelled
    _ => raise InvalidSyntax(line_no, "invalid scroll phase")
  }
  let fields = ScriptFields::new(line_no, "scroll", self.cur_now_ns)
  let mut momentum : MomentumPhase = None
  let mut precise = true
  let mut mods = 0U
  let mut x_pt : Float = 0.0
  let mut y_pt : Float = 0.0
  let mut dx_pt : Float = 0.0
  let mut dy_pt : Float = 0.0
  for i = 2; i < toks.length(); i = i + 1 {
    match fields.split_event(toks[i]) {
      None => ()
      Some(("x", v)) => x_pt = parse_float_strict(v, line_no)
      Some(("y", v)) => y_pt = parse_float_strict(v, line_no)
      Some(("dx", v)) => dx_pt = parse_float_strict(v, line_no)
      Some(("dy", v)) => dy_pt = parse_float_strict(v, line_no)
      Some(("precise", v)) =>
        precise = match v {
          "1" | "true" => true
          "0" | "false" => false
          _ => raise InvalidSyntax(line_no, "invalid precise")
        }
      Some(("momentum", v)) =>
        momentum = match v {
          "none" => None
          "began" => Began
          "changed" => Changed
          "ended" => Ended
          _ => raise InvalidSyntax(line_no, "invalid momentum")
        }
      Some(("mod", v)) => mods = parse_modifiers(v, line_no)
      Some((name, v)) => raise fields.unknown("\{name}=\{v}")
    }
  }
  for name in ["x", "y", "dx", "dy"] {
    if !fields.seen.contains(name) {
      raise InvalidSyntax(line_no, "scroll requires x=, y=, dx=, dy=")
    }
  }
  let { win, at_ns, .. } = fields
  self.push_event(
    at_ns,
    Scroll(win, at_ns, phase, momentum, precise, mods, x_pt, y_pt, dx_pt, dy_pt),
  )
}

///|
fn ScriptParser::push_signal(
  self : ScriptParser,
  toks : Array[ScriptTok],
) -> Unit raise ScriptParseError {
  let line_no = self.line_no
  if toks.length() < 2 {
    raise InvalidSyntax(line_no, "signal requires kind")
  }
  let kind = word_arg(toks[1], line_no, "signal kind must be word")
  let (next, sig) : (Int32, HostSignal) = match kind {
    "occluded" => (2, WindowOccluded)
    "exposed" => (2, WindowExposed)
    "close" => (2, CloseRequested)
    "focus" | "appearance" => {
      if toks.length() < 3 {
        raise InvalidSyntax(line_no, "signal \{kind} requires 0|1")
      }
      let on = match toks[2] {
        Word("1") => true
        Word("0") => false
        _ => raise InvalidSyntax(line_no, "signal \{kind} expects 0|1")
      }
      (
        3,
        if kind == "focus" {
          WindowFocusChanged(on)
        } else {
          AppearanceChanged(on)
        },
      )
    }
    "viewport" => {
      if toks.length() < 5 {
        raise InvalidSyntax(
          line_no, "signal viewport requires <w_px> <h_px> <scale>",
        )
      }
      let w = word_arg(toks[2], line_no, "viewport w_px")
      let w = parse_i32_strict(w, line_no)
      let h = word_arg(toks[3], line_no, "viewport h_px")
      let h = parse_i32_strict(h, line_no)
      let scale = word_arg(toks[4], line_no, "viewport scale")
      (5, ViewportChanged(w, h, parse_float_strict(scale, line_no)))
    }
    "moved" => {
      if toks.length() < 4 {
        raise InvalidSyntax(line_no, "signal moved requires <x_pt> <y_pt>")
      }
      let x = word_arg(toks[2], line_no, "moved x_pt")
      let x = parse_float_strict(x, line_no)
      let y = word_arg(toks[3], line_no, "moved y_pt")
      (4, WindowMoved(x, parse_float_strict(y, line_no)))
    }
    _ => raise InvalidSyntax(line_no, "unknown signal kind: " + kind)
  }
  let fields = ScriptFields::new(line_no, "signal", self.cur_now_ns)
  for i = next; i < toks.length(); i = i + 1 {
    if fields.split_event(toks[i]) is Some((name, v)) {
      raise fields.unknown("\{name}=\{v}")
    }
  }
  let { win, at_ns, .. } = fields
  self.push_event(at_ns, Signal(win, at_ns, sig))
}

///|
fn ScriptParser::push_key(
  self : ScriptParser,
  toks : Array[ScriptTok],
) -> Unit raise ScriptParseError {
  let line_no = self.line_no
  let segs : Array[Array[ScriptTok]] = [[]]
  for tok in toks {
    match tok {
      Sep => segs.push([])
      t => segs[segs.length() - 1].push(t)
    }
  }
  let hdr = segs[0]
  if hdr.length() < 3 {
    raise InvalidSyntax(line_no, "key requires phase and code=")
  }
  let phase : KeyPhase = match hdr[1] {
    Word("down") => Down
    Word("up") => Up
    Word("repeat") => Repeat
    _ => raise InvalidSyntax(line_no, "invalid key phase")
  }
  let fields = ScriptFields::new(line_no, "key", self.cur_now_ns)
  let mut keycode = 0U
  let mut mods = 0U
  let mut composing = false
  let mut synthetic = false
  let mut session = 0U
  let mut seq = 0UL
  let mut unmod : String? = None
  for i = 2; i < hdr.length(); i = i + 1 {
    match hdr[i] {
      Word("composing") if composing =>
        raise DuplicateField(line_no, "composing")
      Word("composing") => composing = true
      Word("synthetic") if synthetic =>
        raise DuplicateField(line_no, "synthetic")
      Word("synthetic") => synthetic = true
      Word("unmod=") => {
        unmod = Some(
          quoted_arg(hdr, i, "unmod", unmod, line_no, "unmod= requires string"),
        )
        continue i + 2
      }
      tok =>
        match fields.split_event(tok) {
          None => ()
          Some(("code", v)) => keycode = parse_u32_strict(v, line_no)
          Some(("mod", v)) => mods = parse_modifiers(v, line_no)
          Some(("session", v)) => session = parse_u32_strict(v, line_no)
          Some(("seq", v)) => seq = parse_u64_strict(v, line_no)
          Some((name, v)) => raise fields.unknown("\{name}=\{v}")
        }
    }
  }
  if !fields.seen.contains("code") {
    raise InvalidSyntax(line_no, "key requires code=")
  }
  let { win, at_ns, .. } = fields
  // A line that is wrong in both says so of its time first.
  self.check_event_time(at_ns)
  let interps : Array[KeyInterp] = []
  for i = 1; i < segs.length(); i = i + 1 {
    interps.push(parse_interp_segment(segs[i], line_no))
  }
  self.push_event(
    at_ns,
    Key(
      win,
      at_ns,
      keycode,
      mods,
      phase,
      composing,
      synthetic,
      session,
      seq,
      unmod.unwrap_or(""),
      interps,
    ),
  )
}

///|
/// Compile a line-based `--script` DSL string into `ScriptFrame`s whose in-ring events
/// are encoded via `encode_event_ring`.
pub fn compile_script(
  source : String,
) -> Array[ScriptFrame] raise ScriptParseError {
  for i = 0; i < source.length(); i = i + 1 {
    if source.code_unit_at(i).to_int() == 13 {
      raise CarriageReturnNotAllowed(1)
    }
  }
  let parser = ScriptParser::new()
  let frames : Array[ScriptFrame] = []
  let len = source.length()
  let mut line_start = 0
  while line_start <= len {
    let mut line_end = line_start
    while line_end < len && source.code_unit_at(line_end).to_int() != 10 {
      line_end = line_end + 1
    }
    let raw_line = source.unsafe_substring(start=line_start, end=line_end)
    if parser.feed_line(raw_line) is Some(frame) {
      frames.push(frame)
    }
    if line_end == len {
      break
    }
    line_start = line_end + 1
  }
  if parser.flush() is Some(frame) {
    frames.push(frame)
  }
  frames
}
