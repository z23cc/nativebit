///|
fn block_of(source : String) -> BlockDiagram raise Refused {
  read_block(Reader::new(source))
}

///|
fn block_refused(source : String) -> Bool {
  let _ = block_of(source) catch { _ => return true }
  false
}

///|
fn check_block_layout(source : String) -> Placed raise {
  let b = block_of(source) catch { _ => fail("refused: " + source) }
  let d = b.diagram(in_english)
  let sizes = d.texts.map(guess_size)
  let placed = (d.place)(sizes) catch { _ => fail("place refused: " + source) }
  assert_eq(placed.middles.length(), d.texts.length())
  assert_true(
    placed.width > 0.0 &&
    placed.width < 1.0e6 &&
    placed.height > 0.0 &&
    placed.height < 1.0e6,
  )
  for bx in placed.boxes {
    assert_true(
      bx.x >= -0.01 &&
      bx.y >= -0.01 &&
      bx.w > 0.0 &&
      bx.h > 0.0 &&
      bx.x + bx.w <= placed.width + 0.01 &&
      bx.y + bx.h <= placed.height + 0.01,
      msg="box outside bounds in: " + source,
    )
  }
  let label_boxes : Array[(Int32, Box)] = []
  for i, m in placed.middles {
    let (w, h) = sizes[i]
    guard w > 0.0 && h > 0.0 && d.texts[i].text != "" else { continue }
    let lb = Box::{ x: m.0 - w / 2.0, y: m.1 - h / 2.0, w, h, }
    assert_true(
      lb.x >= -0.01 &&
      lb.y >= -0.01 &&
      lb.x + lb.w <= placed.width + 0.01 &&
      lb.y + lb.h <= placed.height + 0.01,
      msg="label outside bounds: '\{d.texts[i].text}' in " + source,
    )
    for prev in label_boxes {
      assert_false(
        lb.meets(prev.1),
        msg="labels overlap: '\{d.texts[prev.0].text}' and '\{d.texts[i].text}' in " +
          source,
      )
    }
    label_boxes.push((i, lb))
  }
  for p in [@widgets.Palette::light(), @widgets.Palette::dark()] {
    ignore((placed.strokes)(p))
    for k, bx in placed.boxes {
      ignore(d.paints[k](p, bx))
    }
  }
  placed
}

