///|
let examples : ReadOnlyArray[String] = [
  "x''_n+2y^3", "_a^b X'^{p}", "\\frac{a+b}{c-d}", "\\dfrac12+\\tfrac34+\\cfrac xy",
  "\\binom nk+\\dbinom31+\\tbinom52", "\\sqrt{x+1}", "\\sqrt[3]{\\frac{2}{u}}", "\\left< a\\middle|b\\right>",
  "\\left. x^2\\right|_0^t", "\\Bigl[ u\\bigm|v \\Bigr]", "\\big(x\\big)", "\\sum_{j=1}^n j\\prod_{k\\ne j} k",
  "\\int\\limits_a^b f(t)\\,dt", "\\lim\\nolimits_{t\\to0}\\sin t", "\\argmax_{k}\\log x_k",
  "\\operatorname*{pick}_j q+\\mathop{mix}^2", "\\mathopen(\\mathord{u}\\mathbin{*}v\\mathclose)",
  "x\\mathrel{?}\\mathinner{y}\\mathpunct;z", "\\mathbb{Q}\\subset\\mathcal{A}\\cup\\mathfrak{g}",
  "{\\rm abc}{\\it GH}{\\bf 32}{\\cal X}", "\\boldsymbol{\\alpha\\Delta}+β\\times γ",
  "\\text{第 $k$ 组}\\quad 中文", "\\textbf{go}\\ \\textit{now}", "\\text{one~\\&~two\\%}\\hspace{1.2em}x",
  "{\\displaystyle\\sum_i a_i}{\\scriptstyle f}{\\scriptscriptstyle g}", "\\widehat{pq}+\\widetilde{rs}",
  "\\vec v+\\dot x+\\ddot y", "\\overleftarrow{x}", "\\overrightarrow{x}", "\\overleftarrow{CD}",
  "\\overrightarrow{AB}\\not=\\overleftarrow{CD}", "\\overline{pq}+\\underline{rs}",
  "\\overbrace{u+v}^m+\\underbrace{r+s}_n", "\\boxed{\\sqrt{u}}", "\\overset{p}{x}\\stackrel{q}{=}\\underset{r}{y}",
  "r\\bmod k\\equiv s\\pmod k", "a\\*b\\mod n", "\\sum_{\\substack{i<j\\\\j<k}} x_i",
  "u+v\\\\[2pt]x-y", "\\begin{array}{|r|lc|}\\hline x&1&2\\\\y&3&4\\\\\\hline\\end{array}",
  "\\begin{alignedat}{2}u&=v&w&=z\\cr a&=b&c&=d\\end{alignedat}", "\\begin{cases}a&x>0\\\\b&x<0\\end{cases}",
  "\\begin{gathered}r\\\\s\\\\t\\end{gathered}", "\\begin{pmatrix}0&b\\\\a&0\\end{pmatrix}",
  "\\begin{smallmatrix}x&y\\end{smallmatrix}",
]

///|
fn laid_out(
  tex : String,
  display~ : Bool = true,
) -> @math.Formula raise @math.MathError {
  @math.typeset(tex, display~, measure=w => {
    Some(w.size * w.text.length().to_double())
  })
}

///|
fn check_size(f : @math.Formula) -> Unit raise {
  let h = f.ascent + f.descent
  assert_true(f.width > 0 && f.width < 150 && h > 0 && h < 150)
  for word in f.words {
    assert_true(
      word.x.is_finite() && word.y.is_finite() && word.size.is_finite(),
    )
  }
}

///|
test "formula ink fits the height and the two sides that a formula names" {
  let back = [
    "\\hspace{-1em}xy+1", "\\!\\!x", "xy\\hspace{-0.7em}", "\\overline{abc}\\hspace{-1.6em}d",
    "\\hspace{-1em}\\sqrt{abc}", "\\frac{x\\hspace{-3em}yz}{2}",
  ]
  for tex in [..examples, ..back] {
    for display in [false, true] {
      let f = laid_out(tex, display~) catch {
        Unsupported(reason) => fail("\{tex}: \{reason}")
      }
      check_size(f)
      let b = f.path(0, f.ascent, 1).bounds(tolerance=0.0001)
      assert_true(
        f.left >= 0 &&
        f.right >= 0 &&
        (back.contains(tex) || f.left.max(f.right) <= 0.2) &&
        b.x >= -f.left - 0.001 &&
        b.x + b.w <= f.width + f.right + 0.001 &&
        b.y >= -0.000001 &&
        b.y + b.h <= f.ascent + f.descent + 0.000001,
        msg="\{tex} (\{b.x},\{b.y}) \{b.w} x \{b.h} in \{f.width} x \{f.ascent+f.descent}",
      )
    }
  }
}

