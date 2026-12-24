///|
/// Why a text is no formula here: the command, or what is wrong with it.
#derive(Debug)
pub(all) suberror MathError {
  Unsupported(String)
}

///|
/// Longer formulas, deeper ones and those with more cells are refused, whatever is in them.
let max_length : Int32 = 4000

///|
let max_depth : Int32 = 80

///|
let max_cells : Int32 = 1000

///|
/// TeX's classes of what stands in a row. They say how much room is between two neighbours.
priv enum Class {
  Ord
  Op
  Bin
  Rel
  Open
  Close
  Punct
  Inner
}

///|
priv enum Face {
  Italic
  Upright
  Bold
  Blackboard
  Script
  Fraktur
}

///|
/// Where scripts stand over and under an operator, and not beside it.
priv enum Limits {
  Never
  /// In a formula of its own line.
  Display
  Always
}

///|
priv enum Node {
  Sym(Int32, Class)
  Row(Array[Node])
  /// Between fences when their code points are not 0. The style is that of `Style`, or -1.
  Frac(Node, Node, line~ : Bool, left~ : Int32, right~ : Int32, style~ : Int32)
  Root(Node, Node?)
  Scripts(Node, sub~ : Node?, sup~ : Node?)
  /// Centred over and under another, in the size of scripts.
  Stack(Node, over~ : Node?, under~ : Node?)
  /// A large operator, and a name that takes scripts like one.
  Big(Int32, limits~ : Limits)
  Name(Node, limits~ : Limits)
  Fence(Int32, Array[Node], Int32)
  /// A fence as high as the `Fence` that it stands in.
  Middle(Int32)
  /// A fence at least so many em high.
  Sized(Int32, Double, Class)
  Grid(Grid)
  Accent(Int32, Node, wide~ : Bool)
  Line(Node, over~ : Bool)
  Brace(Int32, Node, over~ : Bool)
  Boxed(Node)
  Text(String, Face)
  Space(Double)
  /// 0 is a formula of its own line, 1 one in a line, 2 a script and 3 a script of one.
  Style(Int32, Node)
  As(Class, Node)
}

///|
priv struct Grid {
  rows : Array[Array[Node]]
  /// `l`, `c` or `r` for each column. The columns after them are centred.
  align : String
  left : Int32
  right : Int32
  /// The columns and the rows with a line before them, once for each line.
  bars : Array[Int32]
  lines : Array[Int32]
  /// Rows of extra room after a row, in em.
  gaps : Array[Double]
  /// Formulas aligned at a sign: right and left by turns, and nothing in between.
  pairs : Bool
  display : Bool
  small : Bool
}

