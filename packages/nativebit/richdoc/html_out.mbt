///|
/// The slice as HTML for the clipboard. Other apps see plain elements and colors. What they do not
/// know, as the name of a tone, is in `data-` attributes, so that `read_html` gives the same
/// document. Text of one block has no element around it.
pub fn write_html(slice : Slice) -> String {
  let out = StringBuilder()
  if slice.blocks.is_empty() &&
    !(slice.head.runs is [{ atom: Some(Picture(_)), .. }]) &&
    !slice.head.text.has_suffix("\n") {
    write_html_inlines(out, slice.head)
    return out.to_string()
  }
  let blocks = slice.to_blocks()
  let outline = blocks.outline(0, blocks.list.length())
  // For each open level its element, for an item that of the list.
  let open : Array[String] = []
  let close = () => {
    if open.pop() is Some(name) {
      out.write_string(
        if name is ("ol" | "ul") {
          "</li></\{name}>"
        } else {
          "</\{name}>"
        },
      )
    }
  }
  for i, block in blocks.list {
    let levels = outline[i]
    let ends = slice.closed && i > 0 && i == blocks.list.length() - 1
    let item = if ends { "<li data-nativebit=\"whole\">" } else { "<li>" }
    let kept = if i > 0 { shared(blocks.list[i - 1], block) } else { 0 }
    while open.length() > kept + 1 {
      close()
    }
    for d in kept..<levels.length() {
      let level = levels[d].level
      let was = if d == kept && i > 0 {
        outline[i - 1].get(d).map(one => one.level)
      } else {
        None
      }
      let goes_on = match (was, level) {
        (Some(Item(_, Ordered(m))), Item(_, Ordered(n))) => m == n
        (Some(Item(_, Bullet | Task(_))), Item(_, Bullet | Task(_))) => true
        _ => false
      }
      if goes_on {
        out.write_string("</li>\{item}")
      } else {
        if open.length() > d {
          close()
        }
        match level {
          Quote(_) => {
            open.push("blockquote")
            out.write_string("<blockquote>")
          }
          Fold(_) => {
            open.push("details")
            out.write_string("<details>")
          }
          Item(_, Ordered(n)) => {
            open.push("ol")
            out.write_string(
              if n == 1 {
                "<ol>\{item}"
              } else {
                "<ol start=\"\{n}\">\{item}"
              },
            )
          }
          Item(_, _) => {
            open.push("ul")
            out.write_string("<ul>\{item}")
          }
        }
      }
      if level is Item(_, Task(done)) {
        out.write_string(
          if done {
            "<input type=\"checkbox\" checked disabled>"
          } else {
            "<input type=\"checkbox\" disabled>"
          },
        )
      }
    }
    while open.length() > levels.length() {
      close()
    }
    let last = if kept < levels.length() {
      Some(levels[levels.length() - 1].level)
    } else {
      None
    }
    // Any other block is the first of the details, too, but no `summary` can have it.
    let is_summary = last is Some(Fold(_)) &&
      block.body is (Paragraph(_) | Heading(_, _))
    let first = is_summary || last is Some(Item(_, _))
    let starts = i == 0 &&
      slice.head.is_empty() &&
      !slice.blocks.is_empty() &&
      levels.is_empty() &&
      block.body is Paragraph(_)
    let mark = if starts || (ends && !first) {
      " data-nativebit=\"whole\""
    } else if block.body is Code(_, _) &&
      !slice.closed &&
      i == blocks.list.length() - 1 {
      " data-nativebit=\"open\""
    } else {
      ""
    }
    if is_summary {
      out.write_string(
        if ends {
          "<summary data-nativebit=\"whole\">"
        } else {
          "<summary>"
        },
      )
    }
    write_html_block(out, block, bare=first, mark)
    if is_summary {
      out.write_string("</summary>")
    }
  }
  while !open.is_empty() {
    close()
  }
  out.to_string()
}

