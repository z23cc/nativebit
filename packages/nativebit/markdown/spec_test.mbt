///|
/// Adapted from John MacFarlane, CommonMark 0.31.2 (https://spec.commonmark.org/0.31.2/), CC BY-SA 4.0 (https://creativecommons.org/licenses/by-sa/4.0/).
test "CommonMark examples projected from HTML into blocks and styled spans" {
  let examples = [
    (1, "\tfoo\tbaz\t\tbim\n", "pre[[]foo\tbaz\t\tbim]"),
    (4, "  - foo\n\n\tbar\n", "ul[li[p[{:foo}]p[{:bar}]]]"),
    (
      9, " - foo\n   - bar\n\t - baz\n", "ul[li[{:foo}ul[li[{:bar}ul[li[{:baz}]]]]]]",
    ),
    (11, "*\t*\t*\t\n", "hr"),
    (13, "\\\t\\A\\a\\ \\3\\φ\\«\n", "p[{:\\\t\\A\\a\\ \\3\\φ\\«}]"),
    (15, "\\\\*emphasis*\n", "p[{:\\}{e:emphasis}]"),
    (17, "`` \\[\\` ``\n", "p[{c:\\[\\`}]"),
    (22, "[foo](/bar\\* \"ti\\*tle\")\n", "p[{|/bar*|ti*tle:foo}]"),
    (24, "``` foo\\+bar\nfoo\n```\n", "pre[[foo+bar]foo]"),
    (26, "&#35; &#1234; &#992; &#0;\n", "p[{:# Ӓ Ϡ �}]"),
    (29, "&copy\n", "p[{:&copy}]"),
    (30, "&MadeUpEntity;\n", "p[{:&MadeUpEntity;}]"),
    (35, "`f&ouml;&ouml;`\n", "p[{c:f&ouml;&ouml;}]"),
    (37, "&#42;foo&#42;\n*foo*\n", "p[{:*foo* }{e:foo}]"),
    (41, "[a](url &quot;tit&quot;)\n", "p[{:[a](url \"tit\")}]"),
    (42, "- `one\n- two`\n", "ul[li[{:`one}]li[{:two`}]]"),
    (43, "***\n---\n___\n", "hrhrhr"),
    (46, "--\n**\n__\n", "p[{:-- ** __}]"),
    (48, "    ***\n", "pre[[]***]"),
    (
      55, "_ _ _ _ a\n\na------\n\n---a---\n", "p[{:_ _ _ _ a}]p[{:a------}]p[{:---a---}]",
    ),
    (57, "- foo\n***\n- bar\n", "ul[li[{:foo}]]hrul[li[{:bar}]]"),
    (59, "Foo\n---\nbar\n", "h2[{:Foo}]p[{:bar}]"),
    (61, "- Foo\n- * * *\n", "ul[li[{:Foo}]li[hr]]"),
    (
      62, "# foo\n## foo\n### foo\n#### foo\n##### foo\n###### foo\n", "h1[{:foo}]h2[{:foo}]h3[{:foo}]h4[{:foo}]h5[{:foo}]h6[{:foo}]",
    ),
    (63, "####### foo\n", "p[{:####### foo}]"),
    (64, "#5 bolt\n\n#hashtag\n", "p[{:#5 bolt}]p[{:#hashtag}]"),
    (66, "# foo *bar* \\*baz\\*\n", "h1[{:foo }{e:bar}{: *baz*}]"),
    (71, "## foo ##\n  ###   bar    ###\n", "h2[{:foo}]h3[{:bar}]"),
    (
      76, "### foo \\###\n## foo #\\##\n# foo \\#\n", "h3[{:foo ###}]h2[{:foo ###}]h1[{:foo #}]",
    ),
    (79, "## \n#\n### ###\n", "h2[]h1[]h3[]"),
    (
      80, "Foo *bar*\n=========\n\nFoo *bar*\n---------\n", "h1[{:Foo }{e:bar}]h2[{:Foo }{e:bar}]",
    ),
    (81, "Foo *bar\nbaz*\n====\n", "h1[{:Foo }{e:bar baz}]"),
    (87, "Foo\n    ---\n", "p[{:Foo ---}]"),
    (92, "> Foo\n---\n", "q[p[{:Foo}]]hr"),
    (95, "Foo\nBar\n---\n", "h2[{:Foo Bar}]"),
    (96, "---\nFoo\n---\nBar\n---\nBaz\n", "hrh2[{:Foo}]h2[{:Bar}]p[{:Baz}]"),
    (
      107, "    a simple\n      indented code block\n", "pre[[]a simple\n  indented code block]",
    ),
    (
      111, "    chunk1\n\n    chunk2\n  \n \n \n    chunk3\n", "pre[[]chunk1\n\nchunk2\n\n\n\nchunk3]",
    ),
    (113, "Foo\n    bar\n\n", "p[{:Foo bar}]"),
    (117, "\n    \n    foo\n    \n\n", "pre[[]foo]"),
    (118, "    foo  \n", "pre[[]foo  ]"),
    (119, "```\n<\n >\n```\n", "pre[[]<\n >]"),
    (122, "```\naaa\n~~~\n```\n", "pre[[]aaa\n~~~]"),
    (124, "````\naaa\n```\n``````\n", "pre[[]aaa\n```]"),
    (126, "```\n", "pre[[]]"),
    (128, "> ```\n> aaa\n\nbbb\n", "q[pre[[]aaa]]p[{:bbb}]"),
    (137, "```\naaa\n    ```\n", "pre[[]aaa\n    ```]"),
    (140, "foo\n```\nbar\n```\nbaz\n", "p[{:foo}]pre[[]bar]p[{:baz}]"),
    (
      143, "~~~~    ruby startline=3 $%@#$\ndef foo(x)\n  return 3\nend\n~~~~~~~\n",
      "pre[[ruby]def foo(x)\n  return 3\nend]",
    ),
    (145, "``` aa ```\nfoo\n", "p[{c:aa}{: foo}]"),
    (192, "[foo]: /url \"title\"\n\n[foo]\n", "p[{|/url|title:foo}]"),
    (
      193, "   [foo]: \n      /url  \n           'the title'  \n\n[foo]\n", "p[{|/url|the title:foo}]",
    ),
    (
      195, "[Foo bar]:\n<my url>\n'title'\n\n[Foo bar]\n", "p[{|my url|title:Foo bar}]",
    ),
    (200, "[foo]: <>\n\n[foo]\n", "p[{||:foo}]"),
    (204, "[foo]\n\n[foo]: first\n[foo]: second\n", "p[{|first|:foo}]"),
    (205, "[FOO]: /url\n\n[Foo]\n", "p[{|/url|:Foo}]"),
    (207, "[foo]: /url\n", ""),
    (209, "[foo]: /url \"title\" ok\n", "p[{:[foo]: /url \"title\" ok}]"),
    (213, "Foo\n[bar]: /baz\n\n[bar]\n", "p[{:Foo [bar]: /baz}]p[{:[bar]}]"),
    (215, "[foo]: /url\nbar\n===\n[foo]\n", "h1[{:bar}]p[{|/url|:foo}]"),
    (218, "[foo]\n\n> [foo]: /url\n", "p[{|/url|:foo}]q[]"),
    (220, "aaa\nbbb\n\nccc\nddd\n", "p[{:aaa bbb}]p[{:ccc ddd}]"),
    (226, "aaa     \nbbb     \n", "p[{:aaa\nbbb}]"),
    (227, "  \n\naaa\n  \n\n# aaa\n\n  \n", "p[{:aaa}]h1[{:aaa}]"),
    (228, "> # Foo\n> bar\n> baz\n", "q[h1[{:Foo}]p[{:bar baz}]]"),
    (232, "> # Foo\n> bar\nbaz\n", "q[h1[{:Foo}]p[{:bar baz}]]"),
    (235, "> - foo\n- bar\n", "q[ul[li[{:foo}]]]ul[li[{:bar}]]"),
    (239, ">\n", "q[]"),
    (244, "> foo\n>\n> bar\n", "q[p[{:foo}]p[{:bar}]]"),
    (246, "> aaa\n***\n> bbb\n", "q[p[{:aaa}]]hrq[p[{:bbb}]]"),
    (250, "> > > foo\nbar\n", "q[q[q[p[{:foo bar}]]]]"),
    (252, ">     code\n\n>    not code\n", "q[pre[[]code]]q[p[{:not code}]]"),
    (255, "- one\n\n two\n", "ul[li[{:one}]]p[{:two}]"),
    (261, "-one\n\n2.two\n", "p[{:-one}]p[{:2.two}]"),
    (265, "123456789. ok\n", "ol123456789[li[{:ok}]]"),
    (266, "1234567890. not ok\n", "p[{:1234567890. not ok}]"),
    (268, "003. ok\n", "ol3[li[{:ok}]]"),
    (
      273, "1.     indented code\n\n   paragraph\n\n       more code\n", "ol1[li[pre[[]indented code]p[{:paragraph}]pre[[]more code]]]",
    ),
    (
      278, "-\n  foo\n-\n  ```\n  bar\n  ```\n-\n      baz\n", "ul[li[{:foo}]li[pre[[]bar]]li[pre[[]baz]]]",
    ),
    (283, "1. foo\n2.\n3. bar\n", "ol1[li[{:foo}]li[]li[{:bar}]]"),
    (
      294, "- foo\n  - bar\n    - baz\n      - boo\n", "ul[li[{:foo}ul[li[{:bar}ul[li[{:baz}ul[li[{:boo}]]]]]]]]",
    ),
    (299, "1. - 2. foo\n", "ol1[li[ul[li[ol2[li[{:foo}]]]]]]"),
    (
      300, "- # Foo\n- Bar\n  ---\n  baz\n", "ul[li[h1[{:Foo}]]li[h2[{:Bar}]{:baz}]]",
    ),
    (301, "- foo\n- bar\n+ baz\n", "ul[li[{:foo}]li[{:bar}]]ul[li[{:baz}]]"),
    (
      304, "The number of windows in my house is\n14.  The number of doors is 6.\n",
      "p[{:The number of windows in my house is 14.  The number of doors is 6.}]",
    ),
    (
      305, "The number of windows in my house is\n1.  The number of doors is 6.\n",
      "p[{:The number of windows in my house is}]ol1[li[{:The number of doors is 6.}]]",
    ),
    (
      306, "- foo\n\n- bar\n\n\n- baz\n", "ul[li[p[{:foo}]]li[p[{:bar}]]li[p[{:baz}]]]",
    ),
    (
      316, "- a\n- b\n\n  c\n- d\n", "ul[li[p[{:a}]]li[p[{:b}]p[{:c}]]li[p[{:d}]]]",
    ),
    (
      319, "- a\n  - b\n\n    c\n- d\n", "ul[li[{:a}ul[li[p[{:b}]p[{:c}]]]]li[{:d}]]",
    ),
    (
      325, "* foo\n  * bar\n\n  baz\n", "ul[li[p[{:foo}]ul[li[{:bar}]]p[{:baz}]]]",
    ),
    (327, "`hi`lo`\n", "p[{c:hi}{:lo`}]"),
    (329, "`` foo ` bar ``\n", "p[{c:foo ` bar}]"),
    (331, "`  ``  `\n", "p[{c: `` }]"),
    (335, "``\nfoo\nbar  \nbaz\n``\n", "p[{c:foo bar   baz}]"),
    (338, "`foo\\`bar`\n", "p[{c:foo\\}{:bar`}]"),
    (342, "[not a `link](/foo`)\n", "p[{:[not a }{c:link](/foo}{:)}]"),
    (349, "`foo``bar``\n", "p[{:`foo}{c:bar}]"),
    (352, "a*\"foo\"*\n", "p[{:a*\"foo\"*}]"),
    (355, "foo*bar*\n", "p[{:foo}{e:bar}]"),
    (360, "foo_bar_\n", "p[{:foo_bar_}]"),
    (369, "*(*foo*)*\n", "p[{e:(foo)}]"),
    (376, "_foo_bar_baz_\n", "p[{e:foo_bar_baz}]"),
    (380, "a**\"foo\"**\n", "p[{:a**\"foo\"**}]"),
    (404, "*foo [bar](/url)*\n", "p[{e:foo }{e|/url|:bar}]"),
    (412, "*foo**bar*\n", "p[{e:foo**bar}]"),
    (413, "***foo** bar*\n", "p[{es:foo}{e: bar}]"),
    (416, "foo***bar***baz\n", "p[{:foo}{es:bar}{:baz}]"),
    (
      418, "*foo **bar *baz* bim** bop*\n", "p[{e:foo }{es:bar baz bim}{e: bop}]",
    ),
    (
      432, "**foo *bar **baz**\nbim* bop**\n", "p[{s:foo }{es:bar baz bim}{s: bop}]",
    ),
    (442, "**foo*\n", "p[{:*}{e:foo}]"),
    (444, "***foo**\n", "p[{:*}{s:foo}]"),
    (467, "***foo***\n", "p[{es:foo}]"),
    (469, "*foo _bar* baz_\n", "p[{e:foo _bar}{: baz_}]"),
    (473, "*[bar*](/url)\n", "p[{:*}{|/url|:bar*}]"),
    (478, "*a `*`*\n", "p[{e:a }{ce:*}]"),
    (482, "[link](/uri \"title\")\n", "p[{|/uri|title:link}]"),
    (485, "[link]()\n", "p[{||:link}]"),
    (488, "[link](/my uri)\n", "p[{:[link](/my uri)}]"),
    (489, "[link](</my uri>)\n", "p[{|/my uri|:link}]"),
    (496, "[link](foo(and(bar)))\n", "p[{|foo(and(bar))|:link}]"),
    (497, "[link](foo(and(bar))\n", "p[{:[link](foo(and(bar))}]"),
    (
      505, "[link](/url \"title\")\n[link](/url 'title')\n[link](/url (title))\n",
      "p[{|/url|title:link}{: }{|/url|title:link}{: }{|/url|title:link}]",
    ),
    (510, "[link](   /uri\n  \"title\"  )\n", "p[{|/uri|title:link}]"),
    (512, "[link [foo [bar]]](/uri)\n", "p[{|/uri|:link [foo [bar]]}]"),
    (
      516, "[link *foo **bar** `#`*](/uri)\n", "p[{|/uri|:link }{e|/uri|:foo }{es|/uri|:bar}{e|/uri|: }{ce|/uri|:#}]",
    ),
    (517, "[![moon](moon.jpg)](/uri)\n", "p[{img moon.jpg||moon|/uri}]"),
    (518, "[foo [bar](/uri)](/uri)\n", "p[{:[foo }{|/uri|:bar}{:](/uri)}]"),
    (521, "*[foo*](/uri)\n", "p[{:*}{|/uri|:foo*}]"),
    (527, "[foo][bar]\n\n[bar]: /url \"title\"\n", "p[{|/url|title:foo}]"),
    (539, "[foo][BaR]\n\n[bar]: /url \"title\"\n", "p[{|/url|title:foo}]"),
    (541, "[Foo\n  bar]: /url\n\n[Baz][Foo bar]\n", "p[{|/url|:Baz}]"),
    (549, "[foo][ref\\[]\n\n[ref\\[]: /uri\n", "p[{|/uri|:foo}]"),
    (553, "[foo][]\n\n[foo]: /url \"title\"\n", "p[{|/url|title:foo}]"),
    (
      559, "[[*foo* bar]]\n\n[*foo* bar]: /url \"title\"\n", "p[{:[}{e|/url|title:foo}{|/url|title: bar}{:]}]",
    ),
    (563, "\\[foo]\n\n[foo]: /url \"title\"\n", "p[{:[foo]}]"),
    (569, "[foo][bar][baz]\n\n[baz]: /url\n", "p[{:[foo]}{|/url|:bar}]"),
    (572, "![foo](/url \"title\")\n", "p[{img /url|title|foo}]"),
    (574, "![foo ![bar](/url)](/url2)\n", "p[{img /url2||foo bar}]"),
    (
      579, "My ![foo bar](/path/to/train.jpg  \"title\"   )\n", "p[{:My }{img /path/to/train.jpg|title|foo bar}]",
    ),
    (581, "![](/url)\n", "p[{img /url||}]"),
    (
      585, "![*foo* bar][]\n\n[*foo* bar]: /url \"title\"\n", "p[{img /url|title|foo bar}]",
    ),
    (593, "\\![foo]\n\n[foo]: /url \"title\"\n", "p[{:!}{|/url|title:foo}]"),
    (
      594, "<http://foo.bar.baz>\n", "p[{|http://foo.bar.baz|:http://foo.bar.baz}]",
    ),
    (
      596, "<irc://foo.bar:2233/baz>\n", "p[{|irc://foo.bar:2233/baz|:irc://foo.bar:2233/baz}]",
    ),
    (
      604, "<foo@bar.example.com>\n", "p[{|mailto:foo@bar.example.com|:foo@bar.example.com}]",
    ),
    (609, "<m:abc>\n", "p[{:<m:abc>}]"),
    (610, "<foo.bar.baz>\n", "p[{:<foo.bar.baz>}]"),
    (633, "foo  \nbaz\n", "p[{:foo\nbaz}]"),
    (638, "*foo  \nbar*\n", "p[{e:foo\nbar}]"),
    (640, "`code  \nspan`\n", "p[{c:code   span}]"),
    (644, "foo\\\n", "p[{:foo\\}]"),
    (649, "foo \n baz\n", "p[{:foo baz}]"),
    (652, "Multiple     spaces\n", "p[{:Multiple     spaces}]"),
  ]
  for (number, source, expected) in examples {
    assert_eq(
      dump(@markdown.parse(source).blocks),
      expected,
      msg="CommonMark example \{number}",
    )
  }
}