///|
/// Name, code point and class of each symbol. The classes are `o` an ordinary one, `g` a small Greek
/// letter, `b` a binary operator, `r` a relation, `(` and `)` fences, `,` punctuation, `i` dots,
/// `B` a large operator with limits and `I` one without.
let symbol_table : String =
  #|alpha 3b1 g beta 3b2 g gamma 3b3 g delta 3b4 g epsilon 3f5 g varepsilon 3b5 g zeta 3b6 g
  #|eta 3b7 g theta 3b8 g vartheta 3d1 g iota 3b9 g kappa 3ba g lambda 3bb g mu 3bc g nu 3bd g
  #|xi 3be g omicron 3bf g pi 3c0 g varpi 3d6 g rho 3c1 g varrho 3f1 g sigma 3c3 g varsigma 3c2 g
  #|tau 3c4 g upsilon 3c5 g phi 3d5 g varphi 3c6 g chi 3c7 g psi 3c8 g omega 3c9 g
  #|Gamma 393 o Delta 394 o Theta 398 o Lambda 39b o Xi 39e o Pi 3a0 o Sigma 3a3 o
  #|Upsilon 3a5 o Phi 3a6 o Psi 3a8 o Omega 3a9 o
  #|infty 221e o partial 2202 o nabla 2207 o forall 2200 o exists 2203 o nexists 2204 o
  #|emptyset 2205 o varnothing 2205 o hbar 210f o ell 2113 o Re 211c o Im 2111 o wp 2118 o
  #|aleph 2135 o beth 2136 o angle 2220 o measuredangle 2221 o triangle 25b3 o top 22a4 o bot 22a5 o
  #|neg ac o lnot ac o prime 2032 o square 25a1 o Box 25a1 o blacksquare 25a0 o checkmark 2713 o
  #|clubsuit 2663 o diamondsuit 2662 o heartsuit 2661 o spadesuit 2660 o flat 266d o natural 266e o
  #|sharp 266f o complement 2201 o surd 221a o eth f0 o S a7 o P b6 o imath 1d6a4 o jmath 1d6a5 o
  #|cdots 22ef i ldots 2026 i dots 2026 i dotsc 2026 i dotsb 22ef i vdots 22ee o ddots 22f1 i
  #|pm b1 b mp 2213 b times d7 b div f7 b cdot 22c5 b ast 2217 b star 22c6 b circ 2218 b
  #|bullet 2219 b cap 2229 b cup 222a b setminus 2216 b wedge 2227 b land 2227 b vee 2228 b
  #|lor 2228 b oplus 2295 b ominus 2296 b otimes 2297 b oslash 2298 b odot 2299 b uplus 228e b
  #|sqcap 2293 b sqcup 2294 b diamond 22c4 b wr 2240 b dagger 2020 b ddagger 2021 b intercal 22ba b
  #|lt 3c r gt 3e r le 2264 r leq 2264 r leqq 2266 r leqslant 2a7d r ge 2265 r geq 2265 r geqq 2267 r
  #|geqslant 2a7e r ne 2260 r neq 2260 r ll 226a r gg 226b r approx 2248 r equiv 2261 r sim 223c r
  #|simeq 2243 r cong 2245 r propto 221d r doteq 2250 r triangleq 225c r coloneqq 2254 r in 2208 r
  #|notin 2209 r ni 220b r subset 2282 r supset 2283 r subseteq 2286 r supseteq 2287 r
  #|subsetneq 228a r supsetneq 228b r nsubseteq 2288 r nsupseteq 2289 r sqsubset 228f r
  #|sqsupset 2290 r sqsubseteq 2291 r sqsupseteq 2292 r mid 2223 r nmid 2224 r parallel 2225 r
  #|nparallel 2226 r perp 27c2 r vdash 22a2 r dashv 22a3 r models 22a8 r vDash 22a8 r Vdash 22a9 r
  #|nvdash 22ac r nvDash 22ad r prec 227a r succ 227b r preceq 2aaf r succeq 2ab0 r asymp 224d r
  #|lesssim 2272 r gtrsim 2273 r lessgtr 2276 r gtrless 2277 r lessapprox 2a85 r gtrapprox 2a86 r
  #|bowtie 22c8 r vartriangleleft 22b2 r vartriangleright 22b3 r trianglelefteq 22b4 r
  #|trianglerighteq 22b5 r therefore 2234 r because 2235 r
  #|to 2192 r rightarrow 2192 r leftarrow 2190 r gets 2190 r leftrightarrow 2194 r uparrow 2191 r
  #|downarrow 2193 r updownarrow 2195 r Rightarrow 21d2 r Leftarrow 21d0 r Leftrightarrow 21d4 r
  #|Uparrow 21d1 r Downarrow 21d3 r Updownarrow 21d5 r longrightarrow 27f6 r longleftarrow 27f5 r
  #|longleftrightarrow 27f7 r Longrightarrow 27f9 r Longleftarrow 27f8 r Longleftrightarrow 27fa r
  #|iff 27fa r implies 27f9 r impliedby 27f8 r mapsto 21a6 r longmapsto 27fc r hookrightarrow 21aa r
  #|hookleftarrow 21a9 r rightharpoonup 21c0 r rightharpoondown 21c1 r leftharpoonup 21bc r
  #|rightleftharpoons 21cc r nearrow 2197 r searrow 2198 r swarrow 2199 r nwarrow 2196 r
  #|nleftarrow 219a r nrightarrow 219b r nRightarrow 21cf r nLeftarrow 21cd r colon 3a ,
  #|langle 27e8 ( lceil 2308 ( lfloor 230a ( lbrace 7b ( lbrack 5b ( lvert 7c ( lVert 2016 (
  #|llbracket 27e6 ( rangle 27e9 ) rceil 2309 ) rfloor 230b ) rbrace 7d ) rbrack 5d ) rvert 7c )
  #|rVert 2016 ) rrbracket 27e7 ) vert 7c o Vert 2016 o | 2016 o backslash 5c o
  #|sum 2211 B prod 220f B coprod 2210 B bigcup 22c3 B bigcap 22c2 B bigvee 22c1 B bigwedge 22c0 B
  #|bigoplus 2a01 B bigotimes 2a02 B bigodot 2a00 B biguplus 2a04 B bigsqcup 2a06 B
  #|int 222b I iint 222c I iiint 222d I oint 222e I
  #|{ 7b ( } 7d ) % 25 o $ 24 o & 26 o # 23 o _ 5f o

