///|
/// A small bar chart, 480 x 140.
let chart_png : Bytes = b"\x89\x50\x4e\x47\x0d\x0a\x1a\x0a\x00\x00\x00\x0d\x49\x48\x44\x52\x00\x00\x01\xe0\x00\x00\x00\x8c\x02\x03\x00\x00\x00\xd9\xfb\x92\x93\x00\x00\x00\x09\x50\x4c\x54\x45\xdb\xea\xfe\x25\x63\xeb\x93\xc5\xfd\x31\x39\xba\x2b\x00\x00\x00\x73\x49\x44\x41\x54\x78\xda\xed\xd4\xb1\x0d\x80\x30\x0c\x45\x41\x2f\xc9\x92\x99\x92\xce\x92\x9b\x08\x09\x30\x28\xb9\xd7\xfd\xc6\xd7\x39\x42\x92\x24\x6d\xd3\x91\x81\xc1\x60\x30\x18\xfc\x1d\x3c\x32\x30\x18\x0c\x06\x83\x3b\xe1\x7a\x1c\x0c\x06\x83\xc1\x60\x70\x0f\x5c\xcf\x81\xc1\xe0\xd5\xe0\xd9\x02\x83\xc1\xbd\xf0\xf5\xb7\x00\x06\x83\xc1\xe0\x7f\xc0\xcf\x2c\x30\x18\x0c\x06\xdf\x85\xdf\xa0\xc0\x60\x30\x18\x0c\x06\x83\xc1\x60\x30\x18\x0c\x06\x83\xc1\xe0\x36\xf8\x04\x6f\xe6\xf1\xd3\x97\xf3\xc3\x0d\x00\x00\x00\x00\x49\x45\x4e\x44\xae\x42\x60\x82"

///|
let reading_text : String =
  #|# Weekly report
  #|
  #|Orders grew **12%** over last week, _mostly_ from the new `checkout` flow. See the
  #|[full dashboard](https://example.com/dashboard) or ask in ~~#sales~~ **#growth**.
  #|中文段落同样可用：**涨幅：**5%，详见 https://example.com/report。
  #|
  #|![Orders per week, highest in the last one](chart)
  #|
  #|## What changed
  #|
  #|- One page instead of three
  #|- Payment methods
  #|  - Cards and transfers
  #|  - Wallets, which now ask for the name of the account holder only when the bank needs it
  #|- Clearer errors
  #|
  #|1. Read the numbers
  #|2. Pick the next experiment
  #|
  #|   It needs an owner and a date.
  #|3. Ship it
  #|
  #|- [x] Collect the data
  #|- [ ] Write the summary
  #|
  #|> Small steps are easier to undo.
  #|>
  #|> > Quoted inside a quote.
  #|
  #|### Results
  #|
  #|| Region | Orders | Change | Note |
  #||:--|--:|:-:|---|
  #|| North | 1,204 | +8% | Steady |
  #|| South | 986 | +21% | The campaign started here on Monday, two days before the others |
  #|| 华东 | 2,310 | +12% | `promo` active |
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
  #|HTML stays text: <b>bold</b>.

///|
let formula_text : String =
  #|### A line of text with $e^{i\pi} + 1 = 0$ in it
  #|
  #|A formula stands on the baseline of its line, and a comma stays with it: $f(x)$, $x_1$, ($y^2$). One that is higher than its line, like $\sum_{i=1}^{n} \frac{x_i}{n}$, makes room for itself. It has [the color of its link $a^2 + b^2$](https://example.com).
  #|
  #|中文里的公式，例如 $\sigma^2$，与正文对齐；设样本量为$n$，均值为$\bar{x}$。$\text{转化率} = \frac{a}{b}$ 里的中文用界面字体。
  #|
  #|| Name | Formula | Note |
  #||:--|:-:|:--|
  #|| Variance | $\frac{1}{n} \sum_i (x_i - \bar{x})^2$ | of all $n$ |
  #|| Softmax | $\sigma(z)_i = e^{z_i} / \sum_j e^{z_j}$ | sums to $1$ |
  #|
  #|The mean moves with the sample, and its error shrinks with the root of $n$:
  #|
  #|$$\bar{x} = \frac{1}{n} \sum_{i=1}^{n} x_i, \qquad \mathrm{SE} = \frac{s}{\sqrt{n}}$$
  #|
  #|The chance that a visitor buys is a curve between 0 and 1:
  #|
  #|\[
  #|p(\mathbf{x}) = \frac{1}{1 + e^{-(\beta_0 + \boldsymbol{\beta}^{\top} \mathbf{x})}}
  #|\]
  #|
  #|中文也可以写在公式里：
  #|
  #|$$\text{转化率} = \frac{\text{下单人数}}{\text{访问人数}} \times 100\%, \qquad f(x) = \begin{cases} 1 & \text{如果 } x > 0 \\ 0 & \text{否则} \end{cases}$$
  #|
  #|> A formula in a quote takes its softer color:
  #|>
  #|> $$\int_{-\infty}^{\infty} e^{-x^2}\,dx = \sqrt{\pi}$$
  #|
  #|- In a list, one that is wider than the view scrolls sideways:
  #|
  #|  $$\begin{pmatrix} \cos\theta & -\sin\theta \\ \sin\theta & \cos\theta \end{pmatrix} \begin{pmatrix} x \\ y \end{pmatrix} = \begin{pmatrix} x\cos\theta - y\sin\theta \\ x\sin\theta + y\cos\theta \end{pmatrix}, \qquad \left| \frac{\partial (u, v)}{\partial (x, y)} \right| = \left| \begin{matrix} u_x & u_y \\ v_x & v_y \end{matrix} \right| = u_x v_y - u_y v_x$$
  #|
  #|What it cannot set stays as it was written: $$\unknown{x}$$

