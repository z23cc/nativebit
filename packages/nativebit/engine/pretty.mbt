///|
/// Each token is measured on its own line. Do not split a grapheme, a Latin
/// word, an opening mark from its follower, or a closing mark from its host.
fn pretty_lines(
  req : StyledText,
  justify : Bool,
  measure : (StyledText) -> Array[ShapedLine],
) -> StyledText {
  let text = req.text
  let w = req.max_w_pt
  let starts = []
  let ends = []
  let sample = StringBuilder()
  let closes = (c : UInt16) => {
    c
    is ('，'
    | '。'
    | '：'
    | '、'
    | '！'
    | '？'
    | '；'
    | '》'
    | '）'
    | '”'
    | '」')
  }
  let mut i = 0
  while i < text.length() {
    let start = i
    starts.push(i)
    while i < text.length() && text[i] != ' ' && text[i] != '\n' {
      if text[i] == '\t' {
        return req
      }
      let prev = text[i]
      i = @graphemes.next_boundary(text, i)
      if i < text.length() &&
        (
          prev is ('\u{3400}'..<='\u{9fff}') ||
          closes(prev) ||
          text[i] is ('\u{3400}'..<='\u{9fff}' | '《' | '（' | '“')
        ) &&
        !(prev is ('《' | '（' | '“' | '「')) &&
        !closes(text[i]) {
        break
      }
    }
    if i == start {
      return req
    }
    ends.push(i)
    sample.write_view(text[start:i])
    sample.write_char('\n')
    if i < text.length() && text[i] is (' ' | '\n') {
      i += 1
      if i == text.length() {
        return req
      }
    }
  }
  let n = starts.length()
  guard n > 1 else { return req }
  sample.write_string("x x\nx")
  let m = measure({
    ..req,
    text: sample.to_string(),
    wrap: false,
    max_w_pt: -1,
    reuse: 0U,
  })
  guard m.length() == n + 2 else { return req }
  let gap = m[n].width_pt - 2 * m[n + 1].width_pt
  guard gap > 0 else { return req }
  let widths : Array[Float] = [0]
  let spaces = [0]
  for k in 0..<n {
    let a = m[k].width_pt
    guard a >= 0 && a <= w && m[k].utf16_len == ends[k] - starts[k] else {
      return req
    }
    widths.push(widths[k] + a)
    spaces.push(
      spaces[k] +
      (if starts[k] > 0 && text[starts[k] - 1] == ' ' { 1 } else { 0 }),
    )
  }
  let hard = j => j == n || text[starts[j] - 1] == '\n'
  let slack = (a, b) => {
    w -
    (widths[b] - widths[a] + gap * Float::from_int(spaces[b] - spaces[a + 1]))
  }
  let next = Array::make(n, 0)
  let cost : Array[Float] = Array::make(n + 1, 0)
  let mut limit = n
  for a = n - 1; a >= 0; a = a - 1 {
    // A line costs one plus its squared unused fraction. Charge the last
    // line as well. Justification penalizes stretch per adjustable space.
    if hard(a + 1) {
      limit = a + 1
    }
    let first = if slack(a, limit) >= 0 { limit } else { a + 1 }
    for b in first..<(limit + 1) {
      let left = slack(a, b)
      if left < -0.001 && b > a + 1 {
        break
      }
      let r = left / w
      let count = spaces[b] - spaces[a + 1]
      let weight : Float = if justify && !hard(b) && count > 0 {
        1 + 0.5 / Float::from_int(count)
      } else {
        1
      }
      let c = cost[b] + 1 + r * r * weight
      if b == first || c < cost[a] {
        cost[a] = c
        next[a] = b
      }
    }
  }
  let runs = []
  let breaks : Array[Insertion] = []
  let out = StringBuilder()
  let mut a = 0
  while a < n {
    let b = next[a]
    let count = spaces[b] - spaces[a + 1]
    let stretch = justify && !hard(b) && count > 0
    if justify && !hard(b) && count == 0 && b > a + 1 {
      let lo = starts[a]
      let hi = ends[b - 1]
      let mut clusters = 0
      for p = lo; p < hi; p = @graphemes.next_boundary(text, p) {
        clusters += 1
      }
      let spacing = req.format.letter_spacing +
        slack(a, b) / Float::from_int(clusters)
      runs.push(
        TextRun::new(
          lo + breaks.length(),
          hi + breaks.length(),
          letter_spacing=spacing,
        ),
      )
    }
    for k in a..<b {
      let at = starts[k]
      if k > a && at > ends[k - 1] {
        if stretch {
          runs.push(
            TextRun::inline_box(
              at - 1 + breaks.length(),
              gap + slack(a, b) / Float::from_int(count),
              0,
              0,
            ),
          )
          out.write_char('\u{FFFC}')
        } else {
          out.write_char(' ')
        }
      }
      out.write_view(text[at:ends[k]])
    }
    if b < n {
      if ends[b - 1] == starts[b] {
        let at = starts[b]
        let lo = at + breaks.length()
        breaks.push({ at, lo, hi: lo + 1, ghost: true, })
      }
      out.write_char('\n')
    }
    a = b
  }
  let plan = {
    ..req,
    text: out.to_string(),
    runs,
    wrap: false,
    max_w_pt: -1,
    reuse: 0U,
  }.with_boxes()
  if breaks.is_empty() {
    return plan
  }
  let ops = { ..text_ops, spacing: Some(Prepared(plan, breaks)), }
  { ..req, format: { ..req.format, ops: Some(ops), }, }
}