///|
/// The symbols by name, and by code point for those written as they are.
let symbols : (Map[String, (Int32, Char)], Map[Int32, Char]) = {
  let by_name : Map[String, (Int32, Char)] = Map([])
  let by_code : Map[Int32, Char] = Map([])
  let words = symbol_table
    .replace_all(old="\n", new=" ")
    .split(" ")
    .map(word => word.to_owned())
    .collect()
  for i = 0; i + 2 < words.length(); i = i + 3 {
    let mut code = 0
    for c in words[i + 1] {
      let digit = c.to_int()
      code = code * 16 + (if digit <= 57 { digit - 48 } else { digit - 87 })
    }
    guard words[i + 2].get_char(0) is Some(class) else { continue }
    by_name[words[i]] = (code, class)
    if !by_code.contains(code) {
      by_code[code] = class
    }
  }
  (by_name, by_code)
}

///|
/// Names set upright as operators. Those after the bar take limits.
let names : Map[String, Limits] = {
  let out : Map[String, Limits] = Map([])
  let list = "sin cos tan cot sec csc arcsin arccos arctan sinh cosh tanh coth log ln lg exp arg deg dim ker hom | lim max min sup inf det gcd Pr limsup liminf argmax argmin"
  let mut limits : Limits = Never
  for name in list.split(" ") {
    if name == "|" {
      limits = Display
    } else {
      out[name.to_owned()] = limits
    }
  }
  out
}

///|
let accents : Map[String, (Int32, Bool)] = {
  "hat": (0x302, false),
  "widehat": (0x302, true),
  "tilde": (0x303, false),
  "widetilde": (0x303, true),
  "bar": (0x304, false),
  "vec": (0x20d7, false),
  "dot": (0x307, false),
  "ddot": (0x308, false),
  "acute": (0x301, false),
  "grave": (0x300, false),
  "check": (0x30c, false),
  "breve": (0x306, false),
  "mathring": (0x30a, false),
  "overrightarrow": (0x20d7, true),
  "overleftarrow": (0x20d6, true),
}

///|
let spaces : Map[String, Double] = {
  ",": 3.0 / 18,
  "thinspace": 3.0 / 18,
  ":": 4.0 / 18,
  ">": 4.0 / 18,
  "medspace": 4.0 / 18,
  ";": 5.0 / 18,
  "thickspace": 5.0 / 18,
  "!": -3.0 / 18,
  "negthinspace": -3.0 / 18,
  " ": 1.0 / 3,
  "\n": 1.0 / 3,
  "nobreakspace": 1.0 / 3,
  "enspace": 0.5,
  "quad": 1,
  "qquad": 2,
}

///|
let faces : Map[String, Face] = {
  "mathrm": Upright,
  "mathnormal": Italic,
  "mathit": Italic,
  "mathbf": Bold,
  "boldsymbol": Bold,
  "bm": Bold,
  "pmb": Bold,
  "mathbb": Blackboard,
  "mathcal": Script,
  "mathscr": Script,
  "mathfrak": Fraktur,
}

///|
/// Commands that change the letters up to the end of the group.
let switches : Map[String, Face] = {
  "rm": Upright,
  "it": Italic,
  "bf": Bold,
  "cal": Script,
}

///|
let text_faces : Map[String, Face] = {
  "text": Upright,
  "textrm": Upright,
  "textnormal": Upright,
  "textup": Upright,
  "mbox": Upright,
  "textbf": Bold,
  "textit": Italic,
  "emph": Italic,
}

///|
let styles : Map[String, Int32] = {
  "displaystyle": 0,
  "textstyle": 1,
  "scriptstyle": 2,
  "scriptscriptstyle": 3,
}

///|
/// How high the fences of `\big` and its larger siblings are, in em.
let fence_sizes : Map[String, Double] = {
  "big": 1.2,
  "Big": 1.8,
  "bigg": 2.4,
  "Bigg": 3.0,
}

///|
fn Class::of(letter : Char) -> Class {
  match letter {
    'b' => Bin
    'r' => Rel
    '(' => Open
    ')' => Close
    ',' => Punct
    'i' => Inner
    'B' | 'I' => Op
    _ => Ord
  }
}

