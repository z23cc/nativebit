///|
/// The rows of a text view: a document without its nesting, so that a list can build the few rows
/// on screen. A row is a block that holds no other, with what the quotes and lists around it draw
/// on its left.
priv struct TextRow {
  /// Names the nodes of the row. It stays while what is in it changes.
  key : UInt64
  /// Names its text for the selection. It is another one as soon as it is not certain that this is
  /// still the text it was.
  text : UInt64
  // Keep ordinals out of layout identity when an item is appended.
  positions : Array[@signal.AxPosition]
  levels : Array[TextLevel]
  /// What the task is called that each level marks, "" where it marks none.
  tasks : Array[String]
  /// How many levels are around each of the details that it is in or the summary of.
  folds : Array[Int32]
  /// The room above it, 0 for the first row.
  top : Float
  body : TextBody
}

///|
/// What one quote or list item around a row draws beside it.
#derive(Eq)
priv struct TextLevel {
  width : Float
  bar : TextBar
  marker : TextMarker?
}

///|
#derive(Eq)
priv enum TextBar {
  NoBar
  /// Down the whole row, and across the room above it.
  Through
  /// From the text on: the quote begins with this row.
  Below
}

///|
#derive(Eq)
priv enum TextMarker {
  Sign(String)
  Task(Bool)
  /// The arrow of details in the rich editor, which draws it itself.
  Turn(UInt64)
}

///|
#derive(Eq)
priv enum TextBody {
  /// A paragraph at level 0, else a heading. `soft` text is quoted, or a task that is done.
  Words(level~ : Int32, soft~ : Bool, struck~ : Bool, Array[@markdown.Inline])
  /// The summary of a details block, whether it is open, and the key of its state.
  Disclosure(Array[@markdown.Inline], Bool, String)
  Code(@markdown.CodeBlock)
  Grid(@markdown.Table)
  Picture(TextPicture)
  /// A formula of its own line, which can be shown. `soft` as above.
  Formula(soft~ : Bool, @markdown.Formula)
  /// A code block that shows as something else.
  Fence(TextFence)
  Rule
  /// The room below the last block. It is always there, so the rows before it only grow in number.
  End
}

///|
priv struct TextPicture {
  image : @markdown.Image
  source : @signal.ImageSource
  /// Another part of its link is the one to focus.
  aside : Bool
}

///|
impl Eq for TextPicture with fn equal(self, other) {
  self.image == other.image && self.aside == other.aside
}

///|
priv struct TextFence {
  block : @markdown.CodeBlock
  show : ShowFence
}

///|
impl Eq for TextFence with fn equal(self, other) {
  self.block == other.block
}

///|
/// Whether a row can turn into the other one in place, with the nodes it has.
fn TextRow::is_like(self : TextRow, other : TextRow) -> Bool {
  self.levels == other.levels &&
  (match (self.body, other.body) {
    (Words(level=a, soft=b, struck=c, _), Words(level=x, soft=y, struck=z, _)) =>
      a == x && b == y && c == z
    (Picture(a), Picture(b)) => a == b
    // Another formula gets nodes of its own, so nothing measured for one is ever used for another.
    (Formula(soft=a, b), Formula(soft=x, y)) => a == x && b == y
    (Fence(a), Fence(b)) => a == b
    (Code(_), Code(_))
    | (Grid(_), Grid(_))
    | (Rule, Rule)
    | (End, End)
    | (Disclosure(_, _, _), Disclosure(_, _, _)) => true
    _ => false
  })
}

///|
/// Whether both show the same, wherever they stand.
fn TextRow::has_content_of(self : TextRow, other : TextRow) -> Bool {
  self.levels == other.levels && self.body == other.body
}

///|
fn TextRow::is_same(self : TextRow, other : TextRow) -> Bool {
  self.top == other.top &&
  self.positions == other.positions &&
  self.tasks == other.tasks &&
  self.folds == other.folds &&
  self.has_content_of(other)
}