///|
let block_real_examples : Array[String] = [
  // 1. Mermaid docs: simple one-row block diagram
  "block-beta\n  a b c",
  // 2. Mermaid docs: columns wrap
   "block-beta\n  columns 1\n  db((\"DB\"))\n  blockArrowId6<[\"&nbsp;&nbsp;&nbsp;\"]>(down)\n  block:ID\n    A\n    B[\"A wide one in the middle\"]\n    C\n  end\n  space\n  D\n  ID --> D\n  C --> D\n  style B fill:#969,stroke:#333,stroke-width:4px",
  // 3. Mermaid docs: column spans
   "block-beta\n  columns 3\n  a[\"Slot 1\"] b:2\n  c:3\n  d e f",
  // 4. Mermaid docs: composite nested blocks with inner columns
   "block-beta\n  columns 3\n  a:3\n  block:group1:2\n    columns 2\n    h i j k\n  end\n  g\n  block:group2:3\n    %% columns auto (default)\n    l m n o p q r\n  end",
  // 5. Mermaid docs: all block arrow directions
   "block-beta\n  columns 3\n  a<[\"right\"]>(right) b<[\"left\"]>(left) c<[\"up\"]>(up)\n  d<[\"down\"]>(down) e<[\"x\"]>(x) f<[\"y\"]>(y)\n  g<[\"r,d\"]>(right, down) h<[\"l,u\"]>(left, up) i<[\"4way\"]>(right, left, up, down)",
  // 6. Mermaid docs: space and space:N
   "block-beta\n  columns 5\n  a space:3 b\n  space:2 c space:2",
  // 7. Mermaid docs: all node shapes
   "block-beta\n  columns 4\n  a[\"Square\"] b(\"Rounded\") c([\"Stadium\"]) d[[\"Subroutine\"]]\n  e[(\"Cylinder\")] f((\"Circle\")) g>\"Asymmetric\"] h{\"Rhombus\"}\n  i{{\"Hexagon\"}} j[/\"Parallelogram\"/] k[\\\"Alt\"\\] l[/\"Trapezoid\"\\]\n  m[\\\"Inv Trap\"/] n(((\"Double\")))",
  // 8. Mermaid docs: edges and labeled edges
   "block-beta\n  columns 3\n  Start space:2\n  Start -- \"forwards\" --> Middle\n  Middle -- \"outputs\" --> End",
  // 9. Mermaid docs: styling and classes
   "block-beta\n  columns 3\n  a:::hot b c\n  classDef hot fill:#f96,stroke:#333\n  class b hot\n  style c fill:#bbf,stroke:#f66,stroke-dasharray: 5 5",
  // 10. Plain `block` header with `columns auto`
   "block\n  columns auto\n  Alpha Beta Gamma",
  // 11. Corpus 0: 4-column priority matrix
   "block-beta\n    columns 4\n    block:highest:1\n        columns 1\n        H[\"HIGHEST\"]\n        correction[\"correction\\nUser corrections\"]\n    end\n    block:high:1\n        columns 1\n        HI[\"HIGH\"]\n        error[\"error\\nFailures & bugs\"]\n        blocker[\"blocker\\nUnresolved blocks\"]\n        decision[\"decision\\nArch choices\"]\n    end\n    block:medium:1\n        columns 1\n        M[\"MEDIUM\"]\n        preference[\"preference\\nUser style\"]\n        learning[\"learning\\nNew knowledge\"]\n        task[\"task\\nTask tracking\"]\n        insight[\"insight\\nDiscoveries\"]\n    end\n    block:low:1\n        columns 1\n        L[\"LOW\"]\n        progress[\"progress\\nStatus updates\"]\n        context[\"context\\nBackground\"]\n        technical_note[\"technical_note\\nReference docs\"]\n    end\n    style highest fill:#c62828,color:#fff\n    style high fill:#ef6c00,color:#fff\n    style medium fill:#f9a825,color:#000\n    style low fill:#2e7d32,color:#fff\n    style H fill:#c62828,color:#fff\n    style HI fill:#ef6c00,color:#fff\n    style M fill:#f9a825,color:#000\n    style L fill:#2e7d32,color:#fff",
  // 12. Corpus 1: OS architecture layers with transparent classDef
   "block-beta\n  columns 1\n  A[\"Applications, services\"] Middleware\n  block\n    columns 1\n    Platform\n    B[\"Operating System\"] C[\"Computer and network hardware\"]\n  end\nclass Platform BT\nclassDef BT stroke:transparent,fill:transparent",
  // 13. Corpus 2: JWT token structure
   "block-beta\n    columns 3\n    A[\"Header\\nalgorithm: HS256\\ntype: JWT\"]:1\n    B[\"Payload\\nsub: username\\nrole: ADMIN/TEACHER/STUDENT\\nexp: timestamp\\niat: timestamp\"]:1\n    C[\"Signature\\nHMAC-SHA256(\\nbase64(header)+'.'+base64(payload),\\nJWT_SECRET\\n)\"]:1",
  // 14. Corpus 3: Database file pages free list
   "block-beta\n    columns 6\n    P0[\"Page 0\\nFile Header\\n• page count\\n• free list head\\n• magic bytes\"]:1\n    P1[\"Page 1\\nData / Index\\nPage\"]:1\n    P2[\"Page 2\\nData / Index\\nPage\"]:1\n    P3[\"Page 3\\n(freed)\\nnext_free → 5\"]:1\n    P4[\"Page 4\\nData / Index\\nPage\"]:1\n    P5[\"Page 5\\n(freed)\\nnext_free → 0 (nil)\"]:1\n    style P0 fill:#555,color:#fff\n    style P3 fill:#888,color:#fff\n    style P5 fill:#888,color:#fff",
  // 15. Corpus 4: Slotted database page layout with titled composite blocks
   "block-beta\n    columns 1\n    block:header[\"Page Header (fixed, e.g. 16 bytes)\"]\n        columns 4\n        A[\"page_id\\n4B\"]\n        B[\"slot_count\\n2B\"]\n        C[\"free_space\\noffset 2B\"]\n        D[\"flags /\\nreserved 8B\"]\n    end\n    block:slots[\"Slot Directory (grows →)\"]\n        columns 4\n        S0[\"Slot 0\\noffset + len\"]\n        S1[\"Slot 1\\noffset + len\"]\n        S2[\"Slot 2\\n(deleted)\"]\n        S3[\"Slot 3\\noffset + len\"]\n    end\n    FREE[\"Free Space\\n(shrinks from both ends as page fills)\"]\n    block:tuples[\"Tuple Data (grows ←)\"]\n        columns 3\n        T3[\"Tuple 3 bytes\"]\n        T1[\"Tuple 1 bytes\"]\n        T0[\"Tuple 0 bytes\"]\n    end\n    style header fill:#555,color:#fff\n    style slots fill:#7a5195,color:#fff\n    style FREE fill:#ddd,color:#333\n    style tuples fill:#4a6fa5,color:#fff",
  // 16. Corpus 5: B+Tree node layout with brackets inside quoted strings
   "block-beta\n    columns 1\n    block:hdr[\"Node Header\"]\n        columns 5\n        A[\"is_leaf\\n1B\"]\n        B[\"key_count\\n2B\"]\n        C[\"parent\\nPageID 4B\"]\n        D[\"next_leaf\\nPageID 4B\"]\n        E[\"reserved\"]\n    end\n    block:entries[\"Key-Pointer Pairs\"]\n        columns 1\n        F[\"For internal: [childPtr₀] [key₁, childPtr₁] [key₂, childPtr₂] ...\"]\n        G[\"For leaf: [key₁, TupleID₁] [key₂, TupleID₂] ...\"]\n    end\n    style hdr fill:#8b6f47,color:#fff\n    style entries fill:#555,color:#fff",
  // 17. Corpus 6: NPU floorplan with span 4 titled composite block
   "block-beta\n    columns 4\n    block:TOP[\"NPU_top Floorplan (完整版，详见第 11 章简化版)\"]:4\n        columns 4\n        BUS[\"M04 System Bus\"]:2\n        DRAM[\"M03 DRAM Ctrl\"]:2\n        DC[\"M01 Dataflow Controller\"]:2\n        SRAM[\"M02 SRAM 512KB\"]:2\n        SA[\"M00 Systolic Array 8x8\"]:4\n        ATT[\"M09 Attention\"]\n        FFN[\"M10 FFN\"]\n        RN[\"M11 RMS/RoPE\"]\n        SM[\"M12 Softmax\"]\n        ISA[\"M13 ISA Dec\"]\n        TS[\"M08 Thread Sched\"]\n        CLK[\"M06 Clock\"]\n        RST[\"M07 Reset\"]\n        PWR[\"M05 Power Mgr\"]\n        BOOT[\"M14 Secure Boot\"]\n        JTAG[\"M15 JTAG\"]\n        IO[\"M16 ISA I/F\"]\n    end",
  // 18. Corpus 7: Binary file format header/index/pages
   "block-beta\n  columns 1\n  h[\"Header (8 bytes)\"]\n  i[\"Page Index (page_count × 16 bytes)\"]\n  d[\"Page 0 .. Page N (raw image bytes)\"]\n  style h fill:#1a1a2e,stroke:#444,color:#fff\n  style i fill:#16213e,stroke:#444,color:#fff\n  style d fill:#0f3460,stroke:#444,color:#fff",
  // 19. Corpus 8: Clean architecture 4 layers + chained edges
   "block-beta\n    columns 1\n    block:API[\"🌐 API LAYER\"]\n        A1[\"Handles external communication (SBE, REST, WebSocket)\"]\n        A2[\"Request/response serialization, authentication, rate limiting\"]\n    end\n    block:APP[\"⚙️ APPLICATION LAYER\"]\n        B1[\"Use cases, orchestration, transaction management\"]\n        B2[\"No business logic, only coordination\"]\n    end\n    block:DOM[\"🎯 DOMAIN LAYER\"]\n        C1[\"Core business logic, entities, value objects, domain events\"]\n        C2[\"Pure Rust, no I/O, no external dependencies\"]\n    end\n    block:INF[\"🔧 INFRASTRUCTURE LAYER\"]\n        D1[\"Adapters for external systems (venues, databases, messaging)\"]\n        D2[\"Implements domain interfaces\"]\n    end\n    API --> APP --> DOM --> INF",
  // 20. Corpus 9: C struct memory map with `<br/>`
   "block-beta\n  columns 4\n  A[\"struct embedmq_s<br/>(control block)\"]:1\n  B[\"handler table<br/>N × {uuid,fn,ctx}\"]:1\n  C[\"ring buffer<br/>queue_size bytes\"]:1\n  D[\"dispatch buf<br/>max_msg_size bytes\"]:1\n  style A fill:#457b9d,stroke:#a8dadc,color:#fff\n  style B fill:#52b788,stroke:#b7e4c7,color:#fff\n  style C fill:#e07a5f,stroke:#f2cc8f,color:#fff\n  style D fill:#81b29a,stroke:#b7e4c7,color:#fff",
  // 21. Corpus 10: Bare Chinese tokens in 3-column grid
   "block-beta\n    columns 3\n    解析 渲染 输出\n    主题 图表 图片",
  // 22. Corpus 11: Chinese microservice architecture with space, span 3, and 5 edges
   "block-beta\n    columns 3\n    A[\"前端应用\"] B[\"API网关\"] C[\"数据库\"]\n    A --> B\n    B --> C\n    space\n    D[\"用户认证\"]\n    space\n    D --> B\n    E[\"缓存层\"]:3\n    B --> E\n    E --> C",
  // 23. Anonymous block:2 span without ID
   "block-beta\n  columns 3\n  left\n  block:2\n    columns 2\n    inner1 inner2\n    inner3 inner4\n  end",
  // 24. Markdown backtick strings in block labels
   "block-beta\n  columns 2\n  m1[\"`**Bold** and\n*italic* line`\"]\n  m2[\"`Code` block\"]",
  // 25. Dotted, thick, bidirectional and cross/circle edge tips
   "block-beta\n  columns 2\n  A B\n  C D\n  A -. \"sync\" .-> B\n  C == \"bus\" ==> D\n  A <--> C\n  B x--o D",
  // 26. Skip-row edge detour around middle block in 1-column stack
   "block-beta\n  columns 1\n  Top\n  Middle\n  Bottom\n  Top -- \"bypass\" --> Bottom",
  // 27. Skip-column edge detour in single row
   "block-beta\n  columns 3\n  Left Mid Right\n  Left -- \"jump\" --> Right",
  // 28. Extended `@{ shape: ... }` attributes inside block-beta
   "block-beta\n  columns 3\n  doc1@{ shape: doc, label: \"Invoice\" }\n  q1@{ shape: das, label: \"Events\" }\n  store1@{ shape: disk, label: \"Archive\" }",
  // 29. Frontmatter, init directive, accTitle, accDescr, and DEFAULT classDef
   "---\ntitle: Hardware bus\n---\n%%{init: {'theme': 'neutral'}}%%\nblock-beta\n  accTitle: Bus layout\n  accDescr { CPU and peripherals }\n  columns 3\n  CPU RAM IO\n  classDef DEFAULT fill:#eef,stroke:#448",
  // 30. Deeply nested 4-level composite blocks
   "block-beta\n  columns 2\n  block:L1:2\n    columns 2\n    a1\n    block:L2\n      block:L3\n        leaf[\"Core\"]\n      end\n    end\n  end",
  // 31. Clickable links and linkStyle
   "block-beta\n  columns 2\n  Docs[\"Docs\"] Repo[\"Repo\"]\n  Docs -->|\"open\"| Repo\n  click Docs href \"https://example.org/docs\" \"Open docs\"\n  linkStyle 0 stroke:#2786da",
  // 32. Right-to-left Hebrew/Arabic blocks
   "block-beta\n  columns 2\n  קלט[\"קלט\"] פלט[\"פלט\"]\n  קלט --> פלט",
]

