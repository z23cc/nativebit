///|
priv struct Period {
  name : String
  section : Int32
  events : Array[String]
}

///|
priv struct Timeline {
  mut title : String
  sections : Array[String]
  periods : Array[Period]
}

///|
fn read_timeline(r : Reader) -> Timeline raise Refused {
  guard r.take("timeline") else { raise Refused }
  let t : Timeline = { title: "", sections: [], periods: [], }
  if !r.is_done() {
    // The title, or the way it goes (`TD` here, or `LR` on its side), may stand on the
    // first line, as in Mermaid.
    r.blanks()
    let word = r.word()
    if word is ("td" | "tb" | "bt") {
      guard r.is_done() else { raise Refused }
    } else if word == "lr" || word == "rl" {
      // On its side is a way this timeline is not drawn.
      raise Refused
    } else {
      guard word == "title" else { raise Refused }
      r.blanks()
      t.title = bare(r.statement())
      guard t.title.length() <= max_label else { raise Refused }
    }
  }
  let mut section = -1
  for ;; {
    r.run(c => is_blank(c) || c is ('\n' | ';')) |> ignore
    guard r.at < r.text.length() else { break }
    let ahead = r.at
    match r.word() {
      "title" => {
        r.blanks()
        t.title = bare(r.statement())
        guard t.title.length() <= max_label else { raise Refused }
      }
      "section" => {
        r.blanks()
        let name = bare(r.statement())
        guard !name.is_empty() &&
          name.length() <= max_label &&
          t.sections.length() < max_groups else {
          raise Refused
        }
        t.sections.push(name)
        section = t.sections.length() - 1
      }
      "acctitle" => {
        guard r.skip_told(brace=false) else { raise Refused }
      }
      "accdescr" => {
        guard r.skip_told(brace=true) else { raise Refused }
      }
      _ => {
        r.at = ahead
        // A time and its events, split at their colons; a line with none of either
        // colon or event is a time with no events yet.
        let line = r.statement()
        let parts : Array[String] = []
        for w in line.split(":") {
          parts.push(clean(w))
        }
        guard parts.length() <= 51 &&
          parts.all(w => w == "" || w.length() <= max_label) else {
          raise Refused
        }
        if parts[0] == "" {
          // One or more events of the time above.
          guard t.periods.last() is Some(current) && parts[1:].any(e => e != "") else {
            raise Refused
          }
          for event in parts[1:] {
            guard current.events.length() < 50 else { raise Refused }
            if event != "" {
              current.events.push(event)
            }
          }
        } else {
          guard parts[0].length() <= max_label &&
            t.periods.length() < max_groups else {
            raise Refused
          }
          let events = parts[1:].filter(e => e != "")
          // A colon with nothing after it is not a time with no events.
          guard !(parts.length() > 1 && events.is_empty()) else {
            raise Refused
          }
          t.periods.push({ name: parts[0], section, events, })
        }
      }
    }
  }
  guard !t.periods.is_empty() else { raise Refused }
  t
}

///|
fn Timeline::diagram(self : Timeline, say : (Said) -> String) -> Diagram {
  let texts : Array[Label] = []
  if self.title != "" {
    texts.push(chart_title(self.title))
  }
  // Reading order: a part, then its times with their events.
  let rows : Array[Int32] = [] // a part is -2 - its index, a time its own index
  let seen : Array[Int32] = []
  for i, period in self.periods {
    if period.section >= 0 && !seen.contains(period.section) {
      seen.push(period.section)
      rows.push(-2 - period.section)
      let name = self.sections[period.section]
      texts.push(chart_label(name, size=12.0, muted=true, width=300, said=name))
    }
    rows.push(i)
    let said = say(Period(period.name, period.events))
    texts.push(
      chart_label(period.name, size=12.0, muted=true, width=130, said~),
    )
    period.events.each(event => {
      texts.push(chart_label(event, size=12.0, width=300))
    })
  }
  let paints = bg_paints(self.periods.length(), 5, (_, p) => p.accent)
  let tl = self
  let place : (Array[(Double, Double)]) -> Placed raise Refused = sizes => {
    let title_h = if tl.title != "" { sizes[0].1 + 10 } else { 0.0 }
    let base = if tl.title != "" { 1 } else { 0 }
    // One entry per text: its kind (0 title, 1 part, 2 time, 3 event) and its middle height.
    let kinds : Array[Int32] = []
    let centers : Array[Double] = []
    if tl.title != "" {
      kinds.push(0)
      centers.push(sizes[0].1 / 2 + 2)
    }
    let dots : Array[Box] = []
    let mut time_w = 40.0
    let mut event_w = 60.0
    let mut y = title_h + 4
    let mut ti = base
    for row in rows {
      if row < 0 {
        let h = sizes[ti].1 + 6
        kinds.push(1)
        centers.push(y + h / 2)
        y += h + 6
        ti += 1
      } else {
        let period = tl.periods[row]
        time_w = time_w.max(sizes[ti].0)
        kinds.push(2)
        centers.push(y + sizes[ti + 1].1.max(16) / 2)
        dots.push(box(0, y + sizes[ti + 1].1.max(16) / 2 - 4, 9, 9))
        for e in 0..<period.events.length() {
          let h = sizes[ti + 1 + e].1.max(16)
          event_w = event_w.max(sizes[ti + 1 + e].0)
          kinds.push(3)
          centers.push(y + h / 2)
          y += h + 4
        }
        y += 6
        ti += 1 + period.events.length()
      }
    }
    let axis_x = time_w + 34
    let width = axis_x + 16 + event_w + 8
    for i, dot in dots {
      dots[i] = { ..dot, x: axis_x - 4, }
    }
    let middles = kinds.mapi((i, kind) => {
      let (w, _) = sizes[i]
      let x = match kind {
        0 => width / 2
        3 => axis_x + 16 + w / 2
        _ => 8 + w / 2
      }
      (x, centers[i])
    })
    let strokes = (p : @widgets.Palette) => {
      let out = []
      if !dots.is_empty() {
        let first = dots[0].y + 4
        let last = dots[dots.length() - 1].y + 4
        out.push(seg(axis_x, first - 6, axis_x, last + 6, 1.4, p.text_muted))
      }
      out
    }
    Placed::{ width, height: y + 2, boxes: dots, middles, strokes, }
  }
  let said = say(Timeline(periods=self.periods.length()))
  { said, texts, groups: [], paints, place, }
}