///|
/// Whether one of two bodies begins with the other: one text that got longer or shorter at its end,
/// or a table that did, a cell at a time. What is written counts, not whether a formula shows.
fn TextBody::goes_on_as(self : TextBody, now : TextBody) -> Bool {
  let begins = (a : String, b : String) => a.has_prefix(b) || b.has_prefix(a)
  match (self, now) {
    (Words(_, ..), Words(_, ..))
    | (Disclosure(_, _, _), Disclosure(_, _, _))
    | (Code(_), Code(_)) => {
      let (a, b) = (self.written(0), now.written(0))
      a != "" && b != "" && begins(a, b)
    }
    (Grid(a), Grid(b)) => {
      let mut shared = false
      for r in 0..<(a.rows.length().min(b.rows.length()) + 1) {
        for c in 0..<a.align.length().min(b.align.length()) {
          let was = self.written(r * a.align.length() + c)
          let is_now = now.written(r * b.align.length() + c)
          guard begins(was, is_now) else { return false }
          shared = shared || (was != "" && is_now != "")
        }
      }
      shared
    }
    _ => false
  }
}

///|
/// How many texts of the row can be selected: one, or one per cell of a table.
fn TextBody::items(self : TextBody) -> Int32 {
  match self {
    Words(_, ..) | Disclosure(_, _, _) | Code(_) | Formula(_, ..) | Fence(_) =>
      1
    Grid(table) => table.align.length() * (table.rows.length() + 1)
    Picture(_) | Rule | End => 0
  }
}

///|
/// How many of its items stand side by side.
fn TextBody::columns(self : TextBody) -> Int32 {
  if self is Grid(table) {
    table.align.length()
  } else {
    1
  }
}

///|
/// The character that stands for a formula, or for whatever else is one unit in a text.
let object_character : String = "\u{FFFC}"

///|
/// The text of the pieces, with `say` for a formula in it.
fn text_with(
  inlines : Array[@markdown.Inline],
  say : (@markdown.Formula) -> String,
) -> String {
  if !inlines.any(inline => inline is Math(_)) {
    return @markdown.plain_text(inlines)
  }
  @markdown.plain_text(
    inlines.map(inline => {
      match inline {
        Math(formula) => Text(@markdown.Span::new(say(formula)))
        _ => inline
      }
    }),
  )
}

///|
/// The text of the pieces as the view has it: a formula in it is one character.
fn shown_text(inlines : Array[@markdown.Inline]) -> String {
  text_with(inlines, _ => object_character)
}

///|
/// What a copy of `[start, end)` of a text gives: the source of each formula in it.
fn copied_text(
  inlines : Array[@markdown.Inline],
  start : Int32,
  end : Int32,
) -> String {
  let out = StringBuilder()
  let mut at = 0
  for inline in inlines {
    let shown = shown_text([inline])
    let from = (start - at).max(0)
    let to = (end - at).min(shown.length())
    if from < to {
      match inline {
        Math(formula) => out.write_string(formula.source)
        _ => out.write_view(shown[from:to])
      }
    }
    at += shown.length()
  }
  out.to_string()
}

///|
/// The pieces of item `i` of a paragraph, a heading or a table.
fn TextBody::item_inlines(
  self : TextBody,
  i : Int32,
) -> Array[@markdown.Inline]? {
  match self {
    Words(inlines, ..) => Some(inlines)
    Disclosure(inlines, _, _) => Some(inlines)
    Grid(table) => {
      let columns = table.align.length()
      Some(table_cell(table, i / columns, i % columns))
    }
    _ => None
  }
}

///|
fn TextBody::item_text(self : TextBody, i : Int32) -> String {
  match self {
    Code(block) => block.code
    Formula(_, ..) | Fence(_) => object_character
    _ => self.item_inlines(i).map_or("", shown_text)
  }
}

///|
/// What a copy takes of all of item `i`.
fn TextBody::written(self : TextBody, i : Int32) -> String {
  match (self, self.item_inlines(i)) {
    (_, Some(inlines)) => text_with(inlines, f => f.source)
    (Formula(formula, ..), _) => formula.source
    (Fence(fence), _) => fence.source()
    _ => self.item_text(i)
  }
}

///|
/// A cell of row `r`, where the header is row 0. A short row has empty cells at its end.
fn table_cell(
  table : @markdown.Table,
  r : Int32,
  column : Int32,
) -> Array[@markdown.Inline] {
  let row = if r == 0 { Some(table.header) } else { table.rows.get(r - 1) }
  row.bind(cells => cells.get(column)).unwrap_or([])
}