///|
/// `bare` is for the first block of an item and for a summary, whose text needs no paragraph. `mark`
/// says of a block at the start or the end whether it joins the text it is pasted in, see
/// `Imported::to_slice`.
fn write_html_block(
  out : StringBuilder,
  block : Block,
  bare~ : Bool,
  mark : String,
) -> Unit {
  let element = (name : String, more : String, text : Inlines) => {
    out.write_string("<\{name}\{more}>")
    write_html_inlines(out, text)
    // A break at the end shows only with another one, and nothing at all without any.
    if text.is_empty() || text.text.has_suffix("\n") {
      out.write_string("<br>")
    }
    out.write_string("</\{name}>")
  }
  match block.body {
    Paragraph(text) =>
      if text.runs is [{ atom: Some(Picture(_)), .. }] {
        // Else it would be a picture block.
        element("p", " data-inline=\"\"\{mark}", text)
      } else if bare && !text.is_empty() && !text.text.has_suffix("\n") {
        write_html_inlines(out, text)
      } else {
        element("p", mark, text)
      }
    Heading(level, text) => element("h\{level.to_int()}", mark, text)
    Code(language, code) => {
      out.write_string("<pre\{mark}")
      if !language.is_empty() {
        out.write_string(" data-language=\"\{html_text(language)}\"")
      }
      out.write_string("><code")
      if !language.is_empty() && !language.contains_char(' ') {
        out.write_string(" class=\"language-\{html_text(language)}\"")
      }
      out.write_char('>')
      out.write_string(html_text(code))
      if code.has_suffix("\n") {
        out.write_char('\n')
      }
      out.write_string("</code></pre>")
    }
    Divider => out.write_string("<hr>")
    Picture(picture) => {
      out.write_string("<figure>")
      write_html_picture(out, picture)
      out.write_string("</figure>")
    }
    Custom(custom) =>
      element(
        "div",
        " data-custom=\"\{html_text(custom.kind)}\" data-custom-data=\"\{html_text(custom.data)}\" data-custom-text=\"\{html_text(custom.text)}\"",
        Inlines::new(custom.text),
      )
    Table(table) => write_html_table(out, table, mark)
  }
}

///|
fn write_html_table(out : StringBuilder, table : Table, mark : String) -> Unit {
  let { columns, rows, header, } = table
  out.write_string("<table\{mark}>")
  if columns.iter().any(column => column.width is Some(_)) {
    out.write_string("<colgroup>")
    for column in columns {
      out.write_string(
        match column.width {
          Some(width) => "<col style=\"width: \{width}px\">"
          None => "<col>"
        },
      )
    }
    out.write_string("</colgroup>")
  }
  for i, row in rows {
    let name = if header && i == 0 { "th" } else { "td" }
    out.write_string(
      if name == "th" {
        "<thead><tr>"
      } else if i == 0 || (header && i == 1) {
        "<tbody><tr>"
      } else {
        "<tr>"
      },
    )
    for k, text in row.texts {
      let align = match columns[k].align {
        Some(align) => " style=\"text-align: \{align.name()}\""
        None => ""
      }
      out.write_string("<\{name}\{align}>")
      write_html_inlines(out, text)
      if text.text.has_suffix("\n") {
        out.write_string("<br>")
      }
      out.write_string("</\{name}>")
    }
    out.write_string("</tr>")
    if name == "th" {
      out.write_string("</thead>")
    }
  }
  if rows.length() > 1 || !header {
    out.write_string("</tbody>")
  }
  out.write_string("</table>")
}

///|
fn write_html_picture(out : StringBuilder, picture : Picture) -> Unit {
  out.write_string("<img src=\"\{html_text(picture.url)}\"")
  if !(Link::new(picture.url) is Some(link) && link.is_absolute()) {
    out.write_string(" data-relative=\"\"")
  }
  let put = (name : String, value : String) => {
    if !value.is_empty() {
      out.write_string(" \{name}=\"\{html_text(value)}\"")
    }
  }
  put("alt", picture.alt)
  put("title", picture.title)
  put("width", picture.width.map_or("", n => n.to_string()))
  put("height", picture.height.map_or("", n => n.to_string()))
  out.write_char('>')
}

