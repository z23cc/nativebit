///|
/// The version of the JSON. Raise it when a reader of the old one would read a new one wrong.
let json_version : Int32 = 1

///|
/// The document as JSON, with all it has.
pub fn write_json(document : Document) -> String {
  let out : Map[String, Json] = Map([
    ("version", int_json(json_version)),
    ("blocks", blocks_json(document.blocks)),
  ])
  Json::object(out).stringify()
}

///|
/// The document that `write_json` wrote, of any size. Set the limits for text from strangers, over
/// which it raises `TooLarge`. A link with a target that `Link::new` refuses is left out, and so is
/// the address of a picture that `Picture::new` refuses.
pub fn read_json(
  text : String,
  max_units? : Int32,
  max_blocks? : Int32,
) -> Document raise FormatError {
  let root = read_root(text, max_units)
  let budget = Ref(max_blocks.unwrap_or(0x7FFFFFFF))
  let blocks = read_blocks(root.get("blocks"), budget)
  if blocks.is_empty() {
    raise Invalid("blocks: there is none")
  }
  let ids : Map[UInt64, Unit] = Map([])
  for block in blocks {
    if ids.contains(block.id) {
      raise Invalid("blocks: two have the id \{block.id}")
    }
    ids[block.id] = ()
  }
  { blocks: ReadOnlyArray::from_array(blocks), }
}

///|
/// Edits as JSON, to send `Update::edits` to a peer.
pub fn write_edits(edits : Array[Edit]) -> String {
  let edits = edits.map(edit => {
    Json::object(
      Map([
        ("from", edit.from.json()),
        ("to", edit.to.json()),
        ("removed", edit.removed.json()),
        ("inserted", edit.inserted.json()),
      ]),
    )
  })
  let out : Map[String, Json] = Map([
    ("version", int_json(json_version)),
    ("edits", Json::array(edits)),
  ])
  Json::object(out).stringify()
}

///|
/// The edits that `write_edits` wrote, for `Editor::apply_remote`. They say what they take away, by
/// which that sees whether they are for the document it has. Of any size, as in `read_json`.
pub fn read_edits(
  text : String,
  max_units? : Int32,
  max_blocks? : Int32,
) -> Array[Edit] raise FormatError {
  let root = read_root(text, max_units)
  let budget = Ref(max_blocks.unwrap_or(0x7FFFFFFF))
  read_array(root.get("edits"), "edits").map(edit => {
    let edit = read_object(Some(edit), "edits")
    {
      from: read_gap(edit.get("from")),
      to: read_gap(edit.get("to")),
      removed: read_slice(edit.get("removed"), "removed", budget),
      inserted: read_slice(edit.get("inserted"), "inserted", budget),
      near: { text: 0UL, offset: 0, },
      start: Other,
    }
  })
}

///|
fn Slice::json(self : Slice) -> Json {
  let out : Map[String, Json] = Map([])
  if !self.head.is_empty() {
    out["text"] = self.head.json()
  }
  if !self.blocks.is_empty() {
    out["blocks"] = blocks_json(self.blocks)
  }
  Json::object(out)
}

///|
fn read_slice(
  json : Json?,
  name : String,
  budget : Ref[Int32],
) -> Slice raise FormatError {
  let slice = read_object(json, name)
  {
    ..no_slice,
    head: match slice.get("text") {
      None => no_inlines
      text => read_inlines(text)
    },
    blocks: match slice.get("blocks") {
      None => []
      blocks => ReadOnlyArray::from_array(read_blocks(blocks, budget))
    },
  }
}

///|
fn int_json(n : Int32) -> Json {
  Json::number(n.to_double())
}

///|
/// A string, as numbers in JSON do not hold 64 bits.
fn id_json(id : UInt64) -> Json {
  Json::string(id.to_string())
}

///|
fn Gap::json(self : Gap) -> Json {
  match self {
    Before(id) => { "before": id_json(id) }
    At(pos) => { "in": id_json(pos.text), "offset": int_json(pos.offset) }
    End => "end"
  }
}

///|
fn blocks_json(blocks : ReadOnlyArray[Block]) -> Json {
  Json::array(blocks.iter().map(block => block.json()).collect())
}