///|
let text_size : Float = 15.0

///|
/// The size of the text in a table.
let header_size : Float = 13.0

///|
let cell_size : Float = 14.0

///|
/// More than a view or a formula ever has.
let any_width : Float = 1.0e9

///|
/// The room between two blocks, and between the items of a list without blank lines.
let block_gap : Float = 11.0

///|
let tight_gap : Float = 4.0

///|
/// The width of a quote's level, and of an item with a bullet.
let quote_width : Float = 16.0

///|
let bullet_width : Float = 24.0

///|
/// The width of the items of a numbered list. There is room for two digits at least, so that the
/// text does not move when the tenth item comes.
fn number_width(last : Int32) -> Float {
  11.0 + Float::from_int(last.to_string().length().max(2)) * 9.0
}

///|
/// The bullet of a list in so many others.
fn bullet_sign(lists : Int32) -> String {
  match lists % 3 {
    0 => "•"
    1 => "◦"
    _ => "▪"
  }
}

///|
/// The size of a heading, its lines, and the room above it.
fn heading_metrics(level : Int32) -> (Float, Float, Float) {
  match level {
    1 => (27.0, 1.25, 30.0)
    2 => (20.0, 1.35, 32.0)
    3 => (17.0, 1.35, 24.0)
    _ => (15.0, 1.35, 21.0)
  }
}

///|
fn gap_between(
  before : @markdown.Block?,
  block : @markdown.Block,
  tight : Bool,
) -> Float {
  match (before, block) {
    (None, _) => 0.0
    (Some(Heading(_, _)), _) => 9.0
    (Some(Rule), _) | (_, Rule) => 24.0
    (_, Heading(level, _)) => heading_metrics(level).2
    _ => if tight { tight_gap } else { block_gap }
  }
}

///|
/// Where the rows of a block stand.
priv struct TextPlace {
  /// The levels around it. Those of an item have their marker only for the first row.
  levels : Array[TextLevel]
  tasks : Array[String]
  folds : Array[Int32]
  soft : Bool
  struck : Bool
  /// How many lists it is in.
  lists : Int32
  /// The block's path: its index, then the child indexes down.
  path : Array[Int32]
  /// Whether each details block is open because it was pressed, and
  /// whether it was last shown open, both by its key.
  details : Map[String, Bool]
  shown : Map[String, Bool]
}

///|
fn TextPlace::inner(
  self : TextPlace,
  level : TextLevel,
  task~ : String = "",
) -> TextPlace {
  { ..self, levels: [..self.levels, level], tasks: [..self.tasks, task], }
}

///|
/// How much of the view its levels take.
fn TextPlace::width(self : TextPlace) -> Float {
  self.levels.fold(init=(0.0 : Float), (sum, l) => sum + l.width)
}

///|
/// The place for the rows after the first.
fn TextPlace::later(self : TextPlace) -> TextPlace {
  {
    ..self,
    levels: self.levels.map(level => {
      ..level,
      bar: if level.bar is Below {
        Through
      } else {
        level.bar
      },
      marker: None,
    }),
    tasks: self.tasks.map(_ => ""),
  }
}

///|
fn TextPlace::row(self : TextPlace, top : Float, body : TextBody) -> TextRow {
  {
    key: 0UL,
    text: 0UL,
    positions: [],
    levels: self.levels,
    tasks: self.tasks,
    folds: self.folds,
    top,
    body,
  }
}

///|
/// What an item says, the lists in it left out: their items speak for themselves.
fn TextApart::task_name(
  self : TextApart,
  blocks : Array[@markdown.Block],
  beside : Float,
) -> String {
  let parts = []
  let say = inlines => {
    text_with(self.pieces(inlines, text_size, beside), formula => formula.tex)
  }
  letrec read = (blocks : Array[@markdown.Block]) => {
    for block in blocks {
      match block {
        Paragraph(inlines) | Heading(_, inlines) => parts.push(say(inlines))
        Code(code) => parts.push(code.code)
        Quote(blocks) => read(blocks)
        Table(table) =>
          for cells in [table.header, ..table.rows] {
            for cell in cells {
              parts.push(say(cell))
            }
          }
        List(_) | Rule => ()
        Details(_, summary, blocks) => {
          parts.push(say(summary))
          read(blocks)
        }
      }
    }
  }
  read(blocks)
  parts.filter(part => !part.is_blank()).join(" ")
}

