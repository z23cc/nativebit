///|
/// All that the first table has but ids: `^` for a header, the columns and the drawing.
fn table_drawn(document : Document) -> String raise {
  for block in document.blocks {
    if block.body is Table(table) {
      let columns = table.columns
        .iter()
        .map(column => {
          let width = column.width.map_or("", n => "\{n}")
          column.align.map_or("", align => align.name()[:1].to_owned()) + width
        })
        .join(",")
      let text = Editor::new(document)
        .draw_table(table)
        .replace_all(old="|", new="")
      return (if table.header { "^" } else { "" }) + columns + text
    }
  }
  fail("no table")
}

///|
test "a table out" {
  let table = table_of("a:b\nc/:<|")
  let columns = [
    { ..table.columns[0], align: Some(Right), },
    { ..table.columns[1], width: Some(120), },
  ]
  let document = (header : Bool, columns : Array[Column]) => {
    let rows = table.rows
      .iter()
      .map(row => row.texts.iter().collect())
      .collect()
    Document::new([Block::new(Table(Table::new(rows, columns~, header~)))])
  }
  let html = "<table><colgroup><col><col style=\"width: 120px\"></colgroup><thead><tr><th style=\"text-align: right\">a</th><th>b<br>c</th></tr></thead><tbody><tr><td style=\"text-align: right\"></td><td>&lt;|</td></tr></tbody></table>"
  assert_eq(html_of(document(true, columns)), html)
  // Markdown has no line break in a cell.
  assert_eq(markdown_of(document(true, columns)), html + "\n")
  assert_eq(
    html_of(document(false, [])),
    "<table><tbody><tr><td>a</td><td>b<br>c</td></tr><tr><td></td><td>&lt;|</td></tr></tbody></table>",
  )
}

///|
test "tables of other apps" {
  for
    case in [
      // A spreadsheet has its widths in points, and in pixels beside them.
      (
        "<table width=128 style='width:96pt'><col width=64 span=2 style='width:48pt'><col width='20%'><tr height=20><td align=right width=64>1</td><td>2</td><td>3</td></tr></table>",
        "r64,64,(1:2:3)",
      ),
      (
        "<table><colgroup><col style='width:33.5px'><col style='width:20%' width=7></colgroup><tr><th>a<th>b<tr><th>c<td>d</table>",
        "^33,7(a:b/c:d)",
      ),
      // One name alone makes no header, unless the page says so.
      ("<table><tr><th>a<td>b<tr><td>c</table>", ",(a:b/c:)"),
      ("<table><thead><tr><td>a<tbody><tr><td>b</table>", "^(a/b)"),
      // What goes over several cells is the first of them.
      (
        "<table><tr><td colspan=2>a<td rowspan=2>b<tr><td>c<td>d<tr><td>e</table>",
        ",,(a::b/c:d:/e::)",
      ),
      (
        "<table><tr><td rowspan=2 colspan=2>a<td>b<tr><td>c<tr><td>d<td>e<td>f</table>",
        ",,(a::b/::c/d:e:f)",
      ),
      (
        "<table><tr><td rowspan=0>a<td>b<tr><td>c<tr><td>d</table>", ",(a:b/:c/:d)",
      ),
      ("<table><tr><td rowspan=2>a<tr></tr><tr></tr></table>", "(a/)"),
      // But no further than its group of rows.
      (
        "<table><thead><tr><th rowspan=0>A<th>B</tr></thead><tbody><tr><td>C<td>D</tr></tbody></table>",
        "^,(A:B/C:D)",
      ),
      (
        "<table><tbody><tr><td rowspan=5>a<td>b<tr><td>c</tbody><tr><td>d</table>",
        ",(a:b/:c/d:)",
      ),
      (
        "<table><tr><td rowspan=3>a<td>b</tr><tfoot><tr><td>c<td>d</table>", ",(a:b/c:d)",
      ),
      ("<table><tr></tr><tr><td>a</tr><tr></tr></table>", "(a)"),
      ("<table><td>a<td>b</table>", ",(a:b)"),
      // Lines in a cell.
      ("<table><tr><td>a<br></td><td><br></td><td><br><br>", ",,(a::\n)"),
      (
        "<table><tr><td><p>a</p><p><br></p> <ul><li>b<li>c</ul><h1>d</h1><pre>e\n  f\n</pre>",
        "(a\n\nb\nc\nd\ne\n  f)",
      ),
      ("<table><tr><td><p>a<p>b<p>c</p>d", "(a\nb\nc\nd)"),
      ("<table><tr><td>a <b> b</b> <i> </i> <td>\n c </table>", ",(a b:c)"),
      (
        "<div style='white-space:pre-wrap'><table>\n <tr>\n  <td> a</td>\n  <td>b\n</td>\n </tr>\n</table>\n</div>",
        ",( a:b)",
      ),
      // A line and what is no text have no place in a cell.
      ("<table><tr><td>a<hr>b<input type=checkbox>c</table>", "(abc)"),
    ] {
    assert_eq((case.0, table_drawn(read_html(case.0).document)), case)
  }
  assert_eq(
    html_drawn("<ul><li>x<table><caption>y</caption><tr><td>a</table>z</ul>"),
    "- |x\n  y\n  (a)\n  z",
  )
}

