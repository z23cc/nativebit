///|
let editor_text : String =
  #|# Release plan
  #|
  #|The editor pagge is ready for releese on **Thursday**. Ask in _#editor_ first, or read the
  #|[checklist](https://example.com/checklist). The flag is `rich_editor`, and ~~the old one~~ is gone.
  #|中文输入、粗体**加粗**和标点都在同一个段落里。
  #|
  #|![Orders per week, highest in the last one](chart)
  #|
  #|## Before the release
  #|
  #|- [x] Collect what is still open
  #|- [ ] Write the notes
  #|- [ ] Tell the teams that build on it
  #|
  #|1. Freeze the branch
  #|2. Run the long tests
  #|   - on macOS and Windows
  #|   - in the browser, where the keyboard of a phone covers half of the page
  #|3. Ship it
  #|
  #|> Small steps are easier to undo.
  #|>
  #|> - And easier to read.
  #|
  #|```moonbit
  #|fn growth(now : Double, before : Double) -> Double {
  #|  // Both numbers are for a whole week, and "before" is never zero in this report.
  #|  (now - before) / before * 100.0
  #|}
  #|```
  #|
  #|---
  #|
  #|### After it
  #|
  #|Watch the numbers for a week.

///|
let editor_tables : String =
  #|Who does what, and by when:
  #|
  #|| Task | Owner | Due | Hours |
  #|| --- | --- | :-: | --: |
  #|| Collect **open** points | Ann Lee | 4 May | 6 |
  #|| Write the [notes](https://example.com/notes) | Bob Stone | 6 May | 12 |
  #|| 通知依赖它的团队 | 李雷 | 7 May | 2.5 |
  #|| مراجعة الترجمة العربية | سارة | 8 May | 4 |
  #|
  #|Orders per week, with more columns than there is room for:
  #|
  #|| Region | W1 | W2 | W3 | W4 | W5 | W6 | W7 | W8 | W9 |
  #|| --- | --: | --: | --: | --: | --: | --: | --: | --: | --: |
  #|| North | 120 | 132 | 128 | 141 | 150 | 149 | 163 | 170 | 182 |
  #|| South | 98 | 95 | 101 | 110 | 108 | 117 | 121 | 119 | 130 |

///|
let editor_details : String =
  #|<details><summary>**Can I change my order?**</summary>
  #|
  #|Yes, until it is packed. Open the order and choose *Edit*.
  #|
  #|- The price is worked out again.
  #|- The address can change, too.
  #|
  #|<details><summary>What if it is packed already?</summary>
  #|
  #|Send it back within 30 days.
  #|
  #|</details>
  #|</details>
  #|
  #|<details><summary>发票可以重新开具吗？</summary>
  #|
  #|可以，每个订单一次。
  #|
  #|</details>

///|
let editor_note : String =
  #|Every **box** leaves with a list of what is in it. Put the list in the b*ox* before you close it.
  #|
  #|| Size | Boxes | For |
  #|| --- | --: | --- |
  #|| Small box | 40 | Books |
  #|| Large box | 12 | Lamps |
  #|
  #|- [x] Count the boxes
  #|- [ ] Order more of the large ones