///|
/// The inlines beside a formula, without the blanks that kept them apart from it in the source:
/// those at the `start`, at the `end`, or both.
fn trim_run(
  run : Array[@markdown.Inline],
  start~ : Bool,
  end~ : Bool,
) -> Array[@markdown.Inline] {
  run.mapi((i, inline) => {
    guard inline is Text(span) && !span.code else { return inline }
    let mut text = span.text[:]
    if start && i == 0 {
      text = text.trim_start(chars=" \n\t")
    }
    if end && i == run.length() - 1 {
      text = text.trim_end(chars=" \n\t")
    }
    Text({ ..span, text: text.to_owned(), })
  })
}

///|
/// Which images and formulas of a paragraph have rows of their own.
priv struct TextApart {
  picture : (@markdown.Image) -> @signal.ImageSource?
  rooms : FormulaRooms?
  code : (@markdown.CodeBlock) -> TextBody
}

///|
/// The pieces of a text, with a formula that cannot be shown in it as its source. So every formula in
/// a row is one that shows.
fn TextApart::pieces(
  self : TextApart,
  inlines : Array[@markdown.Inline],
  size : Float,
  beside : Float,
) -> Array[@markdown.Inline] {
  guard inlines.any(inline => inline is Math(_)) else { return inlines }
  inlines.map(inline => {
    match inline {
      Math(formula) =>
        if self.rooms is Some(rooms) && (rooms.within)(formula, size, beside) {
          inline
        } else {
          Text(
            @markdown.Span::new(formula.source, code=true, link?=formula.link),
          )
        }
      _ => inline
    }
  })
}