///|
/// The code point that has a letter, a digit or a Greek letter in `face`. The Unicode blocks have
/// holes where the letter was there before.
fn in_face(c : Int32, face : Face) -> Int32 raise MathError {
  let (upper, lower, digit) = match face {
    Italic => (0x1d434, 0x1d44e, 0x30)
    Upright => (0x41, 0x61, 0x30)
    Bold => (0x1d400, 0x1d41a, 0x1d7ce)
    Blackboard => (0x1d538, 0, 0)
    Script => (0x1d49c, 0, 0)
    Fraktur => (0x1d504, 0x1d51e, 0)
  }
  let (base, first) = if c >= 0x41 && c <= 0x5a {
    (upper, 0x41)
  } else if c >= 0x61 && c <= 0x7a {
    (lower, 0x61)
  } else if c >= 0x30 && c <= 0x39 {
    if face is Blackboard && c == 0x31 {
      return 0x1d7d9
    }
    (digit, 0x30)
  } else {
    return greek_in_face(c, face)
  }
  guard base != 0 else {
    raise Unsupported("\{c.unsafe_to_char()} in these letters")
  }
  match base + c - first {
    0x1d455 => 0x210e
    0x1d53a => 0x2102
    0x1d53f => 0x210d
    0x1d545 => 0x2115
    0x1d547 => 0x2119
    0x1d548 => 0x211a
    0x1d549 => 0x211d
    0x1d551 => 0x2124
    0x1d49d => 0x212c
    0x1d4a0 => 0x2130
    0x1d4a1 => 0x2131
    0x1d4a3 => 0x210b
    0x1d4a4 => 0x2110
    0x1d4a7 => 0x2112
    0x1d4a8 => 0x2133
    0x1d4ad => 0x211b
    0x1d506 => 0x212d
    0x1d50b => 0x210c
    0x1d50c => 0x2111
    0x1d515 => 0x211c
    0x1d51d => 0x2128
    n => n
  }
}

///|
/// Small Greek letters are italic, whatever the letters around them, and capitals upright. Both are
/// there in bold, and so are the two signs that stand in line with them.
fn greek_in_face(c : Int32, face : Face) -> Int32 {
  let small = if face is Bold { 0x1d6c2 } else { 0x1d6fc }
  match c {
    0x2202 if face is Bold => small + 25
    0x2207 if face is Bold => 0x1d6c1
    0x3f5 => small + 26
    0x3d1 => small + 27
    0x3f0 => small + 28
    0x3d5 => small + 29
    0x3f1 => small + 30
    0x3d6 => small + 31
    _ if c >= 0x3b1 && c <= 0x3c9 => small + c - 0x3b1
    _ if face is Bold && c >= 0x391 && c <= 0x3a9 => 0x1d6a8 + c - 0x391
    _ => c
  }
}

///|
priv struct Parser {
  text : Array[Char]
  mut at : Int32
  mut face : Face
  mut depth : Int32
  mut cells : Int32
}

///|
fn parse(tex : String) -> Array[Node] raise MathError {
  guard tex.length() <= max_length else { raise Unsupported("a long formula") }
  let p : Parser = {
    text: tex.to_array(),
    at: 0,
    face: Italic,
    depth: 0,
    cells: 0,
  }
  let row = p.row()
  if p.next_command() is ("\\" | "cr") {
    p.at = 0
    p.cells = 0
    let grid = Grid::new("", display=true)
    p.rows(grid, () => p.peek() is None)
    return [Grid(grid)]
  }
  guard p.peek() is None else { raise Unsupported(p.rest()) }
  guard !row.is_empty() else { raise Unsupported("an empty formula") }
  row
}

///|
/// The formula from `at` up to the next `end`, which it takes as well.
fn Parser::up_to(self : Parser, end : Char) -> Node raise MathError {
  let from = self.at
  while self.text.get(self.at) is Some(c) && c != end {
    self.at += if c == '\\' { 2 } else { 1 }
  }
  let to = self.at.min(self.text.length())
  let p : Parser = {
    ..self,
    text: self.text[from:to].to_owned(),
    at: 0,
    face: Italic,
  }
  self.expect(end)
  let row = p.row()
  guard p.peek() is None else { raise Unsupported(p.rest()) }
  self.cells = p.cells
  Row(row)
}

///|
/// The next character that is no blank.
fn Parser::peek(self : Parser) -> Char? {
  while self.text.get(self.at) is Some(' ' | '\n' | '\t' | '\r') {
    self.at += 1
  }
  self.text.get(self.at)
}

///|
/// What stands where reading stopped, for an error.
fn Parser::rest(self : Parser) -> String {
  let end = (self.at + 12).min(self.text.length())
  String::from_array(self.text[self.at.min(end):end])
}

