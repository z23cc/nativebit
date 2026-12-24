///|
priv struct Person {
  mut name : String
  /// It is drawn as a person, and not as a box.
  mut actor : Bool
  /// The box it is in, or -1.
  mut box : Int32
}

///|
priv enum Event {
  Message(Edge)
  /// Over the participants from the first to the last, or beside one: at -1 on its left, at 1 on its
  /// right.
  Note(Int32, Int32, side~ : Int32, String)
  /// A frame around the rows of its parts. The word of the first one is its kind.
  Frame(Array[Part])
  /// A participant becomes active, or ends that.
  Start(Int32)
  End(Int32)
}

///|
priv struct Part {
  word : String
  /// Its condition, or "".
  text : String
  events : Array[Event]
}

///|
priv struct Sequence {
  people : Array[Person]
  index : Map[String, Int32]
  /// The titles of the boxes around participants.
  boxes : Array[String]
  events : Array[Event]
}

///|
let max_people : Int32 = 50

///|
/// The line of a message and the marks at its ends. Half arrows are not drawn, so none is taken.
fn Reader::arrow(self : Reader) -> (Pen, Tip, Tip) raise Refused {
  let start : Tip = if self.take("<<") { Arrow } else { Plain }
  guard self.take("-") else { raise Refused }
  let pen : Pen = if self.take("-") { Dotted } else { Solid }
  let end : Tip = if self.take(">>") {
    Arrow
  } else if start is Arrow {
    raise Refused
  } else if self.take(">") {
    Plain
  } else if self.take("x") || self.take("X") {
    Cross
  } else if self.take(")") {
    Open
  } else {
    raise Refused
  }
  (pen, start, end)
}

///|
/// What ends the name of a participant before a message, but for `>` and the like.
let stops : Array[String] = [
  "--", "-x", "-X", "-)", "-\\", "-/", "-|\\", "-|/", "/|-", "\\|-", "//-", "\\\\-",
  "()",
]

///|
/// The words that begin a statement, or stand in one. No name in a message begins with one.
let keywords : Array[String] = [
  "accdescr", "acctitle", "activate", "actor", "alt", "and", "autonumber", "box",
  "break", "create", "critical", "deactivate", "destroy", "details", "else", "end",
  "link", "links", "loop", "note", "off", "opt", "option", "over", "par", "par_over",
  "participant", "properties", "rect", "sequencediagram", "title",
]

///|
/// The next word in small letters if it is a keyword, or "".
fn Reader::keyword(self : Reader) -> String {
  let start = self.at
  let word = self.word()
  if keywords.contains(word) && !(word == "title" && self.peek() == '-') {
    word
  } else {
    self.at = start
    ""
  }
}

///|
fn Reader::word(self : Reader) -> String {
  self
  .run(c => c.is_ascii_alphabetic() || c.is_ascii_digit() || c == '_')
  .to_lower()
}

///|
/// A text of a sequence diagram. A `;` or a `#` that belongs to no entity ends it, and what follows
/// the `#` in its line is a comment.
fn Reader::text(self : Reader) -> String raise Refused {
  let start = self.at
  let mut end = start
  while !self.is_done() {
    if !self.take("#") {
      self.at += 1
    } else if self.word() == "" || !self.take(";") {
      self.run(c => c != '\n') |> ignore
      break
    }
    end = self.at
  }
  let text = String::from_array(self.text[start:end])
  let text = text.trim()
  let text = match text {
    [.. "wrap:", .. rest]
    | [.. "nowrap:", .. rest]
    | [.. ":wrap:", .. rest]
    | [.. ":nowrap:", .. rest] => rest
    _ => text
  }
  let text = clean(text, plain=true)
  guard text.length() <= max_label else { raise Refused }
  text
}

///|
/// The participant that a message or a note names. It is new, or has been there before.
fn Sequence::person(self : Sequence, r : Reader) -> Int32 raise Refused {
  r.blanks()
  guard r.keyword() == "" else { raise Refused }
  let start = r.at
  r.run(c => !"/\\+()<>-:,;\n".contains_char(c)) |> ignore
  while !stops.any(stop => r.has(stop)) {
    let at = r.at
    r.run(c => c == '-') |> ignore
    if r.run(c => !"+<>-:,;\n".contains_char(c)) == "" {
      r.at = at
      break
    }
  }
  self.mention(r.since(start))
}

///|
fn Sequence::mention(self : Sequence, id : String) -> Int32 raise Refused {
  let id = id.trim(chars=" \t").to_owned()
  if self.index.get(id) is Some(i) {
    return i
  }
  let i = self.people.length()
  guard id != "" && i < max_people && id.length() <= max_label else {
    raise Refused
  }
  self.index[id] = i
  self.people.push({ name: clean(id, plain=true), actor: false, box: -1, })
  i
}