///|
/// Adds the rows of a block. The nesting of a document from the parser is bounded; one that an app
/// makes should be too.
fn add_rows(
  out : Array[TextRow],
  block : @markdown.Block,
  place : TextPlace,
  top : Float,
  apart : TextApart,
) -> Unit {
  let add = (body : TextBody) => out.push(place.row(top, body))
  let words = (level, size, inlines) => {
    let pieces = apart.pieces(inlines, size, place.width())
    TextBody::Words(level~, soft=place.soft, struck=place.struck, pieces)
  }
  match block {
    Paragraph(inlines) => {
      let words = inlines => words(0, text_size, inlines)
      let alone : Array[TextBody?] = inlines.mapi((i, inline) => {
        match inline {
          Image(image) =>
            (apart.picture)(image).map(source => {
              let aside = image.link is Some(_) &&
                inlines
                .mapi((j, other) => {
                  match other {
                    Text(span) =>
                      span.link == image.link && !span.text.is_blank()
                    Image(other) => j < i && other.link == image.link
                    Math(formula) => formula.link == image.link
                  }
                })
                .contains(true)
              Picture({ image, source, aside, })
            })
          Math({ display: true, link: None, .. } as formula) if apart.rooms
            is Some(rooms) &&
            (rooms.box)(formula, text_size) is Some(_) =>
            Some(Formula(soft=place.soft, formula))
          _ => None
        }
      })
      if alone.all(body => body is None) {
        add(words(inlines))
        return
      }
      // A picture or a formula stands on its own, between the text before it and after it.
      let mut run : Array[@markdown.Inline] = []
      let bodies : Array[TextBody] = []
      let flush = (next : TextBody?) => {
        if !@markdown.plain_text(run).is_blank() {
          let start = bodies.last() is Some(Formula(_, ..))
          let end = next is Some(Formula(_, ..))
          bodies.push(words(trim_run(run, start~, end~)))
        }
        run = []
      }
      for i, inline in inlines {
        if alone[i] is Some(body) {
          flush(Some(body))
          bodies.push(body)
        } else {
          run.push(inline)
        }
      }
      flush(None)
      let rest = place.later()
      for i, body in bodies {
        out.push(
          if i == 0 {
            place.row(top, body)
          } else {
            rest.row(block_gap, body)
          },
        )
      }
    }
    Heading(level, inlines) =>
      add(words(level, heading_metrics(level).0, inlines))
    Code(code) => add((apart.code)(code))
    Table(table) => {
      // A column is as wide as the formulas in it, and a wide table scrolls.
      let cells = (row : Array[Array[@markdown.Inline]], size) => {
        row.map(cell => apart.pieces(cell, size, -any_width))
      }
      add(
        Grid({
          ..table,
          header: cells(table.header, header_size),
          rows: table.rows.map(row => cells(row, cell_size)),
        }),
      )
    }
    Rule => add(Rule)
    Details(starts_open, summary, children) => {
      // The summary is in the key, so another text begins with its own details.
      let path = place.path.map(i => i.to_string()).join(".")
      let key = "\{path}:\{@markdown.plain_text(summary)}"
      let open = match place.details.get(key) {
        Some(want) => want
        None => starts_open
      }
      place.shown[key] = open
      let place = { ..place, folds: [..place.folds, place.levels.length()], }
      out.push(place.row(top, Disclosure(summary, open, key)))
      if open {
        add_blocks(out, children, place.later(), block_gap, false, apart)
      }
    }
    Quote(blocks) => {
      let level : TextLevel = { width: quote_width, bar: Below, marker: None, }
      add_blocks(
        out,
        blocks,
        { ..place.inner(level), soft: true, },
        top,
        false,
        apart,
      )
    }
    List(list) => {
      let last = list.start.unwrap_or(0) + list.items.length()
      let width : Float = match list.start {
        None => bullet_width
        Some(_) => number_width(last)
      }
      let mut top = top
      let mut around = place
      for i, item in list.items {
        let marker = match item.checked {
          Some(done) => Task(done)
          None =>
            match list.start {
              Some(n) => Sign("\{n + i}.")
              None => Sign(bullet_sign(place.lists))
            }
        }
        let first = out.length()
        let done = item.checked is Some(true)
        add_blocks(
          out,
          item.blocks,
          {
            ..around.inner(
              { width, bar: NoBar, marker: Some(marker), },
              task=if marker is Task(_) {
                apart.task_name(item.blocks, place.width() + width)
              } else {
                ""
              },
            ),
            soft: place.soft || done,
            struck: done,
            lists: place.lists + 1,
          },
          top,
          list.tight,
          apart,
        )
        if out.get(first) is Some(row) {
          let pos = @signal.AxPosition::new(i + 1, list.items.length()).unwrap()
          out[first] = { ..row, positions: [pos, ..row.positions], }
        }
        top = if list.tight { tight_gap } else { block_gap }
        if i == 0 {
          around = place.later()
        }
      }
    }
  }
}

///|
fn add_blocks(
  out : Array[TextRow],
  blocks : Array[@markdown.Block],
  place : TextPlace,
  top : Float,
  tight : Bool,
  apart : TextApart,
) -> Unit {
  // An item or a quote with nothing in it still shows its marker.
  let blocks = if blocks.is_empty() {
    [@markdown.Block::Paragraph([])]
  } else {
    blocks
  }
  let rest = place.later()
  let mut before = None
  for i, block in blocks {
    let here = {
      ..(if i == 0 { place } else { rest }),
      path: [..place.path, i],
    }
    if i == 0 {
      add_rows(out, block, here, top, apart)
    } else {
      add_rows(out, block, here, gap_between(before, block, tight), apart)
    }
    before = Some(block)
  }
}

///|
/// The rows of the text now, and what is built of them.
priv struct TextRows {
  /// The app's picture for an image. Without one its alternative text is part of the paragraph.
  ask : (@markdown.Image) -> @signal.ImageSource?
  math : TextMath?
  fence : ((@markdown.CodeBlock) -> ShowFence?)?
  /// What it said for the images of the text, by their address.
  mut asked : Map[String, Array[(@markdown.Image, @signal.ImageSource?)]]
  /// What `math` said of the formulas of the text.
  rooms : FormulaRooms?
  mut stream : @markdown.Stream
  /// Whether the rows are those of `stream`.
  mut streamed : Bool
  rows : Array[TextRow]
  /// The first row of each block at the top level.
  blocks : Array[Int32]
  /// The first item of each row, and how many there are at the end.
  starts : Array[Int32]
  /// Where a row is, by its `key` and by its `text`.
  index : Map[UInt64, Int32]
  mut next_key : UInt64
  /// The rows with nodes now.
  cells : Map[UInt64, @signal.Signal[TextRow]]
  /// Moves whenever an item may have changed, built or not.
  texts : @signal.Signal[Int32]
  /// Whether each details block is open because it was pressed, by its key.
  details_open : Map[String, Bool]
  /// Whether each details block was last shown open, by its key.
  details_shown : Map[String, Bool]
  /// The text node of an item, by the `item_key` with the `key` of its row.
  leaves : Map[UInt64, @engine.StableId]
  log : @signal.Signal[@engine.VarListEditLog]
}