///|
/// Takes the command at `at`, where its backslash is, and returns its name.
fn Parser::command(self : Parser) -> String {
  let from = self.at + 1
  self.at = from
  while self.text.get(self.at) is Some('a'..<='z' | 'A'..<='Z') {
    self.at += 1
  }
  if self.at == from && from < self.text.length() {
    self.at += 1
  }
  String::from_array(self.text[from:self.at])
}

///|
/// The name of the command that comes next, "" when there is none.
fn Parser::next_command(self : Parser) -> String {
  guard self.peek() is Some('\\') else { return "" }
  let at = self.at
  let name = self.command()
  self.at = at
  name
}

///|
/// Takes the command that comes next when it is `name`.
fn Parser::take(self : Parser, name : String) -> Bool {
  guard self.next_command() == name else { return false }
  self.command() |> ignore
  true
}

///|
fn Parser::expect(self : Parser, c : Char) -> Unit raise MathError {
  guard self.peek() == Some(c) else { raise Unsupported("no \{c}") }
  self.at += 1
}

///|
/// The characters of a group in braces as they are.
fn Parser::raw(self : Parser) -> String raise MathError {
  self.expect('{')
  let from = self.at
  let mut open = 1
  while self.text.get(self.at) is Some(c) {
    self.at += 1
    match c {
      '\\' => self.at += 1
      '{' => open += 1
      '}' => open -= 1
      _ => ()
    }
    if open == 0 {
      return String::from_array(self.text[from:self.at - 1])
    }
  }
  raise Unsupported("an open group")
}

///|
/// Counts how deep reading is. The way out is not counted when an error ends it all.
fn Parser::enter(self : Parser) -> Unit raise MathError {
  self.depth += 1
  guard self.depth <= max_depth else { raise Unsupported("a deep formula") }
}

///|
/// The argument of a command: a group, or one symbol.
fn Parser::arg(self : Parser) -> Node raise MathError {
  guard self.peek() is Some('{') else { return self.atom() }
  self.at += 1
  let row = self.row()
  self.expect('}')
  Row(row)
}

///|
fn Parser::arg_in(self : Parser, face : Face) -> Node raise MathError {
  let before = self.face
  self.face = face
  let node = self.arg()
  self.face = before
  node
}

///|
/// Everything up to what ends a group, a cell or a pair of fences.
fn Parser::row(self : Parser) -> Array[Node] raise MathError {
  self.enter()
  let out : Array[Node] = []
  let face = self.face
  while self.peek() is Some(c) {
    if c is ('}' | '&') {
      break
    }
    let name = self.next_command()
    if name is ("right" | "end" | "\\" | "cr" | "middle") {
      break
    }
    if styles.get(name) is Some(style) {
      self.command() |> ignore
      out.push(Style(style, Row(self.row())))
      break
    }
    if switches.get(name) is Some(face) {
      self.command() |> ignore
      self.face = face
      continue
    }
    out.push(self.scripts())
  }
  self.face = face
  self.depth -= 1
  out
}

///|
fn Parser::scripts(self : Parser) -> Node raise MathError {
  let mut base = match self.peek() {
    Some('_' | '^' | '\'') => Row([])
    _ => self.atom()
  }
  let mut sub : Node? = None
  let mut sup : Node? = None
  while self.peek() is Some(c) {
    match c {
      '_' if sub is None => {
        self.at += 1
        sub = Some(self.arg())
      }
      '^' if sup is None => {
        self.at += 1
        sup = Some(self.arg())
      }
      '\'' if sup is None => {
        let primes : Array[Node] = []
        while self.peek() == Some('\'') {
          self.at += 1
          primes.push(Sym(0x2032, Ord))
        }
        if self.peek() == Some('^') {
          self.at += 1
          primes.push(self.arg())
        }
        sup = Some(Row(primes))
      }
      '\\' => {
        let limits : Limits = if self.take("limits") {
          Always
        } else if self.take("nolimits") {
          Never
        } else {
          break
        }
        base = match base {
          Big(c, ..) => Big(c, limits~)
          Name(n, ..) => Name(n, limits~)
          _ => raise Unsupported("\\limits")
        }
      }
      _ => break
    }
  }
  if sub is None && sup is None {
    base
  } else {
    Scripts(base, sub~, sup~)
  }
}

