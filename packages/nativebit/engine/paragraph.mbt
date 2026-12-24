///|
#derive(Eq, Debug)
pub(all) enum ParagraphFlow {
  Justify
  Balance
  Pretty
  PrettyJustify
}

///|
/// For plain paragraphs separated by LF, with words separated by spaces.
/// For unspaced Han text, Pretty and PrettyJustify use virtual_text_port
/// (installed by SceneDriver::paragraph_format) to keep source offsets.
/// Leave mixed styles, truncation and emergency breaks to the port.
pub fn TextFormat::with_flow(
  self : TextFormat,
  flow : ParagraphFlow,
  shaper : () -> &TextLayoutPort?,
) -> TextFormat {
  let ops = {
    ..text_ops,
    spacing: Some(Flow(flow)),
    request: (text, style, width, reuse) => {
      let req = styled_request(text, style, width, reuse)
      guard shaper() is Some(port) else { return req }
      plan_words(req, flow, sample => {
        let p = port.shape_styled(sample)
        port.release_shape(p.shape_id)
        p.lines
      })
    },
  }
  { ..self, ops: Some(ops), }
}

///|
/// One measurement for all words, including two samples to get the space
/// advance without relying on a host reporting trailing spaces.
fn plan_words(
  req : StyledText,
  flow : ParagraphFlow,
  measure : (StyledText) -> Array[ShapedLine],
) -> StyledText {
  let text = req.text
  let w = req.max_w_pt
  guard req.wrap &&
    w > 0 &&
    req.runs.is_empty() &&
    !req.format.ellipsis() &&
    req.format.max_lines() == 0 &&
    (if flow is (Pretty | PrettyJustify) {
      text.length() <= 2000
    } else {
      text.contains(" ")
    }) &&
    !text.contains("\r") else {
    return req
  }
  // A request has one base. With different bases across hard breaks,
  // keep the original paragraphs intact for the host.
  let mut direction = req.direction
  for paragraph in text.split("\n") {
    if req.direction is Some(_) {
      break
    }
    let first = paragraph.iter().filter_map(c => strong_rtl(c.to_int())).next()
    let dir = if first == Some(true) { WritingDirection::Rtl } else { Ltr }
    if direction is Some(previous) && previous != dir {
      return req
    }
    direction = Some(dir)
  }
  let req = { ..req, direction, }
  if flow is (Pretty | PrettyJustify) {
    return pretty_lines(req, flow == PrettyJustify, measure)
  }
  let sample = text.replace_all(old=" ", new="\n") + "\nx x\nx"
  let metrics = measure({
    ..req,
    text: sample,
    wrap: false,
    max_w_pt: -1,
    reuse: 0U,
  })
  let n = metrics.length() - 2
  guard n > 1 else { return req }
  let gap = metrics[n].width_pt - 2 * metrics[n + 1].width_pt
  guard gap > 0 else { return req }
  for i in 0..<n {
    let ln = metrics[i]
    guard ln.width_pt <= w &&
      ln.utf16_len > 0 &&
      ln.utf16_start + ln.utf16_len == metrics[i + 1].utf16_start - 1 else {
      return req
    }
  }
  let runs = []
  let out = StringBuilder()
  let mut start = 0
  while start < n {
    let mut end = start + 1
    while end < n && text[metrics[end].utf16_start - 1] == 32 {
      end += 1
    }
    let layout = (limit : Float, paint : Bool) => {
      let mut lines = 0
      let mut i = start
      while i < end {
        let mut width = metrics[i].width_pt
        let mut j = i + 1
        while j < end && width + gap + metrics[j].width_pt <= limit {
          width += gap + metrics[j].width_pt
          j += 1
        }
        if paint {
          for k in i..<j {
            let word = metrics[k]
            let at = word.utf16_start
            if k > i {
              if flow == Justify && j < end {
                let space = gap + (w - width) / Float::from_int(j - i - 1)
                runs.push(TextRun::inline_box(at - 1, space, 0, 0))
                out.write_char('\u{FFFC}')
              } else {
                out.write_char(' ')
              }
            }
            out.write_view(text[at:at + word.utf16_len])
          }
          if j < n {
            out.write_char('\n')
          }
        }
        lines += 1
        i = j
      }
      lines
    }
    let mut limit = w
    if flow == Balance {
      let lines = layout(w, false)
      let mut lo : Float = 0
      for _ in 0..<16 {
        let mid = (lo + limit) / 2
        if layout(mid, false) > lines {
          lo = mid
        } else {
          limit = mid
        }
      }
    }
    layout(limit, true) |> ignore
    start = end
  }
  // Every separator is still one UTF-16 unit. Keep the original string on
  // the scene for selection, accessibility and copy.
  { ..req, text: out.to_string(), wrap: false, max_w_pt: -1, runs, reuse: 0U, }.with_boxes()
}
