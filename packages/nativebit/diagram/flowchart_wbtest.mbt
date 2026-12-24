///|
fn chart(source : String) -> Graph raise Refused {
  read_flowchart(Reader::new(source))
}

///|
fn summary(source : String) -> String raise Refused {
  chart(source).summary()
}

///|
fn Graph::summary(self : Graph) -> String {
  let g = self
  let nodes = g.nodes.map(n => {
    let shape = match n.shape {
      _ if n.group => "group"
      Rect => "box"
      Round => "round"
      Stadium => "pill"
      Circle => "circle"
      Subroutine => "sub"
      Cylinder => "drum"
      Diamond => "diamond"
      Hexagon => "hex"
      Flag => "flag"
      Slanted(a, b, c, d) =>
        [a, b, c, d].map(x => if x > 0 { "1" } else { "0" }).join("")
      Mark(word) | Outline(word) | Symbol(word, _, _, _) => word
    }
    let parent = if n.parent < 0 { "" } else { "@\{n.parent}" }
    "\{shape}:\{n.label}\{parent}"
  })
  let tip = (t : Tip) => {
    match t {
      Plain => ""
      Arrow => ">"
      Cross => "x"
      Dot => "o"
      _ => "?"
    }
  }
  for e in g.edges {
    let pen = match e.pen {
      Solid => "-"
      Dotted => "."
      Thick => "="
      Hidden => "~"
    }
    let label = if e.label == "" { "" } else { ":\{e.label}" }
    nodes.push("\{e.from}\{tip(e.start)}\{pen}\{tip(e.end)}\{e.to}\{label}")
  }
  nodes.join(" ")
}

///|
test "all node outlines and the last label of a repeated name" {
  let source = "graph LR; A[old];B(b);C([c]);D((d));E(((e)));F[[f]];G[(g)]\n" +
    "H{h};I{{i}};J>j];K[/k/];L[/l\\];M[\\m\\];N[\\n/];A[新]"
  assert_eq(
    summary(source),
    "box:新 round:b pill:c circle:d circle:e sub:f drum:g " +
    "diamond:h hex:i flag:j 1010:k 1100:l 0101:m 0011:n",
  )
}

///|
test "chains keep their labels and tips and sets connect every pair" {
  let chain = "graph; A -->|走| B --- C -.-> D ==> A; A ~~~ B --o C --x D <--> A"
  assert_eq(
    summary(chain),
    "box:A box:B box:C box:D 0->1:走 1-2 2.>3 3=>0 0~1 1-o2 2-x3 3>->0",
  )
  assert_eq(
    summary("graph; A & B -- read --> C & D\nC -. no .-> A == yes ==> D"),
    "box:A box:B box:C box:D 0->2:read 0->3:read 1->2:read 1->3:read 2.>0:no 0=>3:yes",
  )
}

///|
test "labels keep quoted marks and unknown tags but drop formatting" {
  let text = "graph; A[\"[夹](子)<br/><b>#35;</b>\\n<x>&amp;&#65;\"] -->|\"a|b\"| B"
  assert_eq(summary(text), "box:[夹](子)\n#\n<x>&A box:B 0->1:a|b")
}

///|
test "an earlier node moves into its nested group and a link may name the group" {
  let text = "flowchart TD\nA\nsubgraph S [店]\nsubgraph T\ndirection RL\nA\nend\nend\n" +
    "subgraph 远处 的仓库\nB\nend\nB --> S"
  let expected = "box:A@2 group:店 group:T@1 group:远处 的仓库 box:B@3 4->1"
  assert_eq(summary(text), expected)
  assert_true(chart(text).nodes[2].flow is Some(Left))
}

///|
test "metadata, styling and actions add no nodes and leave later lines alone" {
  let source = "---\ntitle: 曲线\n---\n%%{init: {}}%%\ngraph\nA:::red\n%% note\n" +
    "style A fill:red\nclassDef red fill:red\nlinkStyle 0 color:red\nclass A red\nclick A go\n" +
    "accTitle: map\naccDescr: start\naccDescr { ignore }\nA --> Q\naccDescr {\nB --> C\n}\nA --> D\naccDescr { unfinished\nX"
  assert_eq(summary(source), "box:A box:Q box:D 0->1 0->2")
}