///|
/// The code point of the fence after `\left`, `\right` or `\big`, 0 for the one that is not there.
fn Parser::fence(self : Parser) -> Int32 raise MathError {
  let code = match self.peek() {
    Some('\\') => {
      let name = self.command()
      guard symbols.0.get(name) is Some((c, _)) else {
        raise Unsupported("\\\{name}")
      }
      c
    }
    Some(c) => {
      self.at += 1
      match c {
        '.' => return 0
        '<' => 0x27e8
        '>' => 0x27e9
        c => c.to_int()
      }
    }
    None => raise Unsupported("no fence")
  }
  guard glyph_of(code) is Some(g) && !metrics(g).tall.sizes.is_empty() else {
    raise Unsupported("\{code.unsafe_to_char()} as a fence")
  }
  code
}

///|
/// A length such as `4pt` or `1.5em`, in em of a text at 10 pt.
fn read_length(text : String) -> Double raise MathError {
  let text = text.trim()
  let mut n = 0.0
  let mut scale = 0.0
  let mut sign = 1.0
  let mut digits = false
  let mut end = 0
  for i, c in text {
    match c {
      '-' if i == 0 => sign = -1
      '+' if i == 0 => ()
      '0'..<='9' => {
        digits = true
        let digit = (c.to_int() - 48).to_double()
        if scale == 0 {
          n = n * 10 + digit
        } else {
          n += digit * scale
          scale /= 10
        }
      }
      '.' if scale == 0 => scale = 0.1
      _ => break
    }
    end = i + 1
  }
  // A number of many digits is infinite, and two of those cancel to no number at all.
  guard digits && n < 100000 else {
    raise Unsupported("the length \{text.to_owned()}")
  }
  let unit = match text[end:].trim().to_owned() {
    "em" => 1.0
    "ex" => 0.43
    "pt" => 0.1
    "mu" => 1.0 / 18
    "mm" => 0.2845
    "cm" => 2.845
    "in" => 7.227
    _ => raise Unsupported("the length \{text.to_owned()}")
  }
  sign * n * unit
}

///|
/// Reads rows up to `ends`, which the caller takes: the command that ends them, or a brace.
fn Parser::rows(
  self : Parser,
  grid : Grid,
  ends : () -> Bool,
) -> Unit raise MathError {
  let rows = grid.rows
  rows.push([])
  grid.gaps.push(0)
  while true {
    while rows[rows.length() - 1].is_empty() && self.take("hline") {
      grid.lines.push(rows.length() - 1)
    }
    self.cells += 1
    guard self.cells <= max_cells else { raise Unsupported("a large table") }
    rows[rows.length() - 1].push(Row(self.row()))
    if self.peek() == Some('&') {
      self.at += 1
    } else if self.take("\\") || self.take("cr") {
      // A blank before the bracket makes it part of the next cell.
      if self.text.get(self.at) == Some('[') {
        let from = self.at + 1
        while self.text.get(self.at) is Some(c) && c != ']' {
          self.at += 1
        }
        grid.gaps[rows.length() - 1] = read_length(
          String::from_array(self.text[from.min(self.at):self.at]),
        )
        self.expect(']')
      }
      rows.push([])
      grid.gaps.push(0)
    } else if ends() {
      break
    } else {
      raise Unsupported("an open table")
    }
  }
  // The last row may end like the others.
  if rows.last() is Some([Row([])]) && rows.length() > 1 {
    rows.pop() |> ignore
  }
}

///|
fn Grid::new(
  align : String,
  left~ : Char = '\u{0}',
  right~ : Char = '\u{0}',
  pairs~ : Bool = false,
  display~ : Bool = false,
  small~ : Bool = false,
) -> Grid {
  {
    rows: [],
    align,
    left: left.to_int(),
    right: right.to_int(),
    bars: [],
    lines: [],
    gaps: [],
    pairs,
    display,
    small,
  }
}

///|
fn Parser::environment(self : Parser) -> Node raise MathError {
  let name = self.raw()
  let grid = match name {
    "matrix" => Grid::new("")
    "pmatrix" => Grid::new("", left='(', right=')')
    "bmatrix" => Grid::new("", left='[', right=']')
    "Bmatrix" => Grid::new("", left='{', right='}')
    "vmatrix" => Grid::new("", left='|', right='|')
    "Vmatrix" => Grid::new("", left='‖', right='‖')
    "smallmatrix" => Grid::new("", small=true)
    "cases" => Grid::new("ll", left='{')
    "dcases" => Grid::new("ll", left='{', display=true)
    "rcases" => Grid::new("ll", right='}')
    "aligned" | "align" | "align*" | "split" =>
      Grid::new("", pairs=true, display=true)
    "alignedat" | "alignat" | "alignat*" => {
      self.raw() |> ignore
      Grid::new("", pairs=true, display=true)
    }
    "gathered" | "gather" | "gather*" | "equation" | "equation*" =>
      Grid::new("", display=true)
    "array" => {
      let align = StringBuilder()
      let bars = []
      let mut column = 0
      for c in self.raw() {
        match c {
          'l' | 'c' | 'r' => {
            align.write_char(c)
            column += 1
          }
          '|' => bars.push(column)
          ' ' => ()
          _ => raise Unsupported("\{c} for a column")
        }
      }
      { ..Grid::new(align.to_string()), bars, }
    }
    _ => raise Unsupported("the environment \{name}")
  }
  self.rows(grid, () => self.take("end"))
  guard self.raw() == name else { raise Unsupported("another \\end") }
  Grid(grid)
}