///|
let diagram_text : String =
  #|### Picking a parcel
  #|
  #|```mermaid
  #|classDiagram
  #|  namespace Inventory {
  #|    class Shelf~T~ {
  #|      +String aisle
  #|      +take(int count) T
  #|    }
  #|    class Parcel {
  #|      +String trackingId
  #|      +dispatch()
  #|    }
  #|  }
  #|  Shelf "1" o-- "0..*" Parcel : stores
  #|```
  #|
  #|### Parcel records
  #|
  #|```mermaid
  #|erDiagram
  #|  PARCEL {
  #|    int id PK
  #|    string code UK
  #|  }
  #|  PARCEL ||--o{ SCAN : tracks
  #|  SCAN {
  #|    int parcel_id FK
  #|    date scanned_at
  #|  }
  #|```
  #|
  #|### A delivery exception
  #|
  #|```mermaid
  #|flowchart TD
  #|  A[Scan parcel] --> B{Address valid?}
  #|  B -->|Yes| C[Dispatch]
  #|  B -->|No| D[Review address ↗]:::issue
  #|  classDef issue fill:#fee4bf,stroke:#c87412,color:#642808
  #|  style C fill:#c0f0dd,stroke:#21906b,color:#144b39
  #|  linkStyle 2 stroke:#d38821,stroke-dasharray:4 3
  #|  click D href "https://example.org/address" "Review address"
  #|```
  #|
  #|### Tracking the return
  #|
  #|```mermaid
  #|stateDiagram-v2
  #|  [*] --> Requested
  #|  Requested --> Collected
  #|  Collected --> Refunded:::paid
  #|  classDef paid fill:#274bae,color:#fff,stroke:#779cf1
  #|  class Requested,Collected pending
  #|  classDef pending fill:#dae7ff,stroke:#779cf1,color:#182b53
  #|  style Requested stroke-dasharray:5 3
  #|```
  #|
  #|### An order, from the page to the parcel
  #|
  #|```mermaid
  #|flowchart TD
  #|  cart([Cart]) --> pay{Paid?}
  #|  pay -- yes --> stock[(Stock)]
  #|  pay -- no --> remind[Send a reminder]
  #|  remind -.-> cart
  #|  stock --> pack[[Pack the order]]
  #|  pack ==> ship((Ship))
  #|  stock --o report[/Weekly report/]
  #|```
  #|
  #|中文标签和子图同样可用，连线可以指向整个子图：
  #|
  #|```mermaid
  #|flowchart LR
  #|  user([访客]) --> 前端
  #|  subgraph 前端
  #|    page[商品页] --> form[下单表单]
  #|  end
  #|  subgraph 后端
  #|    api{{接口}} --> check{库存充足？}
  #|    check -->|是| db[(订单库)]
  #|    check -->|否| wait[排队等待]
  #|  end
  #|  form -->|提交| api
  #|  db --> mail>发送通知]
  #|```
  #|
  #|Who tells what to whom, and in which order:
  #|
  #|```mermaid
  #|sequenceDiagram
  #|  autonumber
  #|  actor 访客
  #|  participant web as Web shop
  #|  participant api as Orders
  #|  访客->>web: 提交订单
  #|  web->>+api: Create the order
  #|  alt in stock
  #|    api-->>web: Accepted
  #|    Note right of api: Packed within a day
  #|  else sold out
  #|    api--xweb: Refused
  #|  end
  #|  deactivate api
  #|  web-)访客: 显示结果
  #|```
  #|
  #|What an order can be, and what makes it something else:
  #|
  #|```mermaid
  #|stateDiagram-v2
  #|  [*] --> 待付款
  #|  state pay <<choice>>
  #|  待付款 --> pay : 付款
  #|  pay --> 待付款 : declined
  #|  pay --> Fulfil : accepted
  #|  state "Being fulfilled" as Fulfil {
  #|    [*] --> Packing
  #|    Packing --> Shipped : label printed
  #|    Shipped --> [*]
  #|  }
  #|  note right of 待付款 : Ends after 30 minutes
  #|  Fulfil --> [*]
  #|```
  #|
  #|> In a quote or a list, too. One that is wider than the view gets smaller, down to 80 %, and scrolls sideways below that:
  #|>
  #|> ```mermaid
  #|> graph LR
  #|>   A[Collect] --> B[Clean] --> C[Join] --> D[Group] --> E[Check] --> F[Approve] --> G[Publish] --> H[Archive]
  #|>   E -- fails --x B
  #|> ```
  #|
  #|Shares of a whole, and when the work happens:
  #|
  #|```mermaid
  #|pie showData title Orders by region
  #|  "North" : 1204
  #|  "South" : 986
  #|  "East" : 431
  #|  "West" : 278
  #|```
  #|
  #|```mermaid
  #|gantt
  #|  title Release plan
  #|  dateFormat YYYY-MM-DD
  #|  axisFormat %m/%d
  #|  section Build
  #|  Design :done, des, 2025-01-06, 2025-01-10
  #|  Code :active, after des, 5d
  #|  Ship :milestone, 2025-01-20, 0d
  #|  section Later
  #|  Docs :crit, 2025-01-21, 1w
  #|```
  #|
  #|When things happened, how a day feels, and how ideas hang together:
  #|
  #|```mermaid
  #|timeline
  #|  title Shop history
  #|  section Early
  #|    2019 : First stall
  #|         : First shop
  #|    2021 : Web shop opens
  #|  section Now
  #|    2024 : Second shop
  #|```
  #|
  #|```mermaid
  #|journey
  #|  title A working day
  #|  section Morning
  #|    Make tea: 5: Me
  #|    Go upstairs: 3: Me, Cat
  #|  section Work
  #|    Sit down: 4: Me, Cat
  #|    Ask for laptop: 1: Me
  #|```
  #|
  #|```mermaid
  #|mindmap
  #|  root((Shop))
  #|    Goods
  #|      Fresh
  #|      Packed
  #|    People
  #|      Staff
  #|      Guests
  #|```
  #|
  #|How the work grew, and two kinds of measured chart:
  #|
  #|```mermaid
  #|gitGraph
  #|  commit id: "start" tag: "v1"
  #|  branch shop
  #|  checkout shop
  #|  commit type: HIGHLIGHT
  #|  checkout main
  #|  merge shop
  #|```
  #|
  #|```mermaid
  #|quadrantChart
  #|  title What to stock first
  #|  x-axis Cheap --> Pricey
  #|  y-axis Rarely asked --> Often asked
  #|  quadrant-1 Stars
  #|  quadrant-2 Tempting
  #|  quadrant-3 Leave
  #|  quadrant-4 Steady
  #|  Fresh bread: [0.25, 0.85]
  #|  Truffle oil: [0.9, 0.3]
  #|```
  #|
  #|```mermaid
  #|xychart-beta
  #|  title "Orders per month"
  #|  x-axis [Jan, Feb, Mar, Apr]
  #|  y-axis "Orders" 0 --> 120
  #|  bar "Orders" [40, 70, 95, 110]
  #|  line "Target" [30, 55, 80, 100]
  #|```
  #|
  #|```mermaid
  #|sankey-beta
  #|
  #|Budget,Energy,120
  #|Energy,Useful,80
  #|Energy,Losses,40
  #|```
  #|
  #|```mermaid
  #|block-beta
  #|  columns 3
  #|  Front["Web shop"] Arrow<["HTTPS"]>(right) Edge["Gateway"]
  #|  block:store["Storage"]:3
  #|    columns 2
  #|    Orders[("Orders DB")] Cache[["Session cache"]]
  #|  end
  #|  Edge --> store
  #|```
  #|
  #|```mermaid
  #|requirementDiagram
  #|  direction LR
  #|  requirement "Fast checkout" {
  #|    id: REQ-1
  #|    text: "Confirm payment in two seconds"
  #|    risk: medium
  #|    verifymethod: test
  #|  }
  #|  element "Checkout suite" {
  #|    type: simulation
  #|    docref: tests/checkout
  #|  }
  #|  "Checkout suite" - verifies -> "Fast checkout"
  #|```
  #|
  #|```mermaid
  #|C4Context
  #|  Person(buyer, "Shopper", "Browses and places orders")
  #|  System_Boundary(shop, "Online shop") {
  #|    Container(web, "Storefront", "MoonBit", "Catalog and cart")
  #|    ContainerDb(db, "Ledger", "PostgreSQL", "Orders and stock")
  #|  }
  #|  System_Ext(pay, "Card network", "Authorizes charges")
  #|  Rel(buyer, web, "Visits", "HTTPS")
  #|  Rel(web, db, "Reads and writes", "SQL")
  #|  Rel(web, pay, "Authorizes", "TLS")
  #|```
  #|
  #|What it cannot draw stays as it was written:
  #|
  #|```mermaid
  #|packet-beta
  #|0-15: "Source Port"
  #|```