///|
fn refused(tex : String) -> Bool {
  try {
    laid_out(tex) |> ignore
    false
  } catch {
    Unsupported(_) => true
  }
}

///|
test "unsupported or incomplete TeX refuses the whole formula" {
  for
    tex in [
      "", "  ", "\\mystery", "{x", "x}", "\\mathsf{X}", "\\frac{x}", "x&y", "\\left(x",
      "\\sqrt[2", "x^", "\\begin{matrix}x\\end{cases}", "\\hspace{1px}", "x\\hspace{em}",
      "\\text{a\\sqrt b}", "x\\limits", "\\text{a$b}",
    ] {
    assert_true(refused(tex), msg=tex)
  }
}

///|
test "length, depth, cells, both sides and area have independent limits" {
  let full = "x" + " ".repeat(3999)
  let square = "\\begin{matrix}" +
    ("&".repeat(24) + "x\\\\").repeat(39) +
    "&".repeat(24) +
    "x"
  let rows = n => "\\begin{matrix}" + "x\\\\".repeat(n - 1) + "x\\end{matrix}"
  let area = n => {
    "\\begin{matrix}" + "x\\hspace{90em}\\\\".repeat(n) + "\\end{matrix}"
  }
  for
    pair in [
      (full, full + " "),
      (
        "{".repeat(39) + "x" + "}".repeat(39),
        "{".repeat(40) + "x" + "}".repeat(40),
      ),
      (square + "\\end{matrix}", square + "&\\end{matrix}"),
      // The first line is read twice, and its cells count once.
      (
        square[:square.length() - 25].to_owned() + "x\\end{matrix}\\\\x",
        square + "\\end{matrix}\\\\x",
      ),
      ("x\\hspace{100em}\\hspace{49em}", "x\\hspace{100em}\\hspace{50em}"),
      (rows(125), rows(126)),
      (area(28), area(29)),
      ("x\\hspace{149em}", "x\\hspace{200em}"),
      ("x\\hspace{140em}y\\hspace{-140em}", "x\\hspace{150em}y\\hspace{-150em}"),
    ] {
    assert_false(refused(pair.0), msg=pair.0)
    assert_true(refused(pair.1), msg=pair.1)
  }
}

///|
test "braces around room that is taken back again are refused before they are built" {
  let braces = (n : Int32) => {
    "\\overbrace{".repeat(n) +
    "x" +
    "\\hspace{100in}".repeat(n) +
    "}".repeat(n) +
    "\\hspace{-100in}".repeat(n)
  }
  for n in [1, 2, 8, 30] {
    assert_true(refused(braces(n)), msg="\{n}")
  }
  assert_true(refused("\\overbrace{x\\hspace{99999999999em}}"))
  // Side by side they are in no box together until all of them are there.
  let wide = "\\overbrace{x\\hspace{3900em}}"
  assert_true(refused(wide.repeat(130)))
  let endless = "9".repeat(400)
  assert_true(
    refused("\\frac{x\\hspace{\{endless}em}\\hspace{-\{endless}em}y}{zzz}"),
  )
  // Each stays small, and together they are too many.
  let one = "\\overbrace{x\\hspace{140em}}\\hspace{-140em}"
  assert_false(refused(one))
  assert_true(refused(one.repeat(60)))
}

///|
test "a middle fence is as high as the outer ones and limits hold in a line" {
  let bounds = fn(tex : String, display : Bool) raise {
    laid_out(tex, display~).path(0, 0, 1).bounds()
  }
  let body = "\\frac{\\frac ab}{\\frac cd}"
  let plain = bounds("\\left|\{body}\\right|", true)
  let middle = bounds("\\left.\\middle|\{body}\\right.", true)
  assert_true((plain.h - middle.h).abs() < 0.001)
  assert_true(middle.h > bounds("|", true).h * 2)
  let sum = bounds("\\sum_1^2", false)
  assert_true(bounds("\\sum\\limits_1^2", false).h > sum.h * 1.3)
  for display in [false, true] {
    for
      pair in [
        ("∑_1^2", "\\sum_1^2"),
        ("∫_a", "\\int_a"),
        ("α≤β", "\\alpha\\le\\beta"),
      ] {
      let (a, b) = (bounds(pair.0, display), bounds(pair.1, display))
      assert_eq((a.x, a.y, a.w, a.h), (b.x, b.y, b.w, b.h))
    }
  }
}