///|
fn TextRows::new(
  sc : @signal.Scope,
  ask : (@markdown.Image) -> @signal.ImageSource?,
  math~ : TextMath? = None,
  fence~ : ((@markdown.CodeBlock) -> ShowFence?)? = None,
) -> TextRows {
  {
    ask,
    math,
    fence,
    asked: Map([]),
    details_open: Map([]),
    details_shown: Map([]),
    rooms: math.map(m => (m.rooms)()),
    stream: @markdown.Stream::new(math?=math.map(m => m.syntax)),
    streamed: false,
    rows: [],
    blocks: [],
    starts: [0],
    index: Map([]),
    next_key: 1UL,
    cells: Map([]),
    texts: sc.signal(0),
    leaves: Map([]),
    log: sc.signal(@engine.VarListEditLog::empty()),
  }
}

///|
/// Takes the width of the view, and says whether the source has to be read again.
fn TextRows::set_width(self : TextRows, width : Float) -> Bool {
  guard self.rooms is Some(rooms) && (rooms.set_width)(width) else {
    return false
  }
  self.streamed = false
  true
}

///|
/// Shows `source`. A row that has not changed keeps its key and its nodes, and so does one whose
/// text has. In a text that grows only the blocks at its end are looked at.
fn TextRows::update(self : TextRows, source : TextSource) -> Unit {
  let mut kept = 0
  let mut grew = false
  let blocks = match source {
    Document(document) => {
      self.streamed = false
      document.blocks
    }
    Markdown(text) | Growing(text) => {
      let goes_on = self.streamed
      if !goes_on {
        self.stream = @markdown.Stream::new(math?=self.math.map(m => m.syntax))
        self.streamed = true
      }
      self.stream.update(text, growing=source is Growing(_))
      kept = self.stream.kept()
      // A new stream has grown from nothing, not from the rows that are here.
      grew = goes_on && self.stream.grew()
      self.stream.blocks(start=(kept - 1).max(0))
    }
  }
  let from = if kept > 0 { self.blocks[kept - 1] } else { 0 }
  // The rows of the last block kept are made again, for the room between it and the next.
  self.blocks.truncate((kept - 1).max(0))
  let now : Array[TextRow] = []
  let place = {
    levels: [],
    tasks: [],
    folds: [],
    soft: false,
    struck: false,
    lists: 0,
    path: [],
    details: self.details_open,
    shown: self.details_shown,
  }
  // The answers for a text that is replaced go with it, but for what is in both.
  let old = self.asked
  if !grew {
    self.asked = Map([])
    if self.rooms is Some(rooms) {
      (rooms.renew)()
    }
  }
  let picture = (image : @markdown.Image) => {
    let of_url = self.asked.get_or_init(image.url, () => [])
    let same = (seen : (@markdown.Image, @signal.ImageSource?)) => {
      seen.0.title == image.title && seen.0.alt == image.alt
    }
    if of_url.iter().find_first(same) is Some((_, source)) {
      return source
    }
    let source = match old.get(image.url) {
      Some(seen) if seen.iter().find_first(same) is Some((_, source)) => source
      _ => (self.ask)(image)
    }
    of_url.push((image, source))
    source
  }
  // A code block that was here is not asked for again.
  let old = self.rows
  let answers : Map[UInt64, Int32] = Map([])
  let key = (b : @markdown.CodeBlock) => {
    (b.language, b.code).hash().reinterpret_as_uint().to_uint64()
  }
  if self.fence is Some(_) {
    for i in from..<old.length() {
      if old[i].body is (Code(b) | Fence({ block: b, .. })) && !b.open {
        answers[key(b)] = i
      }
    }
  }
  let code = (block : @markdown.CodeBlock) => {
    guard self.fence is Some(fence) && !block.open else {
      return TextBody::Code(block)
    }
    if answers.get(key(block)) is Some(i) &&
      old[i].body is (Code(b) | Fence({ block: b, .. }) as body) &&
      b == block {
      return body
    }
    fence(block).map_or(TextBody::Code(block), show => Fence({ block, show, }))
  }
  let apart : TextApart = { picture, rooms: self.rooms, code, }
  let mut before = None
  for i, block in blocks {
    self.blocks.push(from + now.length())
    let top = if i == 0 && kept > 0 {
      self.rows[from].top
    } else {
      gap_between(before, block, false)
    }
    add_rows(
      now,
      block,
      { ..place, path: [(kept - 1).max(0) + i], },
      top,
      apart,
    )
    before = Some(block)
  }
  now.push(place.row(0.0, End))
  self.replace(from, now, grew)
}