///|
/// A group of text. Formulas in it are between dollar signs, and commands are not supported.
fn Parser::words(self : Parser, face : Face) -> Node raise MathError {
  self.expect('{')
  let parts : Array[Node] = []
  let text = StringBuilder()
  let flush = () => {
    if !text.is_empty() {
      parts.push(Text(text.to_string(), face))
      text.reset()
    }
  }
  let mut open = 1
  while self.text.get(self.at) is Some(c) {
    self.at += 1
    match c {
      '\\' => {
        guard self.text.get(self.at)
          is Some(' ' | '%' | '&' | '#' | '_' | '$' | '{' | '}' as c) else {
          raise Unsupported("a command in \\text")
        }
        self.at += 1
        text.write_char(c)
      }
      '$' => {
        flush()
        parts.push(self.up_to('$'))
      }
      '{' => open += 1
      '}' => {
        open -= 1
        if open == 0 {
          flush()
          return Row(parts)
        }
      }
      '~' | '\n' | '\t' | '\r' => text.write_char(' ')
      c => text.write_char(c)
    }
  }
  raise Unsupported("an open group")
}

///|
/// The letters of `name` in upright, with a thin space for a blank.
fn upright(name : String) -> Node {
  Row(
    name
    .iter()
    .map(c => {
      if c == ' ' {
        Node::Space(3.0 / 18)
      } else {
        Sym(c.to_int(), Ord)
      }
    })
    .collect(),
  )
}

///|
/// The symbol of a code point with a class of `symbol_table`.
fn Parser::symbol(self : Parser, code : Int32, class : Char) -> Node {
  match class {
    'B' => Big(code, limits=Display)
    'I' => Big(code, limits=Never)
    _ => Sym(greek_in_face(code, self.face), Class::of(class))
  }
}

///|
/// A symbol that is written as it is.
fn Parser::character(self : Parser, c : Char) -> Node raise MathError {
  self.at += 1
  let code = c.to_int()
  match c {
    'a'..<='z' | 'A'..<='Z' | '0'..<='9' => Sym(in_face(code, self.face), Ord)
    '+' => Sym(code, Bin)
    '-' => Sym(0x2212, Bin)
    '*' => Sym(0x2217, Bin)
    '=' | '<' | '>' | ':' => Sym(code, Rel)
    '(' | '[' => Sym(code, Open)
    ')' | ']' | '!' | '?' => Sym(code, Close)
    ',' | ';' => Sym(code, Punct)
    '/' | '|' | '.' | '"' | '@' => Sym(code, Ord)
    '~' => Space(1.0 / 3)
    _ if code < 128 => raise Unsupported("\{c}")
    _ => {
      if glyph_of(greek_in_face(code, self.face)) is Some(_) {
        return self.symbol(code, symbols.1.get(code).unwrap_or('o'))
      }
      // What the font lacks, such as Chinese, is text.
      let from = self.at - 1
      while self.text.get(self.at) is Some(c) &&
            c.to_int() >= 128 &&
            glyph_of(greek_in_face(c.to_int(), self.face)) is None {
        self.at += 1
      }
      Text(String::from_array(self.text[from:self.at]), Upright)
    }
  }
}

///|
fn Parser::atom(self : Parser) -> Node raise MathError {
  guard self.peek() is Some(c) else { raise Unsupported("an open end") }
  self.enter()
  let node = match c {
    '{' => self.arg()
    '\\' => self.apply(self.command())
    _ => self.character(c)
  }
  self.depth -= 1
  node
}