///|
fn write_html_inlines(out : StringBuilder, text : Inlines) -> Unit {
  let kept = !text.is_collapsible()
  if kept {
    out.write_string("<span style=\"white-space: pre-wrap\">")
  }
  let mut open : Link? = None
  for run in text.runs {
    let ends = []
    let wrap = (start : String, name : String) => {
      out.write_string("<\{start}>")
      ends.push("</\{name}>")
    }
    let style = run.style
    // One link for all runs that have it, for it can be long.
    if style.link != open {
      if open is Some(_) {
        out.write_string("</a>")
      }
      open = style.link
      if open is Some(link) {
        let title = if link.title.is_empty() {
          ""
        } else {
          " title=\"\{html_text(link.title)}\""
        }
        // `read_html` drops the relative links of a page, for they lead nowhere outside of it.
        let own = if link.is_absolute() { "" } else { " data-relative=\"\"" }
        out.write_string("<a href=\"\{html_text(link.url)}\"\{title}\{own}>")
      }
    }
    if style.color is Some(ink) {
      wrap(
        "span style=\"color: \{ink.css(false)}\" data-ink=\"\{ink.name()}\"",
        "span",
      )
    }
    if style.highlight is Some(ink) {
      wrap(
        "mark style=\"background-color: \{ink.css(true)}\" data-ink=\"\{ink.name()}\"",
        "mark",
      )
    }
    for one in html_marks {
      if style.has(one.0) {
        wrap(one.1, one.1)
      }
    }
    match run.atom {
      Some(Picture(picture)) => write_html_picture(out, picture)
      Some(Mention({ kind, id, label, })) => {
        let label = html_text(label)
        out.write_string(
          "<span data-mention=\"\{html_text(kind)}\" data-id=\"\{html_text(id)}\" data-label=\"\{label}\">\{label}</span>",
        )
      }
      None =>
        out.write_string(
          html_text(text.text[run.start:run.end].to_owned()).replace_all(
            old="\n",
            new="<br>",
          ),
        )
    }
    while ends.pop() is Some(end) {
      out.write_string(end)
    }
  }
  if open is Some(_) {
    out.write_string("</a>")
  }
  if kept {
    out.write_string("</span>")
  }
}

///|
let html_marks : ReadOnlyArray[(Mark, String)] = [
  (Bold, "strong"),
  (Italic, "em"),
  (Underline, "u"),
  (Strike, "s"),
  (Code, "code"),
]

///|
/// Whether HTML would keep all spaces of the text: single ones between other characters.
fn Inlines::is_collapsible(self : Inlines) -> Bool {
  let mut before = '\n'
  for c in self.text {
    if c == '\t' ||
      (c == ' ' && before is (' ' | '\n')) ||
      (c == '\n' && before == ' ') {
      return false
    }
    before = c
  }
  before != ' '
}

///|
/// The text for HTML, also between double quotes.
fn html_text(text : String) -> String {
  if !text.iter().any(c => c is ('&' | '<' | '>' | '"')) {
    return text
  }
  let out = StringBuilder()
  for c in text {
    match c {
      '&' => out.write_string("&amp;")
      '<' => out.write_string("&lt;")
      '>' => out.write_string("&gt;")
      '"' => out.write_string("&quot;")
      _ => out.write_char(c)
    }
  }
  out.to_string()
}

///|
/// A color for apps that do not know the tone. The view takes its own from the theme.
fn Ink::css(self : Ink, highlight : Bool) -> String {
  match self {
    Rgb(_) => self.name()
    Tone(tone) => {
      let (text, back) = match tone {
        Gray => ("#6b7280", "#e5e7eb")
        Red => ("#dc2626", "#fecaca")
        Orange => ("#ea580c", "#fed7aa")
        Yellow => ("#ca8a04", "#fef08a")
        Green => ("#16a34a", "#bbf7d0")
        Blue => ("#2563eb", "#bfdbfe")
        Purple => ("#9333ea", "#e9d5ff")
        Pink => ("#db2777", "#fbcfe8")
      }
      if highlight {
        back
      } else {
        text
      }
    }
  }
}