///|
fn Block::json(self : Block) -> Json {
  let out : Map[String, Json] = Map([("id", id_json(self.id))])
  if !self.levels.is_empty() {
    out["levels"] = Json::array(
      self.levels.iter().map(level => level.json()).collect(),
    )
  }
  let put = (kind : String) => out["kind"] = Json::string(kind)
  match self.body {
    Paragraph(text) => {
      put("paragraph")
      out["text"] = text.json()
    }
    Heading(level, text) => {
      put("heading")
      out["level"] = int_json(level.to_int())
      out["text"] = text.json()
    }
    Code(language, code) => {
      put("code")
      out["language"] = Json::string(language)
      out["code"] = Json::string(code)
    }
    Divider => put("divider")
    Picture(picture) => {
      put("picture")
      out["picture"] = picture.json()
    }
    Custom(custom) => {
      put("custom")
      out["name"] = Json::string(custom.kind)
      out["data"] = Json::string(custom.data)
      out["text"] = Json::string(custom.text)
    }
  }
  Json::object(out)
}

///|
fn Level::json(self : Level) -> Json {
  match self {
    Quote(id) => { "quote": id_json(id) }
    Item(id, Bullet) => { "bullet": id_json(id) }
    Item(id, Ordered(n)) => { "ordered": id_json(id), "start": int_json(n) }
    Item(id, Task(done)) => { "task": id_json(id), "done": Json::boolean(done) }
  }
}

///|
fn Picture::json(self : Picture) -> Json {
  let out : Map[String, Json] = Map([("url", Json::string(self.url))])
  if !self.alt.is_empty() {
    out["alt"] = Json::string(self.alt)
  }
  if !self.title.is_empty() {
    out["title"] = Json::string(self.title)
  }
  if self.width is Some(n) {
    out["width"] = int_json(n)
  }
  if self.height is Some(n) {
    out["height"] = int_json(n)
  }
  Json::object(out)
}

///|
fn Inlines::json(self : Inlines) -> Json {
  Json::array(
    self.runs
    .iter()
    .map(run => {
      let out : Map[String, Json] = Map([])
      match run.atom {
        None =>
          out["text"] = Json::string(self.text[run.start:run.end].to_owned())
        Some(Picture(picture)) => out["picture"] = picture.json()
        Some(Mention({ kind, id, label, })) =>
          out["mention"] = {
            "kind": Json::string(kind),
            "id": Json::string(id),
            "label": Json::string(label),
          }
      }
      let style = run.style
      for one in mark_names {
        if style.has(one.0) {
          out[one.1] = Json::boolean(true)
        }
      }
      if style.link is Some(link) {
        let link_json : Map[String, Json] = Map([
          ("url", Json::string(link.url)),
        ])
        if !link.title.is_empty() {
          link_json["title"] = Json::string(link.title)
        }
        out["link"] = Json::object(link_json)
      }
      if style.color is Some(ink) {
        out["color"] = Json::string(ink.name())
      }
      if style.highlight is Some(ink) {
        out["highlight"] = Json::string(ink.name())
      }
      Json::object(out)
    })
    .collect(),
  )
}

///|
let mark_names : ReadOnlyArray[(Mark, String)] = [
  (Bold, "bold"),
  (Italic, "italic"),
  (Underline, "underline"),
  (Strike, "strike"),
  (Code, "code"),
]

///|
/// The name of a tone, or "#rrggbb".
fn Ink::name(self : Ink) -> String {
  match self {
    Tone(tone) =>
      match tone {
        Gray => "gray"
        Red => "red"
        Orange => "orange"
        Yellow => "yellow"
        Green => "green"
        Blue => "blue"
        Purple => "purple"
        Pink => "pink"
      }
    Rgb({ r, g, b, }) => {
      let out = StringBuilder()
      out.write_char('#')
      for byte in [r, g, b] {
        for digit in [byte.to_int() / 16, byte.to_int() % 16] {
          out.write_char("0123456789abcdef".get_char(digit).unwrap_or('0'))
        }
      }
      out.to_string()
    }
  }
}

