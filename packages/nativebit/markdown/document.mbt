///|
/// A document that is read, not edited: what `parse` makes of Markdown, or what an app builds
/// itself. It says what the text means and nothing about how it looks.
#derive(Eq, Debug)
pub(all) struct Document {
  blocks : Array[Block]
}

///|
#derive(Eq, Debug)
pub(all) enum Block {
  Paragraph(Array[Inline])
  /// The level is 1 to 6.
  Heading(Int32, Array[Inline])
  Quote(Array[Block])
  List(List)
  Code(CodeBlock)
  Table(Table)
  Rule
  /// A `<details>` element: whether it starts open, its summary, and
  /// the blocks it folds away.
  Details(Bool, Array[Inline], Array[Block])
}

///|
#derive(Eq, Debug)
pub(all) struct List {
  /// The number of the first item. A list with bullets has none.
  start : Int32?
  /// The items stand close together: no blank line separates anything in the list.
  tight : Bool
  items : Array[ListItem]
}

///|
#derive(Eq, Debug)
pub(all) struct ListItem {
  /// Whether a task is done. An item that is no task has none.
  checked : Bool?
  blocks : Array[Block]
}

///|
#derive(Eq, Debug)
pub(all) struct CodeBlock {
  /// The first word after the fence, as written, or "".
  language : String
  /// The lines without the last line break.
  code : String
  /// More of it may come: the text grows, and nothing has closed the block.
  open : Bool
}

///|
#derive(Eq, Debug)
pub(all) enum Align {
  /// The column says nothing.
  Natural
  Left
  Center
  Right
}

///|
#derive(Eq, Debug)
pub(all) struct Table {
  /// One per column.
  align : Array[Align]
  header : Array[Array[Inline]]
  /// A row has at most as many cells as the header, and may have fewer.
  rows : Array[Array[Array[Inline]]]
}

///|
/// A piece of a paragraph. Styles are flags of a piece, so nothing nests here.
#derive(Eq, Debug)
pub(all) enum Inline {
  Text(Span)
  Image(Image)
  Math(Formula)
}

///|
/// A formula in TeX. The parser makes one only when it is given a `MathSyntax`.
#derive(Eq, Debug)
pub(all) struct Formula {
  tex : String
  /// It is for a line of its own, wherever it stands in the text.
  display : Bool
  /// The formula as it is written, with its marks. It is what stands for it as text.
  source : String
  link : Link?
}

///|
/// A formula between dollar signs.
pub fn Formula::new(
  tex : String,
  display~ : Bool = false,
  link? : Link,
) -> Formula {
  let mark = if display { "$$" } else { "$" }
  { tex, display, source: mark + tex + mark, link, }
}

///|
/// What one of the short list of inline tags (`kbd`, `sub`, `sup`,
/// `mark`, `u`) asks of a piece of text. Any other tag stays text.
#derive(Eq, Debug)
pub(all) enum InlineTag {
  Plain
  Keyboard
  Subscript
  Superscript
  Marked
  Underlined
  /// A footnote reference. The parser alone makes these, so a text
  /// cannot write one; it is numbered when the document is read whole.
  Footnote
}

///|
/// Text in one style. A line break in it is one the author asked for.
#derive(Eq, Debug)
pub(all) struct Span {
  text : String
  strong : Bool
  emphasis : Bool
  strikethrough : Bool
  code : Bool
  link : Link?
  tag : InlineTag
}

///|
/// A target as written. It comes from the text, so check it before you open it.
#derive(Eq, Debug)
pub(all) struct Link {
  url : String
  title : String
  /// Which link of its paragraph, heading or cell this is. The pieces of one link stand together
  /// and have one number, so that two links side by side stay two. The parser counts from 1.
  number : Int32
}

///|
pub fn Link::new(
  url : String,
  title~ : String = "",
  number~ : Int32 = 1,
) -> Link {
  { url, title, number, }
}

///|
#derive(Eq, Debug)
pub(all) struct Image {
  url : String
  title : String
  /// The text that stands for the image.
  alt : String
  link : Link?
}

///|
/// Plain text without a style.
pub fn Span::new(
  text : String,
  strong~ : Bool = false,
  emphasis~ : Bool = false,
  strikethrough~ : Bool = false,
  code~ : Bool = false,
  link? : Link,
  tag~ : InlineTag = Plain,
) -> Span {
  { text, strong, emphasis, strikethrough, code, link, tag, }
}

///|
/// The text of the pieces, with an image as its alternative text and a formula as its source.
pub fn plain_text(inlines : Array[Inline]) -> String {
  match inlines {
    [] => ""
    [Text(span)] => span.text
    _ => {
      let out = StringBuilder()
      for inline in inlines {
        match inline {
          Text(span) => out.write_string(span.text)
          Image(image) => out.write_string(image.alt)
          Math(formula) => out.write_string(formula.source)
        }
      }
      out.to_string()
    }
  }
}