///|
/// What follows `participant` or `actor`: a name, and maybe `as` and how it is called. Without that,
/// it changes nothing of a participant that was there before.
fn Sequence::introduce(
  self : Sequence,
  r : Reader,
  actor~ : Bool,
  box~ : Int32,
) -> Unit raise Refused {
  let taken = "<>:\n,;@"
  r.blanks()
  let start = r.at
  let mut id = r.run(c => !is_blank(c) && !taken.contains_char(c))
  r.blanks()
  let alias_ = r.word() == "as" && (is_blank(r.peek()) || r.is_done())
  if !alias_ {
    r.at = start
    id = r.run(c => !taken.contains_char(c))
    guard r.is_done() else { raise Refused }
  }
  let was = self.people.length()
  let i = self.mention(id)
  let person = self.people[i]
  if alias_ {
    person.name = r.text()
  }
  if alias_ || i == was {
    person.actor = actor
  }
  if box >= 0 && person.box != box {
    // The participants of a box stand side by side.
    let beside = k => self.people.get(k) is Some(p) && p.box == box
    guard person.box < 0 &&
      (beside(i - 1) || beside(i + 1) || !self.people.any(p => p.box == box)) else {
      raise Refused
    }
    person.box = box
  }
}

///|
/// Reads a sequence diagram as Mermaid does. Colors are read over.
fn read_sequence(r : Reader) -> Sequence raise Refused {
  let s : Sequence = { people: [], index: Map([]), boxes: [], events: [], }
  guard r.keyword() == "sequencediagram" else { raise Refused }
  // The parts of each frame that the text is in, from the outside.
  let open : Array[Array[Part]] = []
  let mut count = 0
  let mut box = -1
  let mut numbered = false
  let mut number = 1
  let mut step = 1
  for ;; {
    r.run(c => is_blank(c) || c is ('\n' | ';')) |> ignore
    guard r.at < r.text.length() else { break }
    if r.peek() is ('#' | '%') {
      r.run(c => c != '\n') |> ignore
      continue
    }
    count += 1
    guard count <= max_links else { raise Refused }
    let events = if open.last() is Some(parts) {
      parts[parts.length() - 1].events
    } else {
      s.events
    }
    let word = r.keyword()
    // Only participants are declared in a box.
    guard box < 0 || word is ("participant" | "actor" | "end") else {
      raise Refused
    }
    match word {
      "participant" | "actor" => s.introduce(r, actor=word == "actor", box~)
      "box" => {
        box = s.boxes.length()
        s.boxes.push(without_color(r.text()))
      }
      "loop" | "opt" | "alt" | "par" | "critical" | "break" | "rect" => {
        let text = r.text()
        // That of a `rect` is its color.
        let text = if word == "rect" { "" } else { text }
        open.push([{ word, text, events: [], }])
        guard open.length() <= max_depth else { raise Refused }
      }
      "else" | "and" | "option" => {
        guard open.last() is Some(parts) &&
          (parts[0].word, word)
          is (("alt", "else") | ("par", "and") | ("critical", "option")) else {
          raise Refused
        }
        parts.push({ word, text: r.text(), events: [], })
      }
      "end" =>
        if box >= 0 {
          guard s.people.any(p => p.box == box) else { raise Refused }
          box = -1
        } else {
          guard open.pop() is Some(parts) else { raise Refused }
          if open.last() is Some(around) {
            around[around.length() - 1].events.push(Frame(parts))
          } else {
            s.events.push(Frame(parts))
          }
        }
      "note" => {
        r.blanks()
        let place = r.word()
        r.blanks()
        guard place == "over" ||
          (place is ("left" | "right") && r.word() == "of") else {
          raise Refused
        }
        let side = match place {
          "left" => -1
          "right" => 1
          _ => 0
        }
        let a = s.person(r)
        let b = if side == 0 && r.take(",") { s.person(r) } else { a }
        guard r.take(":") else { raise Refused }
        events.push(Note(a.min(b), a.max(b), side~, r.text()))
      }
      "activate" | "deactivate" => {
        r.blanks()
        let i = s.mention(r.run(c => !"<>:\n,;@".contains_char(c)))
        guard r.is_done() else { raise Refused }
        activate(events, i, word == "activate")
      }
      "autonumber" => {
        r.blanks()
        let word = r.keyword()
        guard word is ("" | "off") else { raise Refused }
        numbered = word == ""
        // A comment may follow.
        let ends = () => r.is_done() || r.peek() is ('#' | '%')
        r.blanks()
        if numbered && !ends() {
          number = r.count()
          r.blanks()
          step = if ends() { 1 } else { r.count() }
          r.blanks()
        }
        guard ends() else { raise Refused }
      }
      "acctitle" | "accdescr" if r.skip_told(brace=word == "accdescr") => ()
      "" => {
        let from = s.person(r)
        let (pen, start, end) = r.arrow()
        r.blanks()
        let on = r.take("+")
        let off = !on && r.take("-")
        let to = s.person(r)
        guard r.take(":") else { raise Refused }
        let text = r.text()
        let label = if numbered { "\{number}. \{text}" } else { text }
        number += step
        events.push(Message({ from, to, label, pen, start, end, }))
        if on {
          activate(events, to, true)
        }
        if off {
          activate(events, from, false)
        }
      }
      _ => raise Refused
    }
  }
  guard open.is_empty() && box < 0 && !s.people.is_empty() else {
    raise Refused
  }
  s
}