///|
test "thirty-two real block-beta diagrams lay out without overlapping labels" {
  assert_eq(block_real_examples.length(), 32)
  for code in block_real_examples {
    check_block_layout(code) |> ignore
  }
}

///|
test "block-beta wraps rows at columns and stretches single-row auto grids" {
  let wrapped = check_block_layout("block-beta\ncolumns 2\nOne Two\nThree")
  assert_true(wrapped.middles[0].0 < wrapped.middles[1].0)
  assert_true((wrapped.middles[0].1 - wrapped.middles[1].1).abs() < 0.5)
  assert_true(wrapped.middles[2].1 > wrapped.middles[0].1 + 20.0)
  let single = check_block_layout("block\nOne Two Three")
  assert_true((single.middles[0].1 - single.middles[1].1).abs() < 0.5)
  assert_true((single.middles[1].1 - single.middles[2].1).abs() < 0.5)
}

///|
test "block-beta refuses 10000 columns, 1 MB source, and malformed structures" {
  for
    bad in [
      "block-beta", "block-beta\n  columns 3", "block-beta\n  space:4", "block-beta\n  columns 0\n  a",
      "block-beta\n  columns 10000\n  a b", "block-beta\n  a:10000", "block-beta\n  space:10000\n  a",
      "block-beta\n  columns 101\n  a", "block-beta\n  block\n  a", "block-beta\n  a\n  end",
      "block-beta\n  arr<[\"go\"]>(sideways)", "block-beta\n  arr<[\"go\"]>", "block-beta\n  block:g\n    a\n  end\n  g --> a",
      "block-beta\n  a --> a", "block-beta extra\n  a",
    ] {
    assert_true(block_refused(bad), msg=bad)
  }
  // Hostile 1 MB input.
  let huge = "block-beta\n" + "b1 b2 b3 b4\n".repeat(90000)
  assert_true(huge.length() > 1000000)
  assert_true(block_refused(huge))
  // Nesting depth > 8 refused; 8 accepted.
  let ok_depth = "block-beta\n" +
    "block\n".repeat(8) +
    "x\n" +
    "end\n".repeat(8)
  assert_false(block_refused(ok_depth))
  let bad_depth = "block-beta\n" +
    "block\n".repeat(9) +
    "x\n" +
    "end\n".repeat(9)
  assert_true(block_refused(bad_depth))
  // Node limit 500.
  let ok_nodes = "block-beta\ncolumns 10\n" +
    Array::makei(500, i => "n\{i}").join(" ")
  assert_false(block_refused(ok_nodes))
  assert_true(block_refused(ok_nodes + " n500"))
}