///|
/// HTML's nested styles become flags on each run. Tight list items omit the paragraph wrapper.
fn dump(blocks : Array[@markdown.Block], tight~ : Bool = false) -> String {
  let out = StringBuilder()
  for block in blocks {
    match block {
      Paragraph(a) => {
        if !tight {
          out.write_string("p[")
        }
        dump_runs(out, a)
        if !tight {
          out.write_char(']')
        }
      }
      Heading(n, a) => {
        out.write_string("h\{n}[")
        dump_runs(out, a)
        out.write_char(']')
      }
      Quote(children) => out.write_string("q[" + dump(children) + "]")
      Details(open, summary, children) => {
        out.write_string("details\{open}[")
        dump_runs(out, summary)
        out.write_string("]" + dump(children))
      }
      Rule => out.write_string("hr")
      Code(c) => out.write_string("pre[[" + c.language + "]" + c.code + "]")
      List(list) => {
        match list.start {
          None => out.write_string("ul[")
          Some(n) => out.write_string("ol\{n}[")
        }
        for item in list.items {
          out.write_string("li[")
          if item.checked is Some(done) {
            out.write_string("[\{done}]")
          }
          out.write_string(dump(item.blocks, tight=list.tight))
          out.write_char(']')
        }
        out.write_char(']')
      }
      Table(t) => {
        out.write_string("table[")
        for row in [t.header, ..t.rows] {
          out.write_char('[')
          for cell in row {
            dump_runs(out, cell)
          }
          out.write_char(']')
        }
        out.write_char(']')
      }
    }
  }
  out.to_string()
}

///|
fn dump_runs(out : StringBuilder, runs : Array[@markdown.Inline]) -> Unit {
  for run in runs {
    out.write_char('{')
    match run {
      Text(s) => {
        if s.code {
          out.write_char('c')
        }
        if s.emphasis {
          out.write_char('e')
        }
        if s.strikethrough {
          out.write_char('k')
        }
        if s.strong {
          out.write_char('s')
        }
        if s.link is Some(link) {
          out.write_string("|" + link.url + "|" + link.title)
        }
        out.write_char(':')
        out.write_string(s.text)
      }
      Math(f) => out.write_string("m:" + f.source)
      Image(m) => {
        out.write_string("img " + m.url + "|" + m.title + "|" + m.alt)
        if m.link is Some(l) {
          out.write_string("|" + l.url)
        }
      }
    }
    out.write_char('}')
  }
}