///|
fn activate(events : Array[Event], i : Int32, on : Bool) -> Unit {
  // Made active by the message before, it begins with that.
  if on && events.last() is Some(Message(e)) && e.to == i {
    events.insert(events.length() - 1, Start(i))
  } else {
    events.push(if on { Start(i) } else { End(i) })
  }
}

///|
/// A whole number from 1 to 999999.
fn Reader::count(self : Reader) -> Int32 raise Refused {
  let digits = self.run(c => c.is_ascii_digit())
  guard digits.length() <= 6 else { raise Refused }
  let count = digits.iter().fold(init=0, (n, c) => n * 10 + c.to_int() - 48)
  guard count > 0 else { raise Refused }
  count
}

///|
/// The title of a box without the color before it, which is a function or a name of CSS.
fn without_color(text : String) -> String {
  let r : Reader = { text: text.to_array(), at: 0, }
  let word = r.word()
  r.blanks()
  if word is ("rgb" | "rgba" | "hsl" | "hsla") && r.peek() == '(' {
    return text.rev_find(")").map_or("", k => text[k + 1:].trim().to_owned())
  }
  if word != "" && color_names.contains(",\{word},") {
    String::from_array(r.text[r.at:])
  } else {
    text
  }
}

///|
let color_names : String =
  #|,aliceblue,antiquewhite,aqua,aquamarine,azure,beige,bisque,black,blanchedalmond,blue,blueviolet,
  #|,brown,burlywood,cadetblue,chartreuse,chocolate,coral,cornflowerblue,cornsilk,crimson,cyan,
  #|,darkblue,darkcyan,darkgoldenrod,darkgray,darkgreen,darkgrey,darkkhaki,darkmagenta,darkolivegreen,
  #|,darkorange,darkorchid,darkred,darksalmon,darkseagreen,darkslateblue,darkslategray,darkslategrey,
  #|,darkturquoise,darkviolet,deeppink,deepskyblue,dimgray,dimgrey,dodgerblue,firebrick,floralwhite,
  #|,forestgreen,fuchsia,gainsboro,ghostwhite,gold,goldenrod,gray,green,greenyellow,grey,honeydew,
  #|,hotpink,indianred,indigo,ivory,khaki,lavender,lavenderblush,lawngreen,lemonchiffon,lightblue,
  #|,lightcoral,lightcyan,lightgoldenrodyellow,lightgray,lightgreen,lightgrey,lightpink,lightsalmon,
  #|,lightseagreen,lightskyblue,lightslategray,lightslategrey,lightsteelblue,lightyellow,lime,
  #|,limegreen,linen,magenta,maroon,mediumaquamarine,mediumblue,mediumorchid,mediumpurple,
  #|,mediumseagreen,mediumslateblue,mediumspringgreen,mediumturquoise,mediumvioletred,midnightblue,
  #|,mintcream,mistyrose,moccasin,navajowhite,navy,oldlace,olive,olivedrab,orange,orangered,orchid,
  #|,palegoldenrod,palegreen,paleturquoise,palevioletred,papayawhip,peachpuff,peru,pink,plum,
  #|,powderblue,purple,rebeccapurple,red,rosybrown,royalblue,saddlebrown,salmon,sandybrown,seagreen,
  #|,seashell,sienna,silver,skyblue,slateblue,slategray,slategrey,snow,springgreen,steelblue,tan,teal,
  #|,thistle,tomato,transparent,turquoise,violet,wheat,white,whitesmoke,yellow,yellowgreen,
