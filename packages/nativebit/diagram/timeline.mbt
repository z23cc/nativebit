///|
priv struct Period {
  name : String
  events : Array[String]
}

///|
priv struct Timeline {
  mut title : String
  sections : Array[String]
  /// How many times had been written when each part began.
  after : Array[Int32]
  periods : Array[Period]
}

///|
fn read_timeline(r : Reader) -> Timeline raise Refused {
  guard r.take("timeline") else { raise Refused }
  let t : Timeline = { title: "", sections: [], after: [], periods: [], }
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
        t.after.push(t.periods.length())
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
          t.periods.push({ name: parts[0], events, })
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
  // Every written part gets its row, also one without times of its own.
  let mut begun = 0
  let begin = (s : Int32) => {
    seen.push(s)
    rows.push(-2 - s)
    let name = self.sections[s]
    texts.push(chart_label(name, size=12.0, muted=true, width=300, said=name))
  }
  for i, period in self.periods {
    while begun < self.sections.length() && self.after[begun] <= i {
      begin(begun)
      begun += 1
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
  while begun < self.sections.length() {
    begin(begun)
    begun += 1
  }
  let paints = bg_paints(seen.length(), 0, (_, p) => p.bg_hover)
  paints.append(bg_paints(self.periods.length(), 5, (_, p) => p.accent))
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
    let bands : Array[Box] = []
    let dots : Array[Box] = []
    let mut time_w = 40.0
    let mut event_w = 60.0
    let mut y = title_h + 4
    let mut ti = base
    for row in rows {
      if row < 0 {
        let h = sizes[ti].1 + 6
        bands.push(box(0, y, 0, h))
        kinds.push(1)
        centers.push(y + h / 2)
        y += h + 6
        ti += 1
      } else {
        let period = tl.periods[row]
        time_w = time_w.max(sizes[ti].0)
        // A time without events stands on its own line, by its own size.
        let first_h = if period.events.is_empty() {
          sizes[ti].1.max(16)
        } else {
          sizes[ti + 1].1.max(16)
        }
        kinds.push(2)
        centers.push(y + first_h / 2)
        dots.push(box(0, y + first_h / 2 - 4, 9, 9))
        for e in 0..<period.events.length() {
          let h = sizes[ti + 1 + e].1.max(16)
          event_w = event_w.max(sizes[ti + 1 + e].0)
          kinds.push(3)
          centers.push(y + h / 2)
          y += h + 4
        }
        if period.events.is_empty() {
          y += first_h + 4
        }
        y += 6
        ti += 1 + period.events.length()
      }
    }
    let axis_x = time_w + 34
    let width = axis_x + 16 + event_w + 8
    for i, band in bands {
      bands[i] = { ..band, w: width, }
    }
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
    let behind = (p : @widgets.Palette) => {
      Array::make(if dots.is_empty() { 0 } else { 1 }, 0).map(_ => {
        seg(
          axis_x,
          dots[0].y - 2,
          axis_x,
          dots[dots.length() - 1].y + 10,
          1.4,
          p.text_muted,
        )
      })
    }
    let boxes = bands
    boxes.append(dots)
    Placed::{ width, height: y + 2, boxes, middles, strokes: _ => [], behind, }
  }
  let said = say(Timeline(periods=self.periods.length()))
  { said, texts, groups: [], paints, place, }
}