///|
/// The ink that `Ink::name` wrote.
fn Ink::named(name : StringView) -> Ink? {
  match name {
    "gray" => Some(Tone(Gray))
    "red" => Some(Tone(Red))
    "orange" => Some(Tone(Orange))
    "yellow" => Some(Tone(Yellow))
    "green" => Some(Tone(Green))
    "blue" => Some(Tone(Blue))
    "purple" => Some(Tone(Purple))
    "pink" => Some(Tone(Pink))
    ['#', .. digits] if digits.length() == 6 => {
      let mut n = 0
      for c in digits {
        guard hex_digit(c) is Some(digit) else { return None }
        n = n * 16 + digit
      }
      Some(rgb(n / 65536, n / 256 % 256, n % 256))
    }
    _ => None
  }
}

///|
fn hex_digit(c : Char) -> Int32? {
  match c {
    '0'..<='9' => Some(c.to_int() - '0')
    'a'..<='f' => Some(c.to_int() - 'a' + 10)
    'A'..<='F' => Some(c.to_int() - 'A' + 10)
    _ => None
  }
}

///|
fn rgb(r : Int32, g : Int32, b : Int32) -> Ink {
  let byte = (n : Int32) => n.clamp(min=0, max=255).to_byte()
  Rgb({ r: byte(r), g: byte(g), b: byte(b), })
}

///|
fn read_root(
  text : String,
  max_units : Int32?,
) -> Map[String, Json] raise FormatError {
  if max_units is Some(most) && text.length() > most {
    raise TooLarge
  }
  let json = @json.parse(text) catch {
    error => raise Invalid("no JSON: \{error.to_string()}")
  }
  let root = read_object(Some(json), "document")
  let version = read_int(root.get("version"), "version", 0, 1000000)
  if version != json_version {
    raise Invalid("version: \{version} is not \{json_version}")
  }
  root
}

///|
fn read_object(
  json : Json?,
  name : String,
) -> Map[String, Json] raise FormatError {
  match json {
    Some(Object(object)) => object
    _ => raise Invalid("\{name}: no object")
  }
}

///|
fn read_array(json : Json?, name : String) -> Array[Json] raise FormatError {
  match json {
    Some(Array(array)) => array
    _ => raise Invalid("\{name}: no array")
  }
}

///|
fn read_string(json : Json?, name : String) -> String raise FormatError {
  match json {
    Some(String(text)) => text
    _ => raise Invalid("\{name}: no string")
  }
}

///|
/// A string that may be missing, which is "".
fn read_option(json : Json?, name : String) -> String raise FormatError {
  if json is None {
    ""
  } else {
    read_string(json, name)
  }
}

///|
fn read_flag(json : Json?, name : String) -> Bool raise FormatError {
  match json {
    None | Some(False) => false
    Some(True) => true
    _ => raise Invalid("\{name}: neither true nor false")
  }
}

///|
fn read_int(
  json : Json?,
  name : String,
  least : Int32,
  most : Int32,
) -> Int32 raise FormatError {
  if json is Some(Number(n, ..)) &&
    n >= least.to_double() &&
    n <= most.to_double() &&
    n.to_int().to_double() == n {
    n.to_int()
  } else {
    raise Invalid("\{name}: no whole number from \{least} to \{most}")
  }
}

///|
fn read_id(json : Json?, name : String) -> UInt64 raise FormatError {
  let text = read_string(json, name)
  let mut id = 0UL
  let fine = text.length() is (1..<=20) &&
    text
    .iter()
    .all(c => {
      let digit = c.to_int() - '0'
      let next = id * 10UL + digit.to_uint64()
      let fits = digit >= 0 &&
        digit < 10 &&
        id <= 1844674407370955161UL &&
        next >= id
      id = next
      fits
    })
  if fine && id != 0UL {
    id
  } else {
    raise Invalid("\{name}: \"\{text[:24]}\" is no id")
  }
}

///|
fn read_gap(json : Json?) -> Gap raise FormatError {
  match json {
    Some(String("end")) => End
    Some(Object(gap)) =>
      if gap.get("before") is Some(id) {
        Before(read_id(Some(id), "before"))
      } else {
        At({
          text: read_id(gap.get("in"), "in"),
          offset: read_int(gap.get("offset"), "offset", 0, 0x7FFFFFFF),
        })
      }
    _ => raise Invalid("from, to: no place")
  }
}