///|
fn check_block_routes_clean(source : String) -> Unit raise {
  let b = block_of(source) catch { _ => fail("refused: " + source) }
  let d = b.diagram(in_english)
  let sizes = d.texts.map(guess_size)
  let placed = (d.place)(sizes) catch { _ => fail("place refused: " + source) }
  // Map drawn box slot k -> block index in b.blocks.
  let layers : Array[(Int32, Int32)] = []
  for i in 1..<b.blocks.length() {
    let blk = b.blocks[i]
    guard !(blk.kind is Space) else { continue }
    let depth = if blk.kind is Composite(_, _) {
      let mut dep = 0
      let mut at = blk.parent
      while at > 0 {
        dep += 1
        at = b.blocks[at].parent
      }
      dep
    } else {
      max_depth + 1
    }
    layers.push((depth, i))
  }
  layers.sort()
  // Check edge labels (those after layers.length()) do not meet any leaf block.
  for t in layers.length()..<placed.middles.length() {
    let (lw, lh) = sizes[t]
    guard lw > 0.0 && lh > 0.0 else { continue }
    let (mx, my) = placed.middles[t]
    let lbox = Box::{ x: mx - lw / 2.0, y: my - lh / 2.0, w: lw, h: lh, }
    for k, pair in layers {
      if !(b.blocks[pair.1].kind is Composite(_, _)) {
        assert_false(
          lbox.meets(placed.boxes[k]),
          msg="edge label '\{d.texts[t].text}' meets leaf block '\{b.blocks[pair.1].id}' in:\n" +
            source,
        )
      }
    }
  }
  let palette = @widgets.Palette::light()
  let saved = b.edges.copy()
  let mut pills = 0
  let mut t_cursor = layers.length()
  for e in saved {
    if !(e.pen is Hidden) && e.label != "" {
      if sizes[t_cursor].0 > 0.0 {
        pills += 1
      }
      t_cursor += 1
    }
  }
  for j in 0..<b.edges.length() {
    b.edges[j] = { ..saved[j], pen: Hidden, }
  }
  let base_strokes = (placed.strokes)(palette)
  let outlines_len = base_strokes.length() - pills
  for ei, e in saved {
    guard !(e.pen is Hidden) else { continue }
    for j in 0..<b.edges.length() {
      b.edges[j] = if j == ei { saved[j] } else { { ..saved[j], pen: Hidden, } }
    }
    let all_s = (placed.strokes)(palette)
    let edge_s = all_s[outlines_len:all_s.length() - pills]
    for stroke in edge_s {
      let steps = (stroke.length() / 2.0).to_int().max(1)
      for s in 0..<=steps {
        let (px, py) = stroke.point_at(s.to_double() / steps.to_double())
        assert_true(
          px >= -0.5 &&
          py >= -0.5 &&
          px <= placed.width + 0.5 &&
          py <= placed.height + 0.5,
          msg="route point (\{px}, \{py}) outside \{placed.width}x\{placed.height} in:\n" +
            source,
        )
        for k, pair in layers {
          let m = pair.1
          guard m != e.from &&
            m != e.to &&
            !b.is_within(e.from, m) &&
            !b.is_within(e.to, m) &&
            !b.is_within(m, e.from) &&
            !b.is_within(m, e.to) else {
            continue
          }
          let bx = placed.boxes[k]
          if bx.w > 2.0 && bx.h > 2.0 {
            assert_false(
              px > bx.x + 1.0 &&
              px < bx.x + bx.w - 1.0 &&
              py > bx.y + 1.0 &&
              py < bx.y + bx.h - 1.0,
              msg="link \{b.blocks[e.from].id} -> \{b.blocks[e.to].id} hits block '\{b.blocks[m].id}' at (\{px}, \{py}) in:\n" +
                source,
            )
          }
        }
      }
    }
  }
  for j in 0..<b.edges.length() {
    b.edges[j] = saved[j]
  }
}