///|
fn TextRows::new_id(self : TextRows) -> UInt64 {
  self.next_key += 1UL
  self.next_key - 1UL
}

///|
/// Puts `now` in place of the rows from `from` on.
///
/// A row whose content stands in both keeps its nodes and its place in the selection. Between those
/// at the start and those at the end a row takes over the nodes of the one that stood there, when
/// they are alike. Its text counts as the same one only in a text that grew, or when it is the only
/// one that the old text can have become. Otherwise a selection in it ends: it never moves to a
/// text that the user did not pick.
fn TextRows::replace(
  self : TextRows,
  from : Int32,
  now : Array[TextRow],
  grew : Bool,
) -> Unit {
  let rows = self.rows
  let old = rows.length() - from
  let most = old.min(now.length())
  let changed : Array[TextRow] = []
  let keep = (was : TextRow, i : Int32) => {
    if was.is_same(now[i]) {
      now[i] = was
    } else {
      now[i] = { ..now[i], key: was.key, text: was.text, }
      changed.push(now[i])
    }
  }
  let mut a = 0
  while a < most && rows[from + a].has_content_of(now[a]) {
    keep(rows[from + a], a)
    a += 1
  }
  let mut tail = 0
  // An appended duplicate cannot be the former last paragraph. Its prefix grew in place.
  while !grew &&
        tail < most - a &&
        rows[rows.length() - 1 - tail].has_content_of(
          now[now.length() - 1 - tail],
        ) {
    keep(rows[rows.length() - 1 - tail], now.length() - 1 - tail)
    tail += 1
  }
  let gone = old - tail - a
  let come = now.length() - tail - a
  let renew = (i : Int32) => {
    if now[i].text != now[i].key {
      self.index.remove(now[i].text)
    }
    now[i] = { ..now[i], text: self.new_id(), }
  }
  let mut renewed = false
  if !grew && (gone == 0 || come == 0) {
    // Rows of one content in a line do not say which of them came or went.
    let same = (i : Int32) => {
      if come > 0 {
        now[i].has_content_of(now[i + come])
      } else {
        now[i].has_content_of(rows[from + i + gone])
      }
    }
    let mut i = a - 1
    while i >= 0 && gone + come > 0 && same(i) {
      renew(i)
      renewed = true
      i -= 1
    }
  }
  let goes_on = (i : Int32) => {
    let was = rows[from + i].body
    let is_now = now[i].body
    if gone == come &&
      was.items() == is_now.items() &&
      (0).until(was.items()).all(k => was.written(k) == is_now.written(k)) {
      return true
    }
    guard gone == 1 && was.goes_on_as(is_now) else { return false }
    now[i + 1:i + come].iter().all(row => !was.goes_on_as(row.body))
  }
  let start = a
  while a < most - tail && rows[from + a].is_like(now[a]) {
    let was = rows[from + a]
    let same = grew || goes_on(a)
    now[a] = { ..now[a], key: was.key, text: was.text, }
    if !same {
      renew(a)
    }
    changed.push(now[a])
    a += 1
  }
  let gone = gone - (a - start)
  let come = come - (a - start)
  for i in 0..<gone {
    self.index.remove(rows[from + a + i].key)
    self.index.remove(rows[from + a + i].text)
  }
  for i in 0..<come {
    let id = self.new_id()
    now[a + i] = { ..now[a + i], key: id, text: id, }
  }
  rows.truncate(from)
  self.starts.truncate(from + 1)
  for row in now {
    self.index[row.key] = rows.length()
    self.index[row.text] = rows.length()
    rows.push(row)
    self.starts.push(self.starts[self.starts.length() - 1] + row.body.items())
  }
  for row in changed {
    if self.cells.get(row.key) is Some(cell) {
      cell.set(row)
    }
  }
  if gone > 0 || come > 0 {
    self.log.set(self.log.peek().push(Splice(from + a, gone, come)))
  }
  if gone > 0 || come > 0 || renewed || !changed.is_empty() {
    self.texts.update(n => n + 1)
  }
}