///|
/// `budget` is how many blocks may still come.
fn read_blocks(
  json : Json?,
  budget : Ref[Int32],
) -> Array[Block] raise FormatError {
  let array = read_array(json, "blocks")
  budget.val -= array.length()
  if budget.val < 0 {
    raise TooLarge
  }
  array.map(json => read_block(json))
}

///|
fn read_block(json : Json) -> Block raise FormatError {
  let block = read_object(Some(json), "block")
  let id = read_id(block.get("id"), "id")
  let levels = match block.get("levels") {
    None => []
    levels => read_array(levels, "levels").map(level => read_level(level))
  }
  if levels.length() > max_levels {
    raise Invalid("levels: more than \{max_levels}")
  }
  let body : Body = match read_string(block.get("kind"), "kind") {
    "paragraph" => Paragraph(read_inlines(block.get("text")))
    "heading" =>
      Heading(
        HeadingLevel::of(read_int(block.get("level"), "level", 1, 6)),
        read_inlines(block.get("text")),
      )
    "code" =>
      Code(
        read_option(block.get("language"), "language"),
        read_string(block.get("code"), "code"),
      )
    "divider" => Divider
    "picture" => Picture(read_picture(block.get("picture")))
    "custom" =>
      Custom({
        kind: read_string(block.get("name"), "name"),
        data: read_option(block.get("data"), "data"),
        text: read_option(block.get("text"), "text"),
      })
    kind => raise Invalid("kind: \"\{kind[:40]}\" is none")
  }
  Block::new(body, levels~, id~)
}

///|
fn read_level(json : Json) -> Level raise FormatError {
  // A container may have the id 0, which only for a block says that it has none.
  let read = (id : Json, name : String) => {
    if id is String("0") {
      0UL
    } else {
      read_id(Some(id), name)
    }
  }
  match read_object(Some(json), "level") {
    { "quote": id, .. } => Quote(read(id, "quote"))
    { "bullet": id, .. } => Item(read(id, "bullet"), Bullet)
    { "ordered": id, "start"? : start, .. } =>
      Item(read(id, "ordered"), Ordered(read_int(start, "start", 0, max_start)))
    { "task": id, "done"? : done, .. } =>
      Item(read(id, "task"), Task(read_flag(done, "done")))
    _ => raise Invalid("levels: no quote and no item")
  }
}

///|
fn read_picture(json : Json?) -> Picture raise FormatError {
  let picture = read_object(json, "picture")
  let size = (name : String) => {
    match picture.get(name) {
      None => None
      size => Some(read_int(size, name, 1, max_picture_size))
    }
  }
  Picture::new(
    read_string(picture.get("url"), "url"),
    alt=read_option(picture.get("alt"), "alt"),
    title=read_option(picture.get("title"), "title"),
    width?=size("width"),
    height?=size("height"),
  )
}

///|
fn read_inlines(json : Json?) -> Inlines raise FormatError {
  let out = InlinesBuilder()
  for run in read_array(json, "text") {
    let run = read_object(Some(run), "text")
    let mut style = plain_style
    for one in mark_names {
      style = style.with_mark(one.0, read_flag(run.get(one.1), one.1))
    }
    if run.get("link") is Some(link) {
      let link = read_object(Some(link), "link")
      style = {
        ..style,
        link: Link::new(
          read_string(link.get("url"), "url"),
          title=read_option(link.get("title"), "title"),
        ),
      }
    }
    style = {
      ..style,
      color: read_ink(run.get("color"), "color"),
      highlight: read_ink(run.get("highlight"), "highlight"),
    }
    if run.get("picture") is Some(picture) {
      out.add_atom(Picture(read_picture(Some(picture))), style)
    } else if run.get("mention") is Some(mention) {
      let mention = read_object(Some(mention), "mention")
      out.add_atom(
        Mention({
          kind: read_string(mention.get("kind"), "kind"),
          id: read_string(mention.get("id"), "id"),
          label: read_string(mention.get("label"), "label"),
        }),
        style,
      )
    } else {
      out.add_text(read_string(run.get("text"), "text"), style)
    }
  }
  out.done()
}

///|
fn read_ink(json : Json?, name : String) -> Ink? raise FormatError {
  if json is None {
    return None
  }
  let ink = Ink::named(read_string(json, name))
  if ink is None {
    raise Invalid("\{name}: no color")
  }
  ink
}