///|
test "block links avoid other blocks and edge labels avoid leaf blocks" {
  let extra = [
    "block-beta\n  columns 3\n  Left Mid Right\n  Left -- \"jump\" --> Right", "block-beta\n  columns 3\n  space A((\"a\")) space\n  M[\"A wide one in the middle of the row\"]:3\n  space B((\"b\")) space\n  A --> B",
    "block-beta\n  columns 3\n  A B C\n  D E F\n  A -- \"diag\" --> F",
  ]
  for i, code in block_real_examples {
    check_block_routes_clean(code) catch {
      err => fail("example \{i + 1} failed: \{err}")
    }
  }
  for code in extra {
    check_block_routes_clean(code)
  }
}

///|
test "later label colons or class suffixes preserve earlier block span" {
  let placed = check_block_layout(
    "block-beta\n  columns 3\n  a:2 b\n  a[\"x: y\"]:::hot --> b\n  classDef hot fill:#fee",
  )
  assert_true(placed.boxes[0].w > placed.boxes[1].w * 1.9)
}

///|
test "the fill of a block arrow in any direction ends at its outline" {
  let b = box(10.0, 20.0, 88.0, 62.0)
  for dirs in 1..<16 {
    let (pts, cols) = block_arrow_poly(dirs, b)
    let sides = pts.mapi((i, p) => (p, pts[(i + 1) % pts.length()]))
    let color = @widgets.Palette::light().text_muted
    let bands : Array[@engine.Stroke] = []
    fill_sides(
      sides.map(s => {
        @engine.Stroke::line(s.0.0, s.0.1, s.1.0, s.1.1, width=1.0, color~)
      }),
      cols,
      color,
      bands,
    )
    assert_true(bands.length() <= 40)
    for i in 0..<48 {
      for j in 0..<34 {
        let (x, y) = (8.0 + i.to_double() * 2, 18.0 + j.to_double() * 2)
        let mut inside = false
        let mut near = false
        for s in sides {
          let ((ax, ay), (bx, by)) = s
          if (ay > y) != (by > y) && x < ax + (y - ay) * (bx - ax) / (by - ay) {
            inside = !inside
          }
          let (dx, dy) = (bx - ax, by - ay)
          let t = (((x - ax) * dx + (y - ay) * dy) / (dx * dx + dy * dy))
            .max(0)
            .min(1)
          let (ex, ey) = (ax + t * dx - x, ay + t * dy - y)
          near = near || ex * ex + ey * ey < 1.44
        }
        if near {
          continue
        }
        let filled = bands.any(s => {
          let (at, from, to, off) = if cols {
            (x, s.x0, s.x3, y - s.y0)
          } else {
            (y, s.y0, s.y3, x - s.x0)
          }
          let t = (at - from) / (to - from)
          t >= 0 &&
          t <= 1 &&
          off.abs() * 2 <= s.width + (s.end_width - s.width) * t
        })
        assert_eq((dirs, x, y, filled), (dirs, x, y, inside))
      }
    }
  }
}