///|
fn rich_editor_page(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = d.ui
  let code = () => {
    d.section(
      sc,
      page,
      "Code languages",
      "Choose a sample, then edit it. Each language keeps your changes.",
      body => {
        let samples = [
          ("Bash", "# Total in dollars\ncount=3\necho \"$((count * 12))\""),
          ("C", "int total(int n) {\n  return n * 12;\n}"),
          ("C#", "int Price(int n) => n * 12;"),
          ("C++", "constexpr int price = 12;"),
          ("Clojure", "(defn total [count]\n  (* count 12))"),
          (
            "CMake", "project(Orders)\nset(PRICE 12)\nmessage(\"Price: ${PRICE}\")",
          ),
          ("CSS", ".price {\n  font-size: 16px;\n}"),
          ("Dart", "int total(int n) => n * 12;"),
          ("Diff", "@@ -1 +1 @@\n-price = 10\n+price = 12"),
          (
            "Dockerfile", "FROM alpine:3.20\nENV PRICE=12\nCMD [\"printenv\", \"PRICE\"]",
          ),
          ("Elixir", "defmodule Order do\n  def total(n), do: n * 12\nend"),
          (
            "Erlang", "-module(order).\n-export([total/1]).\ntotal(N) -> N * 12.",
          ),
          ("F#", "let total n = n * 12\nprintfn \"%d\" (total 3)"),
          (
            "GLSL", "uniform float price;\nfloat total(float n) {\n  return price * n;\n}",
          ),
          ("Go", "func total(n int) int {\n  return n * 12\n}"),
          ("GraphQL", "query Order {\n  order(id: \"A12\") { total }\n}"),
          ("Haskell", "total :: Int -> Int\ntotal n = n * 12"),
          ("HLSL", "float total(float n) {\n  return n * 12.0;\n}"),
          (
            "HTML", "<style>p { color: navy; }</style>\n<p>Receipt</p>\n<script>const price = 12;</script>",
          ),
          ("INI", "[order]\nprice = 12\nunit = \"USD\""),
          ("Java", "public int total(int n) {\n  return n * 12;\n}"),
          ("JavaScript", "const price = 12;\nconst label = `Total: ${price}`;"),
          ("JSON", "{\n  \"price\": 12,\n  \"unit\": \"USD\"\n}"),
          ("JSONC", "{\n  // Includes tax\n  \"price\": 12\n}"),
          ("JSX", "const Label = ({sum}) =>\n  <strong>{sum}</strong>;"),
          ("Julia", "total(n) = n * 12\nprintln(total(3))"),
          ("Kotlin", "fun total(n: Int) = n * 12"),
          ("LaTeX", "\\section{Total}\nThe price is $12n$ dollars."),
          ("Lua", "local function total(n)\n  return n * 12\nend"),
          ("Makefile", "PRICE := 12\nshow:\n\t@echo $(PRICE)"),
          ("Markdown", "# Order summary\n\nUnit price is `12 USD`."),
          ("MoonBit", "fn total(n : Int) -> Int {\n  n * 12\n}"),
          ("Nix", "{ count ? 3 }:\nlet price = 12;\nin count * price"),
          (
            "Objective-C", "@interface Order : NSObject\n@property int total;\n@end",
          ),
          ("OCaml", "let total n = n * 12\nlet cost = total 3"),
          ("Perl", "my $price = 12;\nprint $price * 3;"),
          ("PHP", "<?php\nfunction total($n) {\n  return $n * 12;\n}"),
          ("PowerShell", "$price = 12\nWrite-Output ($price * 3)"),
          (
            "Protobuf", "syntax = \"proto3\";\nmessage Order {\n  int32 price = 1;\n}",
          ),
          (
            "Python", "def total(items):\n    # Prices include tax\n    return sum(items)",
          ),
          ("R", "total <- function(n) {\n  n * 12\n}"),
          ("Ruby", "def total(n)\n  n * 12\nend"),
          (
            "Rust", "fn price(count: u32) -> u32 {\n  // Two for the price of one\n  let pairs = count / 2;\n  (pairs + count % 2) * 12\n}",
          ),
          ("Scala", "def total(n: Int): Int = n * 12"),
          ("SCSS", "$size: 16px;\n.price { font-size: $size; }"),
          ("SQL", "SELECT item, SUM(price)\nFROM orders\nGROUP BY item;"),
          ("Swift", "func total(_ n: Int) -> Int {\n  return n * 12\n}"),
          (
            "Terraform", "variable \"price\" {\n  type = number\n  default = 12\n}",
          ),
          ("TOML", "[order]\nprice = 12\nunit = \"USD\""),
          ("TSX", "const Price = (sum: number) =>\n  <strong>{sum}</strong>;"),
          (
            "TypeScript", "function total(items: number[]) {\n  return items.reduce(\n    (a, b) => a + b, 0);\n}",
          ),
          ("WGSL", "fn total(n: u32) -> u32 {\n  return 12u * n;\n}"),
          ("XML", "<order>\n  <price unit=\"USD\">12</price>\n</order>"),
          ("YAML", "order:\n  price: 12\n  unit: \"USD\""),
          ("Zig", "fn total(n: u32) u32 {\n    return n * 12;\n}"),
        ]
        let selected = sc.signal(43UL) // Rust
        let options = samples.mapi((i, item) => {
          @widgets.SelectOption::new(i.to_uint64() + 1UL, item.0)
        })
        ui.select(
          sc,
          body,
          4059UL,
          "Language",
          options,
          () => selected.get(),
          k => selected.set(k),
          sc.signal(@widgets.SelectModel::closed()),
        )
        |> ignore
        let slot = ui.column(sc, body)
        @signal.for_each_in(sc, slot, () => [selected.get()], (sub, k) => {
          let i = k.to_int() - 1
          let (name, text) = samples[i]
          let editor = @widgets.CodeEditor::new(ui.driver, sub, text)
          ui.syntax(@grammars.find(name)).install(editor)
          sub.on_cleanup(() => samples[i] = (name, editor.text()))
          let node = ui.new_box(sub, 0UL, layout={
            ..@engine.LayoutStyle::default(),
            direction: Column,
          })
          let box = ui.driver.watch_layout(node)
          ui.code_editor(
            sub,
            node,
            4058UL,
            editor,
            width=300,
            height=160,
            find_open=() => false,
            size=() => (box().w, 160.0),
          )
          |> ignore
          node
        })
      },
    )
    d.section(
      sc,
      page,
      "INI editor",
      "Alt + drag selects columns. Ctrl or Cmd + / toggles comments.",
      body => {
        let ini = @widgets.CodeEditor::new(
          ui.driver,
          sc,
          "[server]\nhost = localhost\nport = 8080\nroot\t= /var/www/site/public\n; Restart to apply",
        )
        ini.set_syntax(
          (line, _) => {
            let end = line.find("=").unwrap_or(line.length())
            let color = if line.has_prefix("[") {
              @nb.Color::rgb(170, 95, 215)
            } else if line.has_prefix(";") {
              @nb.Color::rgb(77, 151, 105)
            } else {
              @nb.Color::rgb(60, 130, 225)
            }
            ([@engine.TextRun::colored(0, end, color)], 0)
          },
          comment=";",
          pairs="[]",
        )
        let assist = @widgets.EditorAssist::new(
          sc,
          ini,
          hover=(at, show) => {
            if at >= 26 && at < 30 {
              show(26, 30, (sub, panel) => {
                d.note(sub, panel, () => "Listening port")
              })
            }
          },
          definition=_ => ini.reveal_range(0, "[server]") |> ignore,
          actions=_ => [@widgets.menu_action(1UL, "Toggle comment", 1U)],
          on_action=_ => ini.toggle_comment() |> ignore,
        )
        let caret = ini.text().find("site").unwrap()
        ini.set_selections([(caret, caret)]) |> ignore
        assist.inline_help(
          hints=() => {
            ini
            .buffer()
            .display()
            .find("root")
            .map_or([], i => [(i + 4, ": Path")])
          },
          suggest=r => {
            if r.caret == caret && r.source[caret:].has_prefix("site/") {
              (r.reply)("releases/current/") |> ignore
            }
          },
        )
        assist.set_folds([(0, 2)])
        assist.set_marks([
          {
            start: 33,
            end: 37,
            severity: Warning,
            message: "Development port",
          },
        ])
        |> ignore
        let slot = ui.column(sc, body)
        let box = ui.driver.watch_layout(slot)
        let field = ui.code_editor(
          sc,
          slot,
          4055UL,
          ini,
          assist~,
          width=300,
          height=360,
          max_height=() => 460,
          find_open=() => d.open == "code" && box().w >= 440,
          size=() => (box().w, if box().w < 440 { 184 } else { 336 }),
        )
        let add = () => {
          let n = ini.text().length()
          if assist.insert_completion(
              "\n[${1:cache}]\npath = /var/$1\nmode = ${2|local,shared|}$0",
              range=(n, n),
              snippet=true,
            ) {
            ui.driver.focus_id(field.id()) |> ignore
          }
        }
        assist.block(2, 36, (child, row) => {
          let buttons = d.line(child, row)
          ui.button(child, buttons, 4056UL, () => "Select port", () => {
            ini.reveal_range(33, "8080") |> ignore
          })
          |> ignore
          ui.button(child, buttons, 4057UL, () => "Add section", add) |> ignore
        })
        |> ignore
        if d.open == "columns" {
          assist.select_columns((1, 0), (3, 4)) |> ignore
          ui.driver.focus_id(field.id()) |> ignore
        }
        if d.open == "snippet" {
          add()
        }
      },
    )
    let sub = "Visible blanks, indent guides, column rulers and diff bars."
    d.section(sc, page, "Editor guides", sub, b => {
      let base = "fn sum(xs : Array[Int]) -> Int {\n  let mut n = 0\n  n\n}\n"
      let src = "fn sum(xs : Array[Int]) -> Int {\n    let mut n = 0\n\n    // 宽字符对齐列标尺\n\tfor x in xs {\n\t\tn = n + x\n\t}\n    n\n}"
      let ed = @widgets.CodeEditor::new(ui.driver, sc, src)
      ui.syntax(@grammars.find("moonbit")).install(ed)
      ed.query_buffer().set_text("xs") |> ignore
      let (a, bi) = (@widgets.EditorAssist::new(sc, ed), sc.signal(0))
      let md : Array[@widgets.VisibleBlanks] = [All, Selection, Hidden]
      let lb = ["Blanks: all", "Blanks: selection", "Blanks: off"]
      let (bl, ig, rl) = (() => md[bi.get()], () => true, () => [24, 36])
      let ch = () => @widgets.EditorChanges::BaseText(base)
      a.guides(blanks=bl, indent_guides=ig, rulers=rl, changes=ch)
      let nxt = () => bi.update(i => (i + 1) % 3)
      let _ = ui.button(sc, d.line(sc, b), 4061UL, () => lb[bi.get()], nxt)
      let slot = ui.column(sc, b)
      let (box, nf) = (ui.driver.watch_layout(slot), () => false)
      let _ = ui.code_editor(
        sc,
        slot,
        4062UL,
        ed,
        assist=a,
        width=300,
        height=210,
        find_open=nf,
        size=() => (box().w, 210.0F),
      )
    })
  }
  let top_code = ["code", "snippet", "columns", "guides"].contains(d.open)
  if top_code {
    code()
  }
  let image = (picture : @richdoc.Picture) => {
    if picture.url == "chart" {
      Some(@signal.ImageSource::Data("catalog-chart", chart_png))
    } else {
      None
    }
  }
  let color = (code : @markdown.CodeBlock, palette : @widgets.Palette) => {
    highlight(code.code, palette)
  }
  let editor = (markdown : String) => {
    @widgets.RichEditor::new(
      ui.driver,
      sc,
      @richdoc.read_markdown(markdown).document,
    )
  }
  let tables = () => {
    d.section(
      sc,
      page,
      "Tables",
      "Tab goes to the next cell. Drag over cells to select them, or the line after a cell to size its column.",
      body => {
        let editor = editor(editor_tables)
        let buttons = d.line(sc, body)
        let commands : Array[(String, @richdoc.TableCommand)] = [
          ("Add row", AddRow(after=true)),
          ("Add column", AddColumn(after=true)),
          ("Delete rows", DeleteRows),
          ("Delete columns", DeleteColumns),
          ("Header row", ToggleHeader),
          ("Align right", SetAlign(Some(Right))),
        ]
        for i, item in commands {
          let (label, command) = item
          ui.button(
            sc,
            buttons,
            4070UL + i.to_uint64(),
            () => label,
            () => editor.run(Table(command)) |> ignore,
            variant=Outline,
            enabled=() => editor.can(Table(command)),
          )
          |> ignore
        }
        let box = ui.column(sc, body)
        ui.rich_editor(
          sc,
          box,
          4046UL,
          editor,
          height=() => 200.0,
          max_height=() => 720.0,
          label="Tables",
        )
        |> ignore
        ui.rich_bubble(sc, 4047UL, editor) |> ignore
        let blocks = editor.document().blocks
        let select = (from, to) => {
          guard blocks[1].body is Table(table) else { return }
          let at = (cell : (Int32, Int32)) => {
            let pos : @richdoc.Pos = {
              text: table.cell(cell.0, cell.1),
              offset: 0,
            }
            pos
          }
          editor.select(at(from), at(to)) |> ignore
          @widgets.focus_scope(box, autofocus=true)
        }
        match d.open {
          "cells" => select((1, 1), (2, 2))
          "rtl" => {
            ui.driver.bind_direction(sc, () => Rtl, root=body)
            select((4, 0), (4, 0))
          }
          _ => ()
        }
      },
    )
  }
  let details = () => {
    d.section(
      sc,
      page,
      "Details",
      "The arrow opens and closes them. They start open where you can edit, and closed where you can only read.",
      body => {
        for
          item in [
            (4048UL, "Questions", false),
            (4049UL, "Questions to read", true),
          ] {
          let (key, label, reads) = item
          ui.rich_editor(
            sc,
            body,
            key,
            editor(editor_details),
            height=() => 60.0,
            max_height=() => 420.0,
            label~,
            read_only=() => reads,
          )
          |> ignore
        }
      },
    )
  }
  let note = () => {
    d.section(
      sc,
      page,
      "A note",
      "Grows from four lines to twelve, then scrolls. Ctrl or Cmd + F finds and replaces.",
      body => {
        let editor = editor(editor_note)
        let most = 280
        editor.limit(Some(most))
        let find = @widgets.RichFind::new(editor, sc)
        find.find_options(ignore_case=true)
        find.query_buffer().set_text("box") |> ignore
        let line = d.line(sc, body)
        ui.button(sc, line, 4080UL, () => "Find", () => find.open()) |> ignore
        d.note(sc, line, () => {
          "\{editor.characters()} / \{most} characters, \{editor.words()} words"
        })
        let slot = ui.column(sc, body)
        ui.rich_find(sc, slot, 4081UL, find)
        ui.rich_editor(
          sc,
          slot,
          4082UL,
          editor,
          height=() => @widgets.rich_lines(4),
          max_height=() => @widgets.rich_lines(12),
          label="A note",
        )
        |> ignore
        if d.open == "find" {
          find.open()
          find.find_next() |> ignore
        }
      },
    )
  }
  if d.open == "find" {
    note()
  }
  let shows_table = d.open is ("cells" | "rtl")
  if shows_table {
    tables()
  }
  if d.open == "details" {
    details()
  }
  d.section(
    sc,
    page,
    "Document",
    "Select text to style or link it. Tab changes the level in a list.",
    body => {
      let editor = editor(editor_text)
      ui.spellcheck_rich(sc, editor, d.spelling) |> ignore
      ui.rich_editor(
        sc,
        body,
        4040UL,
        editor,
        height=() => 820.0,
        label="Release plan",
        image~,
        highlight=color,
      )
      |> ignore
      ui.rich_bubble(sc, 4045UL, editor) |> ignore
      if d.open == "selection" {
        let blocks = editor.document().blocks
        editor.select({ text: blocks[1].id, offset: 24, }, {
          text: blocks[5].id,
          offset: 9,
        })
        |> ignore
        @widgets.focus_scope(body, autofocus=true)
      }
    },
  )
  if !shows_table {
    tables()
  }
  if d.open != "details" {
    details()
  }
  if d.open != "find" {
    note()
  }
  d.section(
    sc,
    page,
    "Empty",
    "Grows as you type. / lists blocks and @ lists people.",
    body => {
      let editor = editor("")
      ui.rich_editor(
        sc,
        body,
        4041UL,
        editor,
        height=() => 120.0,
        max_height=() => 320.0,
        label="Notes",
        placeholder="Type / for blocks",
      )
      |> ignore
      ui.rich_menu(sc, 4043UL, editor, '/', "Blocks", query => {
        @widgets.match_entries(@widgets.rich_entries(ui~), query)
      })
      |> ignore
      let people : Array[@widgets.RichEntry] = [
        "Ann Lee", "Bob Stone", "Cara Diaz", "李雷", "韩梅梅",
      ].mapi((i, name) => {
        let key = i.to_uint64() + 1UL
        let person : @richdoc.Atom = Mention({
          kind: "person",
          id: key.to_string(),
          label: name,
        })
        { key, label: name, pick: Run(InsertAtom(person)), }
      })
      ui.rich_menu(sc, 4044UL, editor, '@', "People", query => {
        @widgets.match_entries(people, query)
      })
      |> ignore
    },
  )
  d.section(
    sc,
    page,
    "Long document",
    "10,000 blocks, of which only those on screen are built.",
    body => {
      let text = StringBuilder()
      for i in 1..<2501 {
        text.write_string(
          "### Entry \{i}\n\nParagraph with **bold** text and `code`, number \{i}.\n\n- first point\n- second point\n\n",
        )
      }
      ui.rich_editor(
        sc,
        body,
        4042UL,
        editor(text.to_string()),
        height=() => 260.0,
        label="Long document",
      )
      |> ignore
    },
  )
  if !top_code {
    code()
  }
}