///|
/// Items of one row have its id in their upper half, and in the lower where they are in a table: a
/// cell stays the same item when the table gets another column, as it does while its header is
/// being written. There is room for a million lines and 4096 columns.
fn item_key(row : UInt64, line : Int32, column : Int32) -> UInt64 {
  (row << 32) |
  (line.reinterpret_as_uint().to_uint64() << 12) |
  column.reinterpret_as_uint().to_uint64()
}

///|
/// The row of item `i`, and which of its items that is.
fn TextRows::locate(self : TextRows, i : Int32) -> (Int32, Int32) {
  let mut low = 0
  let mut high = self.rows.length() - 1
  while low < high {
    let mid = (low + high + 1) / 2
    if self.starts[mid] <= i {
      low = mid
    } else {
      high = mid - 1
    }
  }
  // Rows without items start where the next one does. The search ends at the last of them.
  (low, i - self.starts[low])
}

///|
/// Where an item is, by an `item_key` with the `text` of its row, or with its `key` for `node`.
fn TextRows::item_index(
  self : TextRows,
  key : UInt64,
  node~ : Bool = false,
) -> Int32? {
  let id = key >> 32
  guard self.index.get(id) is Some(row) && (node || self.rows[row].text == id) else {
    return None
  }
  let line = ((key >> 12) & 0xFFFFFUL).to_int()
  let column = (key & 0xFFFUL).to_int()
  let columns = self.rows[row].body.columns()
  let i = self.starts[row] + line * columns + column
  if column < columns && i < self.starts[row + 1] {
    Some(i)
  } else {
    None
  }
}

///|
/// The texts for the selection, a tracked read. `reveal` scrolls to a row.
fn TextRows::items(
  self : TextRows,
  reveal : (Int32) -> Unit,
) -> @signal.TextItems {
  self.texts.get() |> ignore
  {
    count: () => self.starts[self.rows.length()],
    key: i => {
      let (row, k) = self.locate(i)
      let columns = self.rows[row].body.columns()
      item_key(self.rows[row].text, k / columns, k % columns)
    },
    index: key => self.item_index(key),
    text: i => {
      let (row, k) = self.locate(i)
      self.rows[row].body.item_text(k)
    },
    copied: Some((i, start, end) => {
      let (row, k) = self.locate(i)
      match self.rows[row].body {
        Formula(_, ..) | Fence(_) as body =>
          if start < end {
            body.written(k)
          } else {
            ""
          }
        body =>
          match body.item_inlines(k) {
            Some(inlines) => copied_text(inlines, start, end)
            None => body.item_text(k)[start:end].to_owned()
          }
      }
    }),
    shown: () => {
      let shown = []
      for key, id in self.leaves {
        if self.item_index(key, node=true) is Some(i) {
          shown.push((i, id))
        }
      }
      shown.sort_by_key(item => item.0)
      shown
    },
    joint: i => {
      let (row, k) = self.locate(i)
      match self.rows[row].body {
        Grid(table) if k % table.align.length() != 0 => "\t"
        _ => "\n"
      }
    },
    reveal: i => reveal(self.locate(i).0),
  }
}

///|
/// Flips one details block. The view reads the source again in its own
/// effect, never inside the press.
fn TextRows::toggle_details(self : TextRows, key : String) -> Unit {
  let was = match self.details_open.get(key) {
    Some(open) => open
    None =>
      match self.details_shown.get(key) {
        Some(open) => open
        None => false
      }
  }
  self.details_open[key] = !was
  // The rows from that block on are read again, settled or not.
  self.streamed = false
}