///|
test "the deepest nested argument measures its host word just once" {
  for
    (left, right, depth) in [
      ("{", "}", 39),
      ("\\sqrt ", "", 78),
      ("\\frac{", "}{1}", 39),
      ("\\binom{1}{", "}", 39),
      ("\\sqrt{", "}", 39),
      ("x^{", "}", 78),
      ("x_{", "}", 78),
      ("\\left(", "\\right)", 39),
      ("\\hat{", "}", 39),
      ("\\begin{matrix}", "\\end{matrix}", 39),
      // Neither delimiter nests. Fill the remaining depth with groups.
      ("\\text{$" + "{".repeat(38), "}".repeat(38) + "$}", 1),
      ("\\sqrt[" + "{".repeat(38), "}".repeat(38) + "]{a}", 1),
      ("\\boxed{", "}", 39),
      ("\\substack{", "}", 39),
      ("\\overline{", "}", 39),
      ("\\overbrace{", "}", 39),
      ("\\overset{a}{", "}", 39),
      ("\\mathop{", "}", 39),
      ("\\mathord{", "}", 39),
      ("\\mathrm{", "}", 39),
      ("\\displaystyle ", "", 78),
      ("\\not ", "", 78),
    ] {
    let wrap = n => left.repeat(n) + "中" + right.repeat(n)
    assert_true(refused(wrap(depth + 1)), msg=left)
    let calls = Ref(0)
    @math.typeset(wrap(depth), display=true, measure=_ => {
      calls.val += 1
      Some(1.0)
    })
    |> ignore
    assert_eq(calls.val, 1, msg=left)
  }
}

///|
test "scripts, limits, fractions, fences and aligned cells keep their positions" {
  let words = laid_out("z_{下}^{上}").words
  assert_true(words[0].text == "上" && words[0].y > 0 && words[1].y < 0)
  let sum = "\\sum_{下}^{上}"
  for display in [false, true] {
    let f = laid_out(sum, display~)
    let op = f.path(0, 0, 1).bounds()
    for w in f.words {
      if display {
        assert_true(w.x < op.x + op.w)
        assert_true(
          if w.text == "上" {
            -w.y < op.y
          } else {
            -w.y > op.y + op.h
          },
        )
      } else {
        assert_true(w.x >= op.x + op.w)
      }
    }
  }
  let fraction = laid_out("\\frac{甲}{乙丙丁}")
  assert_eq(laid_out("乙丙丁").width, 3.0)
  for i, width in [1.0, 3.0] {
    assert_true(
      (fraction.words[i].x * 2 + width - fraction.width).abs() < 0.000001,
    )
  }
  let height = fn(body : String) raise {
    laid_out("\\left(" + body + "\\right)").path(0, 0, 1).bounds().h
  }
  assert_true(height("\\substack{中\\\\中\\\\中}") > height("中"))
  let rows = laid_out("\\begin{aligned}u&=甲\\\\pqr&=乙\\end{aligned}")
  assert_eq(rows.words[0].x, rows.words[1].x)
}

///|
test "arbitrary bytes, command chains and edits either lay out or raise MathError" {
  let seed = Ref(1189U)
  let pick = n => {
    seed.val = seed.val * 1664525U + 1013904223U
    (seed.val >> 8).reinterpret_as_int() % n
  }
  let tokens = [
    "{", "}", "{", "}", "\\frac", "\\sqrt", "\\begin{matrix}", "\\end{matrix}", "x",
    "^", "_", "\\\\", "&", "\\left(", "\\right)", "\\hat", "\\text", "$", "\\not",
  ]
  for i in 0..<3000 {
    let src = examples[pick(examples.length())]
    let a = pick(src.length())
    let b = a + 1 + pick(src.length() - a)
    let (head, part, tail) = (
      src[:a].to_owned(),
      src[a:b].to_owned(),
      src[b:].to_owned(),
    )
    let tex = match i % 6 {
      0 =>
        String::from_array(
          Array::makei(pick(70), _ => pick(256).unsafe_to_char())[:],
        )
      1 => Array::makei(pick(40), _ => tokens[pick(tokens.length())]).join("")
      2 => head + tail
      3 => head + part + part + tail
      4 => part + head + tail
      _ => head
    }
    let f = laid_out(tex, display=pick(2) == 0) catch {
      Unsupported(_) => continue
    }
    check_size(f)
    let b = f.path(0, 0, 1).bounds()
    assert_true([b.x, b.y, b.w, b.h].all(n => n.is_finite()))
  }
}