///|
test "a table of any size in HTML stays within the limits" {
  let many = 30000
  let cases = [
    ("<table><tr><td colspan=999999999 rowspan=999999999>a", (1, 64), false),
    ("<table><col span=999999999><tr><td>a", (1, 1), false),
    ("<table><tr>" + "<td>".repeat(many), (1, 64), true),
    ("<table>" + "<tr><td>a".repeat(many), (20000, 1), true),
    ("<table>" + "<tr>".repeat(many) + "<td>a", (1, 1), false),
    (
      "<table><tr><td rowspan=0 colspan=64>a" + "<tr>".repeat(many),
      (312, 64),
      true,
    ),
    (
      "<table><tr><td rowspan=0 colspan=63>a" + "<tr><td>b".repeat(many),
      (312, 64),
      true,
    ),
  ]
  for case in cases {
    let read = read_html(case.0)
    guard read.document.blocks is [{ body: Table(table), .. }] else {
      fail("no table")
    }
    assert_eq(
      ((table.rows.length(), table.columns.length()), read.cut),
      (case.1, case.2),
    )
  }
  // All of them together, too.
  let wide = "<table><tr><td colspan=64>a</table>".repeat(1000)
  let cells = (read : Imported) => {
    read.document.blocks.fold(init=0, (n, block) => {
      match block.body {
        Table(table) => n + table.rows.length() * table.columns.length()
        _ => n
      }
    })
  }
  let read = read_html(wide)
  assert_true(read.cut)
  assert_eq(cells(read), 312 * 64)
  let read = read_markdown(wide.replace_all(old="</table>", new="</table>\n\n"))
  assert_true(read.cut)
  assert_eq(cells(read), 312 * 64)
}

///|
test "tables in Markdown" {
  let html = "<table><tr><td>1<td>*2*</table>"
  let table = "(1:*2*)"
  for
    case in [
      ("a\n\n\{html}\n\nb", "a\n\{table}\nb"),
      // Of several lines, as people write them.
      (
        "<table>\n  <tr>\n    <td>1</td>\n    <td>*2*</td>\n  </tr>\n</table>\n",
        table,
      ),
      (
        "- x\n\n  <table>\n  <tr><td>1<td>*2*\n  </table>\n- y",
        "- x\n  \{table}\n- y",
      ),
      (
        "> x\n>\n> <table>\r\n>   <tr><td>1<td>*2*\r\n> </table>\r\n\ny",
        "> x\n> \{table}\ny",
      ),
      ("<table><tr><td><pre>a\n  b</pre>\n</table>", "(a\n  b)"),
      // Code has it as it was, however far in the code is.
      (
        "    <table>\n      <tr>\n    </table>\n", "`` <table>↵  <tr>↵</table>",
      ),
      (
        "- ```\n  a\n\n  <table>\n    <tr>\n  </table>\n  ```", "- `` a↵↵<table>↵  <tr>↵</table>",
      ),
      ("```\n\n  <table>\n  </table>\n```", "`` ↵  <table>↵  </table>"),
      (
        "```\n\n<table>\n```\n\nx </table>\n\n# h", "`` ↵<table>\nx </table>\n# h",
      ),
      (
        "```\n\n<table>\n```\nx </table>\n\n# h", "`` ↵<table>\nx </table>\n# h",
      ),
      (
        "- \{html}\n- \{html}\n\n> 1. \{html}",
        "- \{table}\n- \{table}\n> 1. \{table}",
      ),
      (
        "- <table>\n  <tr><td>1</td></tr>\n  </table>\n- <table>\n  <tr><td>2</td></tr>\n  </table>",
        "- (1)\n- (2)",
      ),
      ("\{html}\n<table>\n<tr><td>3\n</table>", "\{table}\n(3)"),
      ("<table><tr><td>\n<table><tr><td>1</table>\n<td>2\n</table>", "(1:2)"),
      ("<TABLE><TR><TD>1</TD><TD>*2*</TD></TR></TABLE>", table),
      ("- [x]\n\n  \{html}", "[x] \{table}"),
      ("- <table></table>\n- a", "- \n- a"),
      // In code, or where it is no block of its own, it is text.
      ("```\n\n\{html}\n\n```", "`` ↵\{html}↵"),
      ("    \{html}", "`` \{html}"),
      ("1 + \{html}", "1 + \{html}"),
      ("- \{html}\n  b", "- \{html} b"),
      ("a\n\{html}", "a \{html}".replace_all(old="*2*", new="{i:2}")),
      ("<table>\n\n</table>", "<table>\n</table>"),
      (
        "\u{E000}0\u{E000}\n\n\{html}",
        "\u{E000}0\u{E000}\n\{html}".replace_all(old="*2*", new="{i:2}"),
      ),
    ] {
    let (markdown, drawn) = case
    let editor = Editor::new(read_markdown(markdown).document)
    let got = editor
      .draw()
      .replace_all(old="|", new="")
      .replace_all(old="‹", new="")
      .replace_all(old="›", new="")
    assert_eq((markdown, got), (markdown, drawn))
  }
  // Nothing in it is of the app, and no address leads anywhere else.
  let read = read_markdown(
    "<table><tr><td><script>a</script><a href=javascript:b>c</a><span data-mention=user data-id=1 data-label=d></span></table>",
  )
  assert_eq(table_drawn(read.document), "(cd)")
  assert_true(
    read.document.blocks[0].body is Table(table) &&
    table.cell(0, 0) != 0UL &&
    table.rows[0].texts[0].runs.length() == 1,
  )
  // A wide one is cut, and many that do not end are looked at once.
  let wide = "a|".repeat(65) + "\n" + "-|".repeat(65)
  let read = read_markdown("- \{html}\n\n\{wide}\n\n\{html}\n\nb\n\n-\n")
  assert_true(read.cut)
  assert_eq(read.document.blocks.length(), 2)
  for
    part in [
      "- <table\n", "<table\n", "<table\n\n", "> <table\n", "<table></table>\n",
    ] {
    ignore(read_markdown(part.repeat(5000)))
  }
}