///|
/// The node of the command `name`, whose arguments come next.
fn Parser::apply(self : Parser, name : String) -> Node raise MathError {
  if symbols.0.get(name) is Some((code, class)) {
    return self.symbol(code, class)
  }
  if names.get(name) is Some(limits) {
    return Name(
      upright(
        match name {
          "limsup" => "lim sup"
          "liminf" => "lim inf"
          "argmax" => "arg max"
          "argmin" => "arg min"
          _ => name
        },
      ),
      limits~,
    )
  }
  if spaces.get(name) is Some(width) {
    return Space(width)
  }
  if accents.get(name) is Some((code, wide)) {
    return Accent(code, self.arg(), wide~)
  }
  if faces.get(name) is Some(face) {
    return self.arg_in(face)
  }
  if text_faces.get(name) is Some(face) {
    return self.words(face)
  }
  if name.length() > 0 && self.sized(name) is Some(node) {
    return node
  }
  match name {
    "frac" | "dfrac" | "tfrac" | "cfrac" => {
      let style = match name {
        "frac" => -1
        "tfrac" => 1
        _ => 0
      }
      let above = self.arg()
      Frac(above, self.arg(), line=true, left=0, right=0, style~)
    }
    "binom" | "dbinom" | "tbinom" => {
      let style = match name {
        "binom" => -1
        "tbinom" => 1
        _ => 0
      }
      let above = self.arg()
      Frac(above, self.arg(), line=false, left=0x28, right=0x29, style~)
    }
    "sqrt" => {
      let mut degree = None
      if self.peek() == Some('[') {
        self.at += 1
        degree = Some(self.up_to(']'))
      }
      Root(self.arg(), degree)
    }
    "left" => {
      let left = self.fence()
      let body = self.row()
      while self.take("middle") {
        body.push(Middle(self.fence()))
        body.append(self.row())
      }
      guard self.take("right") else { raise Unsupported("no \\right") }
      Fence(left, body, self.fence())
    }
    "begin" => self.environment()
    "substack" => {
      self.expect('{')
      let grid = Grid::new("", small=true)
      self.rows(grid, () => self.peek() == Some('}'))
      self.expect('}')
      Grid(grid)
    }
    "operatorname" => {
      let limits : Limits = if self.peek() == Some('*') {
        self.at += 1
        Display
      } else {
        Never
      }
      Name(self.arg_in(Upright), limits~)
    }
    "mathop" => Name(self.arg(), limits=Display)
    "mathord" => As(Ord, self.arg())
    "mathbin" => As(Bin, self.arg())
    "mathrel" => As(Rel, self.arg())
    "mathopen" => As(Open, self.arg())
    "mathclose" => As(Close, self.arg())
    "mathpunct" => As(Punct, self.arg())
    "mathinner" => As(Inner, self.arg())
    "overline" => Line(self.arg(), over=true)
    "underline" => Line(self.arg(), over=false)
    "overbrace" => Brace(0x23de, self.arg(), over=true)
    "underbrace" => Brace(0x23df, self.arg(), over=false)
    "boxed" => Boxed(self.arg())
    "overset" | "stackrel" => {
      let over = Some(self.arg())
      let base = self.arg()
      let class = if name == "stackrel" { Rel } else { base.class() }
      As(class, Stack(base, over~, under=None))
    }
    "underset" => {
      let under = Some(self.arg())
      let base = self.arg()
      As(base.class(), Stack(base, over=None, under~))
    }
    "not" => {
      let base = self.atom()
      As(base.class(), Accent(0x338, base, wide=false))
    }
    "bmod" => As(Bin, upright("mod"))
    "mod" => Row([Space(1), upright("mod"), Space(1.0 / 3)])
    "pmod" =>
      Row([
        Space(1),
        Sym(0x28, Open),
        upright("mod"),
        Space(1.0 / 3),
        self.arg(),
        Sym(0x29, Close),
      ])
    "hspace" => Space(read_length(self.raw()))
    "*" => Sym(0xd7, Bin)
    "limits" | "nolimits" | "" => raise Unsupported("\\\{name} here")
    _ => raise Unsupported("\\\{name}")
  }
}

///|
/// A fence of `\big` and its siblings, whose last letter says on which side of a pair it stands.
fn Parser::sized(self : Parser, name : String) -> Node? raise MathError {
  if fence_sizes.get(name) is Some(size) {
    return Some(Sized(self.fence(), size, Ord))
  }
  let class = match name.get_char(name.length() - 1) {
    Some('l') => Open
    Some('r') => Close
    Some('m') => Rel
    _ => return None
  }
  match fence_sizes.get(name[:name.length() - 1].to_owned()) {
    Some(size) => Some(Sized(self.fence(), size, class))
    None => None
  }
}