///|
/// Colors the comments, strings and keywords of a small sample. An app would use a real one.
fn highlight(
  code : String,
  palette : @widgets.Palette,
) -> Array[@engine.TextRun] {
  let runs = []
  let mut i = 0
  let letter = (c : UInt16) => {
    (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_'
  }
  while i < code.length() {
    let start = i
    let c = code[i]
    let color = if c == '/' && i + 1 < code.length() && code[i + 1] == '/' {
      while i < code.length() && code[i] != '\n' {
        i += 1
      }
      Some(palette.text_muted)
    } else if c == '"' {
      i += 1
      while i < code.length() && code[i] != '"' {
        i += 1
      }
      i = (i + 1).min(code.length())
      Some(palette.success)
    } else if letter(c) {
      while i < code.length() && letter(code[i]) {
        i += 1
      }
      match code[start:i].to_owned() {
        "fn" | "let" | "if" | "else" | "match" => Some(palette.accent)
        "Double" | "Int" | "String" => Some(palette.info)
        _ => None
      }
    } else {
      i += 1
      None
    }
    if color is Some(color) {
      runs.push(@engine.TextRun::colored(start, i, color))
    }
  }
  runs
}

///|
fn text_view_page(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = d.ui
  let pressed = sc.signal("")
  let open = (link : @markdown.Link) => pressed.set(link.url)
  let image = (image : @markdown.Image) => {
    if image.url == "chart" {
      Some(@signal.ImageSource::Data("catalog-chart", chart_png))
    } else {
      None
    }
  }
  let color = (code : @markdown.CodeBlock, palette : @widgets.Palette) => {
    highlight(code.code, palette)
  }
  d.section(
    sc,
    page,
    "Find in a document",
    "Press Enter for the next match. Select a task to update it.",
    body => {
      let bar = d.line(sc, body)
      let query = @signal.TextBuffer::new(sc, initial="orders")
      let checked = sc.signal([true, false, false])
      let report = () => {
        let tasks = [
          "Check the orders by region", "Review the query", "Send the summary",
        ]
        let list = tasks
          .mapi((i, t) => {
            let mark = if checked.get()[i] { "x" } else { " " }
            "- [\{mark}] " + t
          })
          .join("\n")
        let summary =
          #|## Weekly orders
          #|
          #|Orders grew **12%** this week. See the [dashboard](https://example.com/orders) for details.
          #|
        let results =
          #|Region | Orders | Change
          #|:-- | --: | --:
          #|North | 1,204 | +8%
          #|South | 986 | +21%
          #|
          #|```sql
          #|SELECT region, count(*)
          #|FROM orders
          #|GROUP BY region
          #|```
          #|
          #|### How we count orders
          #|
          #|We count each confirmed purchase once. Returns appear in the week they are processed.
          #|
          #|### Weekly breakdown
          #|
        let weeks = Array::makei(12, i => {
          let n = 12 - i
          "Week \{n} · \{1822 + n*31} orders, including \{263+n*9} from new customers."
        }).join("\n\n")
        @widgets.TextSource::Markdown(
          summary + "\n" + list + "\n\n" + results + "\n" + weeks,
        )
      }
      let options = @widgets.TextViewOptions::new(link_menu=true, on_task=(
        i,
        on,
      ) => {
        checked.update(old => {
          let next = old.copy()
          next[i] = on
          next
        })
      })
      let view = ui.text_view(
        sc,
        d.pane(sc, body, height=560),
        4018UL,
        report,
        height=() => 558,
        padding=14,
        options~,
        on_link=open,
        label="Order report",
      )
      let find = view.finder
      sc.effect(() => {
        let text = query.display()
        sc
        .graph()
        .untrack(() => {
          find.find(text, ignore_case=true)
          find.step() |> ignore
        })
      })
      ui.text_input(
        sc,
        bar,
        4019UL,
        query,
        label="Find in report",
        show_label=false,
        show_clear=true,
        width=135,
        on_submit=_ => find.step() |> ignore,
      )
      |> ignore
      d.note(sc, bar, () => {
        if find.find_error() != "" {
          return find.find_error()
        }
        let n = find.matches().length()
        let at = find.current().map_or(0, i => i + 1)
        "\{at} / \{n}"
      })
      for i, label in ["Prev", "Next"] {
        ui.button(
          sc,
          bar,
          4020UL + i.to_uint64(),
          () => label,
          () => find.step(backward=i == 0) |> ignore,
          enabled=() => !find.matches().is_empty(),
        )
        |> ignore
      }
      d.note(sc, body, () => {
        if pressed.get() == "" {
          "Right-click the dashboard link to copy its address."
        } else {
          pressed.get()
        }
      })
    },
  )
  d.section(sc, page, "Markdown", "Select across blocks, then copy.", body => {
    ui.text_view(
      sc,
      body,
      4010UL,
      () => Markdown(reading_text),
      on_link=open,
      image~,
      highlight=color,
      label="Weekly report",
    )
    |> ignore
    d.note(sc, body, () => {
      let url = pressed.get()
      if url == "" {
        "Links report here."
      } else {
        "Pressed \{url}"
      }
    })
  })
  d.section(
    sc,
    page,
    "Formulas",
    "TeX between dollar signs. A formula is one character to the selection, and copies as its TeX.",
    body => {
      ui.text_view(
        sc,
        body,
        4015UL,
        () => Markdown(formula_text),
        math=@tex.markdown(),
        label="Formulas",
      )
      |> ignore
    },
  )
  d.section(
    sc,
    page,
    "Diagrams",
    "Mermaid diagrams. A diagram is one character to the selection, and copies as its source.",
    body => {
      let address = sc.signal("Choose Review address to see its link here.")
      d.note(sc, body, () => address.get())
      ui.text_view(
        sc,
        body,
        4016UL,
        () => Markdown(diagram_text),
        fence=@diagram.markdown(on_link=link => address.set(link.url)),
        label="Diagrams",
      )
      |> ignore
    },
  )
  d.section(
    sc,
    page,
    "Streaming",
    "Text that grows at its end. Finished blocks and the selection in them stay.",
    body => {
      // The snapshot of the page shows it halfway, inside the table.
      let length = sc.signal(reading_text.length() * 2 / 3)
      let tick : Ref[() -> Unit] = Ref(() => ())
      let timer = ui.driver.timer(sc, () => (tick.val)())
      tick.val = () => {
        length.update(n => (n + 7).min(reading_text.length()))
        if length.peek() < reading_text.length() {
          timer.start(30)
        }
      }
      let row = d.line(sc, body)
      ui.button(sc, row, 4011UL, () => "Start again", () => {
        length.set(0)
        timer.start(30)
      })
      |> ignore
      ui.button(sc, row, 4012UL, () => "Go on", () => timer.start(30)) |> ignore
      ui.text_view(
        sc,
        body,
        4013UL,
        () => {
          let n = length.get()
          if n < reading_text.length() {
            Growing(reading_text[:n].to_owned())
          } else {
            Markdown(reading_text)
          }
        },
        height=() => 300.0,
        padding=12.0,
        follow_end=true,
        on_link=open,
        image~,
        highlight=color,
        label="Streaming report",
      )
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
          "### Entry \{i}\n\nParagraph with **bold** text and `code`, number \{i}.\n\n- first point\n- second point\n\n> A quote that belongs to entry \{i}.\n\n",
        )
      }
      let text = text.to_string()
      ui.text_view(
        sc,
        body,
        4014UL,
        () => Markdown(text),
        height=() => 260.0,
        padding=12.0,
        label="Long document",
      )
      |> ignore
    },
  )
  d.section(
    sc,
    page,
    "Footnotes and details",
    "Notes are numbered in the order they are read, and details open where they stand.",
    body => {
      let text = "Press <kbd>Ctrl</kbd> and <mark>this</mark> stayed visible[^one], and the water is H<sub>2</sub>O[^two].\n\n<details>\n<summary>More about the second note</summary>\n\nThe folded text, with x<sup>2</sup> inside.\n\n</details>\n\n[^one]: The first note.\n\n[^two]: The second note.\n"
      ui.text_view(
        sc,
        body,
        4017UL,
        () => Markdown(text),
        height=() => 220.0,
        padding=12.0,
        label="Footnotes and details",
      )
      |> ignore
    },
  )
}