///|
test "a directive ends at a semicolon outside its quotes" {
  let text = "graph TD;A-->B;style A fill:red;classDef hot fill:red;class A hot;" +
    "click A \"x;y\" \"t;u\";linkStyle 0 stroke:red;B-->C"
  assert_eq(summary(text), "box:A box:B box:C 0->1 1->2")
  let inner = "graph;subgraph S;direction LR;A;end;subgraph T u;B;end;A-->B"
  assert_eq(summary(inner), "group:S box:A@0 group:T u box:B@2 1->3")
  assert_eq(
    summary("graph;A-->B;style A fill:red;C@{ shape: rect }"),
    "box:A box:B box:C 0->1",
  )
  let titles = "graph\nsubgraph \"P [one]; x\"\nend\nsubgraph \"a b\" [\"c;d\"]\nend\nsubgraph Tom &amp; Jerry\nend"
  assert_eq(
    summary(titles),
    "group:P [one]; x group:c;d group:Tom &amp box:Jerry@2",
  )
  // A subgraph has its own name for links, and not its title.
  let names = "graph;subgraph \"a b\" [c];A;end;subgraph \"d\" [c];end;c-->d"
  assert_eq(summary(names), "group:c box:A@0 group:c box:c 3->2")
}

///|
fn refused(source : String) -> Bool {
  let _ = chart(source) catch { Refused => return true }
  false
}

///|
test "bad or incomplete diagrams are refused as a whole" {
  assert_true(refused("sequenceDiagram\nA-->B"))
  for
    body in [
      "A[foo (bar)]", "A[foo", "subgraph S\nA", "A; end", "A@{ shape: unknown }",
      "subgraph S\nA\nend\nS --> A", "subgraph S [hello)\nA\nend", "subgraph S (hello}\nA\nend",
      "subgraph S {hello]\nA\nend", "subgraph \"a b\" [c)\nA\nend", "subgraph a \"b\"\nA\nend",
      "subgraph Step #35;1\nA\nend", "subgraph S#35;1\nA\nend", "subgraph [c]\nA\nend",
      "A[\"#ne;\"]", "A[\"&copy;\"]", "A -->|#fff;| B", "A-->B\n%%{init: {\nB-->C",
    ] {
    assert_true(refused("graph\n" + body), msg=body)
  }
}

///|
test "the last permitted size is accepted and one more is refused" {
  let groups = n => Array::makei(n, i => "subgraph s\{i}\n").join("")
  let flat = n => Array::makei(n, i => "subgraph s\{i}\nend\n").join("")
  let nodes = n => Array::makei(n, i => "a\{i}").join(";")
  let cases : Array[(String, Int32, (Int32) -> String)] = [
    ("source", 50000, n => "graph;A" + " ".repeat(n - 7)),
    ("label", 1000, n => "graph;A[" + "字".repeat(n) + "]"),
    ("name", 1000, n => "graph;" + "A".repeat(n)),
    ("title", 1000, n => "graph\nsubgraph " + "A".repeat(n) + "\nend"),
    ("words", 1000, n => "graph\nsubgraph A " + "B".repeat(n - 2) + "\nend"),
    ("link", 1000, n => "graph;A-->|" + "l".repeat(n) + "|B"),
    ("empty depth", 8, n => "graph\n" + groups(n) + "end\n".repeat(n)),
    ("links", 500, n => "graph;A" + "-->A".repeat(n)),
    ("groups", 200, n => "graph\n" + flat(n)),
    ("depth", 8, n => "graph\n" + groups(n) + "A\n" + "end\n".repeat(n)),
    ("nodes", 500, n => "graph;" + nodes(n)),
  ]
  let full = "graph;S;T;" + nodes(500)
  assert_false(refused(full + "\nsubgraph S\na1\nend\nsubgraph T\na2\nend"))
  for (name, limit, make) in cases {
    assert_false(refused(make(limit)), msg=name)
    assert_true(refused(make(limit + 1)), msg=name)
  }
}
